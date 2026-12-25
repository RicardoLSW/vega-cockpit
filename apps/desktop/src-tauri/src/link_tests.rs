use super::*;
use credentials::{Profile, Vault};
use sc_telemetry_mock::MockServer;
use sc_telemetry_proto::v1::{
    ActorFrame, ActorState, FrameHeader, GameFrame, TelemetryStreamResponse, VehicleFrame,
    VehicleState,
};
use std::time::Duration;

#[derive(Clone, Default)]
struct Memory(Arc<Mutex<Option<Profile>>>);
impl Vault for Memory {
    fn read(&self) -> Result<Option<Profile>, &'static str> {
        Ok(self.0.lock().unwrap().clone())
    }
    fn save(&self, profile: &Profile) -> Result<(), &'static str> {
        *self.0.lock().unwrap() = Some(profile.clone());
        Ok(())
    }
    fn forget(&self) -> Result<(), &'static str> {
        self.0.lock().unwrap().take();
        Ok(())
    }
}
fn fresh(store: &Memory) -> Link {
    Link::new(Some(Box::new(store.clone())))
}
async fn until(link: &Link, status: &str) -> Update {
    tokio::time::timeout(Duration::from_secs(4), async {
        loop {
            let update = link.next().await.unwrap();
            if update.batch.status == status {
                break update;
            }
        }
    })
    .await
    .unwrap()
}

#[test]
fn no_store_means_no_automatic_connection_or_plaintext_fallback() {
    let link = Link::new(None);
    let startup = serde_json::from_str(r#"{"mode":"startup"}"#).unwrap();
    let info = link.switch(startup).unwrap();
    assert!(!info.available && info.port.is_none());
    assert!(
        serde_json::from_str::<Selection>(r#"{"mode":"saved","armed":false,"port":41234}"#)
            .is_err()
    );
    assert!(link
        .switch(Selection::Manual {
            secret: uuid::Uuid::new_v4().to_string(),
            port: 41234,
            armed: false,
            remember: true,
        })
        .is_err());
    assert!(link.active.lock().unwrap().is_none());
}

#[tokio::test]
async fn remember_verified_link_restore_manual_controls_and_retire_on_rejection() {
    let pass = uuid::Uuid::new_v4().to_string();
    let server = MockServer::builder()
        .passphrase(pass.clone())
        .actions([("v_lights", "flight")])
        .frames((1..=200).map(|sequence| TelemetryStreamResponse {
            header: Some(FrameHeader {
                sequence,
                ..Default::default()
            }),
            actor: Some(ActorFrame {
                state: Some(ActorState {
                    locomotion: 3,
                    crew_role: 1,
                    seat_name: "Pilot".into(),
                    ..Default::default()
                }),
                ..Default::default()
            }),
            vehicle: Some(VehicleFrame {
                state: Some(VehicleState {
                    class_name: "Synthetic".into(),
                    ..Default::default()
                }),
            }),
            game: Some(GameFrame {
                state: 3,
                ..Default::default()
            }),
            ..Default::default()
        }))
        .start()
        .await;
    let port = server.addr().port();
    let store = Memory::default();
    let link = fresh(&store);
    assert_eq!(link.switch(Selection::Startup).unwrap().port, None);
    assert!(link.next().await.is_err());
    let manual = |secret: String, remember| Selection::Manual {
        secret,
        port,
        armed: true,
        remember,
    };
    link.switch(manual(uuid::Uuid::new_v4().to_string(), true))
        .unwrap();
    until(&link, "unauthenticated").await;
    assert!(store.read().unwrap().is_none());
    for remember in [false, true] {
        link.switch(manual(pass.clone(), remember)).unwrap();
        assert!(store.read().unwrap().is_none());
        let update = until(&link, "connected").await;
        assert!(!serde_json::to_string(&update).unwrap().contains(&pass));
        assert_eq!(update.credential, remember.then_some("saved"));
        assert_eq!(store.read().unwrap().is_some(), remember);
    }
    link.switch(Selection::Disconnect).unwrap();
    drop(link);
    let link = fresh(&store);
    let info = link.switch(Selection::Startup).unwrap();
    assert_eq!(info.port, Some(port));
    assert!(!serde_json::to_string(&info).unwrap().contains(&pass));
    let epoch = tokio::time::timeout(Duration::from_secs(4), async {
        loop {
            let update = link.next().await.unwrap();
            assert_ne!(update.batch.action_state, "readonly");
            if update.batch.armed {
                break update.batch.epoch;
            }
        }
    })
    .await
    .unwrap();
    let feed = link.active.lock().unwrap().as_ref().unwrap().feed.clone();
    let deck = telemetry::Deck::new(Arc::downgrade(&feed), None);
    let view = deck.view(epoch, std::time::Instant::now());
    assert_eq!(view["state"], "ready");
    assert!(server.counters().trigger_calls.is_empty());
    let tap = serde_json::from_value(
        serde_json::json!({"ticket":view["ticket"],"name":"v_lights","hold":0}),
    )
    .unwrap();
    let reply = telemetry::Deck::submit(Arc::downgrade(&deck), tap).await;
    assert_eq!(reply["status"], 1);
    assert_eq!(server.counters().trigger_calls.len(), 1);
    server.reconfigure(|b| b.passphrase = Some(uuid::Uuid::new_v4().to_string()));
    let rejected = until(&link, "unauthenticated").await;
    assert_eq!(rejected.credential, Some("forgotten"));
    assert!(rejected.batch.retry_ms.is_none());
    assert!(store.read().unwrap().is_none());
    assert_eq!(fresh(&store).switch(Selection::Startup).unwrap().port, None);
    server.shutdown().await;
}

#[tokio::test]
async fn cancel_pending_save_and_never_dial_corrupt_profile() {
    let store = Memory::default();
    let link = fresh(&store);
    store
        .save(&Profile {
            port: 80,
            secret: uuid::Uuid::new_v4().to_string(),
        })
        .unwrap();
    assert!(link.switch(Selection::Startup).is_err());
    assert!(link.next().await.is_err());
    link.forget().unwrap();
    link.forget().unwrap();
    let server = MockServer::builder()
        .frames([TelemetryStreamResponse {
            header: Some(FrameHeader::default()),
            game: Some(GameFrame::default()),
            ..Default::default()
        }])
        .start()
        .await;
    link.switch(Selection::Manual {
        port: server.addr().port(),
        secret: uuid::Uuid::new_v4().to_string(),
        armed: false,
        remember: true,
    })
    .unwrap();
    link.forget().unwrap();
    until(&link, "connected").await;
    assert!(store.read().unwrap().is_none());
    assert!(link.switch(Selection::Saved { armed: false }).is_err());
    assert_eq!(
        until(&link, "connected").await.batch.action_state,
        "readonly"
    );
    server.shutdown().await;
}
