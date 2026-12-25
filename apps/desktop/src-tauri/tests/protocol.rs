use sc_telemetry_mock::MockServer;
use sc_telemetry_proto::v1::*;
use std::time::Duration;
use vega_deck_lib::telemetry::{Batch, Feed};

// Mock counters advance when the server enqueues a message, not when the
// client has decoded it. Keep frame and roster deltas until the client is ready.
async fn received(feed: &Feed, ready: impl Fn(&Batch) -> bool) -> Batch {
    tokio::time::timeout(Duration::from_secs(5), async {
        let mut batch = feed.drain();
        while !ready(&batch) {
            tokio::time::sleep(Duration::from_millis(10)).await;
            let mut next = feed.drain();
            if next.generation == batch.generation {
                batch.frames.append(&mut next.frames);
                next.frames = batch.frames;
                if next.epoch == batch.epoch && next.actions.is_none() {
                    next.actions = batch.actions;
                }
            }
            batch = next;
        }
        batch
    })
    .await
    .expect("timed out awaiting a client-side transition")
}

fn frame(n: u64) -> TelemetryStreamResponse {
    TelemetryStreamResponse {
        header: Some(FrameHeader {
            sequence: n,
            game_time_unix_ms: 1_800_000_000_000 + n as i64 * 50,
        }),
        game: Some(GameFrame {
            state: 3,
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
                class_name: "Test".into(),
                ..Default::default()
            }),
        }),
        events: (n == 1).then_some(EventsFrame {
            events: vec![GameEvent { r#type: 3 }],
        }),
        ..Default::default()
    }
}
#[tokio::test]
async fn mock_delivers_ordered_events_and_only_deliberate_actions() {
    let server = MockServer::builder()
        .frames((1..100).map(frame))
        .actions([
            ("v_lights", "flight"),
            ("v_atc_request", "comms"),
            ("next_patch_action", "future"),
            ("v_self_destruct", "ship"),
            ("v_emergency_exit", "seat"),
            ("v_lights", "duplicate"),
            ("", "invalid"),
        ])
        .start()
        .await;
    let feed = std::sync::Arc::new(Feed::start(server.addr(), String::new(), true));
    server.wait_for_frames_sent(3, Duration::from_secs(4)).await;
    let batch = received(&feed, |b| b.armed && b.frames.len() >= 2).await;
    assert_eq!(batch.status, "connected");
    assert!(batch.received >= batch.frames.len() as u64);
    assert!(batch.age_ms.is_some());
    assert_eq!(batch.retry_ms, None);
    assert_eq!(batch.action_state, "ready");
    assert!(batch.frames.len() >= 2);
    assert_eq!(batch.frames[0].events.as_ref().unwrap().events[0].r#type, 3);
    assert_eq!(batch.frames[1].header.as_ref().unwrap().sequence, 2);
    let json = serde_json::to_value(&batch).unwrap();
    assert_eq!(json["frames"][0]["events"]["events"][0]["type"], 3);
    assert_eq!(json["frames"][0]["header"]["sequence"], "1");
    assert_eq!(json["frames"][0]["actor"]["state"]["uec_balance"], "0");
    assert_eq!(json["list_state"], "ready");
    assert_eq!(json["actions"][1]["action_name"], "v_atc_request");
    let actions = batch.actions.as_ref().unwrap();
    assert_eq!(actions.len(), 5);
    assert_eq!(actions[0].category, "flight");
    assert_eq!(actions[1].action_name, "v_atc_request");
    assert_eq!(actions[2].category, "future");
    assert_eq!(actions[3].action_name, "v_self_destruct");
    assert!(
        feed.drain().actions.is_none(),
        "ordinary frames need no list"
    );
    assert!(server.counters().trigger_calls.is_empty());
    assert!(feed.tap("v_lights", 0, batch.epoch + 1).await.is_err());
    for (name, hold) in [
        ("other", 0),
        ("v_lights", 500),
        ("v_self_destruct", 0),
        ("v_emergency_exit", 0),
    ] {
        assert!(feed.tap(name, hold, batch.epoch).await.is_err());
    }
    assert_eq!(
        feed.tap("next_patch_action", 0, batch.epoch).await.unwrap(),
        1
    );
    assert!(feed.tap("v_lights", 0, batch.epoch).await.is_err());
    assert_eq!(server.counters().trigger_calls.len(), 1);
    drop(feed);
    tokio::time::sleep(Duration::from_millis(50)).await;
    tokio::time::timeout(Duration::from_secs(5), server.shutdown())
        .await
        .unwrap();
}
#[tokio::test]
async fn reconnect_rotates_generation_and_readonly_lists_but_never_triggers() {
    let server = MockServer::builder()
        .frames([frame(1)])
        .abort()
        .start()
        .await;
    let feed = Feed::start(server.addr(), String::new(), false);
    server.wait_for_frames_sent(1, Duration::from_secs(4)).await;
    server.reconfigure(|b| {
        b.frames = (1..100).map(frame).collect();
        b.after_frames = sc_telemetry_mock::AfterFrames::Freeze;
        b.list_actions = sc_telemetry_mock::ListActions::Ok(vec![TriggerableAction {
            action_name: "v_lights".into(),
            category: "flight".into(),
            holdable: true,
        }]);
    });
    server.wait_for_frames_sent(5, Duration::from_secs(5)).await;
    let b = received(&feed, |b| b.list_state == "ready").await;
    assert_ne!(b.generation, 0);
    assert!(!b.armed);
    assert_eq!(b.status, "connected");
    assert_eq!(b.action_state, "readonly");
    assert_eq!(b.list_state, "ready");
    assert!(b.actions.unwrap()[0].holdable);
    assert!(feed.tap("v_lights", 0, b.epoch).await.is_err());
    assert!(!server.counters().list_actions_calls.is_empty());
    assert!(server.counters().trigger_calls.is_empty());
}
#[tokio::test]
async fn main_menu_without_actor_is_connected_but_cannot_act() {
    let server = MockServer::builder()
        .frames((1..=120).map(|n| TelemetryStreamResponse {
            header: frame(n).header,
            game: Some(GameFrame {
                state: 1,
                ..Default::default()
            }),
            ..Default::default()
        }))
        .start()
        .await;
    let feed = Feed::start(server.addr(), String::new(), true);
    server.wait_for_frames_sent(4, Duration::from_secs(4)).await;
    let b = received(&feed, |b| b.list_state == "empty").await;
    assert_eq!(b.status, "connected");
    assert_eq!(b.action_state, "locked");
    assert_eq!(b.list_state, "empty");
    assert!(
        !b.armed
            && b.frames
                .iter()
                .all(|f| f.actor.is_none() && f.vehicle.is_none())
    );
    assert!(!server.counters().list_actions_calls.is_empty());
}

#[tokio::test]
async fn live_roster_change_revokes_old_keys_and_holds_without_reconnecting() {
    let server = MockServer::builder()
        .frames((1..=400).map(frame))
        .actions([("v_lights", "flight"), ("v_atc_request", "comms")])
        .start()
        .await;
    let feed = std::sync::Arc::new(Feed::start(server.addr(), String::new(), true));
    let snapshot = || async {
        tokio::time::timeout(Duration::from_secs(6), async {
            loop {
                let b = Feed::next_batch(std::sync::Arc::downgrade(&feed))
                    .await
                    .unwrap();
                if b.actions.is_some() {
                    break b;
                }
            }
        })
        .await
        .unwrap()
    };
    let initial = snapshot().await;
    assert_eq!(initial.actions.unwrap().len(), 2);
    server.reconfigure(|b| {
        b.list_actions = sc_telemetry_mock::ListActions::Ok(vec![TriggerableAction {
            action_name: "v_atc_request".into(),
            category: "comms".into(),
            holdable: true,
        }]);
    });
    let updated = snapshot().await;
    assert_eq!(updated.generation, initial.generation);
    assert_ne!(updated.epoch, initial.epoch);
    assert_eq!(updated.actions.unwrap().len(), 1);
    assert!(feed.tap("v_atc_request", 0, initial.epoch).await.is_err());
    assert!(feed.tap("v_lights", 0, updated.epoch).await.is_err());
    assert!(server.counters().trigger_calls.is_empty());
    assert_eq!(
        feed.tap("v_atc_request", 800, updated.epoch).await.unwrap(),
        1
    );
    server.reconfigure(|b| b.list_actions = sc_telemetry_mock::ListActions::Ok(vec![]));
    let empty = snapshot().await;
    assert_eq!(empty.list_state, "empty");
    assert!(!empty.armed && empty.actions.unwrap().is_empty());
    assert!(feed.tap("v_atc_request", 0, empty.epoch).await.is_err());
    assert_eq!(server.counters().trigger_calls.len(), 1);
}

#[tokio::test]
async fn action_service_denial_does_not_drop_telemetry() {
    let server = MockServer::builder()
        .frames((1..=300).map(frame))
        .fail_list_actions(tonic::Code::PermissionDenied, "disabled")
        .start()
        .await;
    let feed = Feed::start(server.addr(), String::new(), true);
    server
        .wait_for_list_actions_calls(1, Duration::from_secs(5))
        .await;
    let batch = tokio::time::timeout(Duration::from_secs(3), async {
        loop {
            let b = feed.drain();
            if b.action_state == "failed" {
                break b;
            }
            tokio::task::yield_now().await;
        }
    })
    .await
    .unwrap();
    assert_eq!(batch.status, "connected");
    assert!(!batch.armed);
    assert!(feed.tap("v_lights", 0, batch.epoch).await.is_err());
    assert!(server.counters().trigger_calls.is_empty());
}

#[tokio::test]
async fn a_removed_action_cannot_run_in_the_periodic_refresh_window() {
    let server = MockServer::builder()
        .frames((1..=160).map(frame))
        .actions([("v_lights", "flight")])
        .start()
        .await;
    let feed = std::sync::Arc::new(Feed::start(server.addr(), String::new(), true));
    let batch = tokio::time::timeout(Duration::from_secs(4), async {
        loop {
            let batch = Feed::next_batch(std::sync::Arc::downgrade(&feed))
                .await
                .unwrap();
            if batch.armed {
                break batch;
            }
        }
    })
    .await
    .unwrap();
    server.reconfigure(|b| b.list_actions = sc_telemetry_mock::ListActions::Ok(vec![]));
    assert!(feed.tap("v_lights", 0, batch.epoch).await.is_err());
    assert!(server.counters().trigger_calls.is_empty());
    drop(feed);
    tokio::time::sleep(Duration::from_millis(50)).await;
    tokio::time::timeout(Duration::from_secs(5), server.shutdown())
        .await
        .unwrap();
}

#[tokio::test]
async fn incomplete_frame_is_not_a_connection() {
    let server = MockServer::builder()
        .frames([TelemetryStreamResponse {
            header: Some(FrameHeader::default()),
            ..Default::default()
        }])
        .start()
        .await;
    let feed = Feed::start(server.addr(), String::new(), true);
    server
        .wait_for_stream_opens(1, Duration::from_secs(5))
        .await;
    tokio::time::timeout(Duration::from_secs(3), async {
        loop {
            let b = feed.drain();
            assert!(!b.armed && b.frames.is_empty());
            if b.status == "incompatible" {
                assert!(b.retry_ms.is_none());
                break;
            }
            tokio::task::yield_now().await;
        }
    })
    .await
    .unwrap();
}
#[tokio::test]
async fn revoked_stops_and_freeze_clears_the_frame() {
    let server = MockServer::builder()
        .frames([frame(1)])
        .passphrase("synthetic")
        .start()
        .await;
    let feed = Feed::start(server.addr(), "synthetic".to_owned(), false);
    server.wait_for_frames_sent(2, Duration::from_secs(4)).await;
    let live = received(&feed, |b| !b.frames.is_empty()).await;
    assert_eq!(live.frames.len(), 1);
    let stale = received(&feed, |b| b.status == "stale").await;
    assert_eq!(stale.status, "stale");
    assert!(stale.retry_ms.is_some());
    assert!(stale.age_ms.is_none());
    server.reconfigure(|b| b.passphrase = Some("rotated".into()));
    server
        .wait_for_stream_opens(2, Duration::from_secs(4))
        .await;
    let rejected = received(&feed, |b| b.status == "unauthenticated").await;
    assert_eq!(rejected.status, "unauthenticated");
    assert_eq!(rejected.age_ms, None);
    assert_eq!(rejected.retry_ms, None);
    assert!(!rejected.armed);
    assert!(rejected.frames.is_empty());
}
