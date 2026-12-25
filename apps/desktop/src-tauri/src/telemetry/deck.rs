//! Short-lived, single-use gesture tickets. One owner per local cockpit session.
use super::{Feed, Mutex, VecDeque};
use serde::Deserialize;
use serde_json::{json, Value};
use std::{
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc, Weak,
    },
    time::{Duration, Instant},
};
use uuid::Uuid;

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct Gesture {
    name: String,
    hold: u32,
    ticket: String,
}

#[derive(Default)]
struct Tickets {
    epoch: Option<u64>,
    issued: VecDeque<(String, Instant)>,
}

pub(crate) struct Deck {
    pub feed: Weak<Feed>,
    revoked: AtomicBool,
    deadline: Option<Instant>,
    tickets: Mutex<Tickets>,
}

impl Deck {
    pub fn new(feed: Weak<Feed>, deadline: Option<Instant>) -> Arc<Self> {
        Arc::new(Self {
            feed,
            revoked: AtomicBool::new(false),
            deadline,
            tickets: Mutex::default(),
        })
    }
    #[cfg(test)]
    pub fn revoke(&self) {
        self.revoked.store(true, Ordering::Release);
    }
    pub fn active(&self) -> bool {
        !self.revoked.load(Ordering::Acquire) && self.deadline.is_none_or(|t| t > Instant::now())
    }
    pub fn view(&self, epoch: u64, at: Instant) -> Value {
        let Some(feed) = self.feed.upgrade() else {
            return Value::Null;
        };
        let mut tickets = self.tickets.lock().unwrap();
        let mut view = json!({"epoch":epoch});
        let state = feed.state.lock().unwrap();
        let status = if !self.active() || !feed.armed {
            "readonly"
        } else if epoch != state.epoch
            || !state.controllable()
            || at.elapsed() >= Duration::from_millis(500)
        {
            "locked"
        } else {
            state.list_status.unwrap_or("loading")
        };
        view["state"] = json!(status);
        if status != "ready" {
            *tickets = Tickets::default();
            return view;
        }
        if tickets.epoch != Some(epoch) {
            tickets.issued.clear();
            tickets.epoch = Some(epoch);
            view["actions"] = json!(state.actions);
        }
        drop(state);
        let token = Uuid::new_v4().simple().to_string();
        view["ticket"] = json!(token);
        if tickets.issued.len() == 32 {
            tickets.issued.pop_front();
        }
        tickets.issued.push_back((token, at));
        view
    }
    pub async fn submit(owner: Weak<Self>, command: Gesture) -> Value {
        match Self::dispatch(owner, command).await {
            Ok(status) => json!({"status":status}),
            Err(error) => json!({"error":error}),
        }
    }
    async fn dispatch(owner: Weak<Self>, command: Gesture) -> Result<i32, &'static str> {
        let stale = "请求已过期或重复 · 请核对当前状态";
        let (feed, epoch, at) = {
            let deck = owner.upgrade().ok_or(stale)?;
            let mut tickets = deck.tickets.lock().unwrap();
            let index = tickets
                .issued
                .iter()
                .position(|(key, _)| key == &command.ticket)
                .ok_or(stale)?;
            let at = tickets.issued[index].1;
            // Consume before validation, including a refusal or a lost reply. Never enqueue a tap.
            tickets.issued.clear();
            (
                deck.feed.upgrade().ok_or(stale)?,
                tickets.epoch.ok_or(stale)?,
                at,
            )
        };
        if !matches!(command.hold, 0 | 800) {
            return Err("不支持此保持时长");
        }
        let valid = || {
            at.elapsed() < Duration::from_millis(800) && owner.upgrade().is_some_and(|d| d.active())
        };
        // A roster refresh can itself advance the epoch. Preserve the specific refusal;
        // the client discards old replies when it receives a newer context.
        let receipt = feed.tap_if(&command.name, command.hold, epoch, valid).await;
        if !owner.upgrade().is_some_and(|d| d.active()) {
            return Err("设备会话已结束，请核对游戏状态");
        }
        receipt
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use sc_telemetry_mock::{ListActions, MockServer};
    use sc_telemetry_proto::v1::*;

    fn pilot(sequence: u64) -> TelemetryStreamResponse {
        TelemetryStreamResponse {
            header: Some(FrameHeader {
                sequence,
                ..Default::default()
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
                    class_name: "Synthetic".into(),
                    ..Default::default()
                }),
            }),
            ..Default::default()
        }
    }
    async fn setup() -> (MockServer, Arc<Feed>, u64) {
        let mock = MockServer::builder()
            .frames((1..=400).map(pilot))
            .list_actions(ListActions::Ok(vec![TriggerableAction {
                action_name: "v_lights".into(),
                category: "flight".into(),
                holdable: true,
            }]))
            .start()
            .await;
        let feed = Arc::new(Feed::start(mock.addr(), String::new(), true));
        let epoch = tokio::time::timeout(Duration::from_secs(4), async {
            loop {
                let batch = Feed::next_batch(Arc::downgrade(&feed)).await.unwrap();
                if batch.armed {
                    break batch.epoch;
                }
            }
        })
        .await
        .unwrap();
        (mock, feed, epoch)
    }
    fn gesture(deck: &Deck, epoch: u64, hold: u32) -> Gesture {
        let view = deck.view(epoch, Instant::now());
        Gesture {
            name: "v_lights".into(),
            hold,
            ticket: view["ticket"].as_str().unwrap().to_owned(),
        }
    }
    #[tokio::test]
    async fn simultaneous_screens_share_a_single_flight_and_never_retry_a_timeout() {
        let (mock, feed, epoch) = setup().await;
        let a = Deck::new(Arc::downgrade(&feed), None);
        let b = Deck::new(Arc::downgrade(&feed), None);
        mock.reconfigure(|m| {
            m.triggers.error = Some((tonic::Code::DeadlineExceeded, "lost".into()))
        });
        let first = gesture(&a, epoch, 800);
        let repeat = Gesture {
            ticket: first.ticket.clone(),
            ..gesture(&a, epoch, 800)
        };
        let (x, y) = tokio::join!(biased;
            Deck::dispatch(Arc::downgrade(&a), first),
            Deck::dispatch(Arc::downgrade(&b), gesture(&b, epoch, 0)));
        assert!(x.unwrap_err().contains("未知"));
        assert!(y.unwrap_err().contains("处理中"));
        assert!(Deck::dispatch(Arc::downgrade(&b), gesture(&b, epoch, 0))
            .await
            .unwrap_err()
            .contains("限频"));
        tokio::time::sleep(Duration::from_millis(820)).await;
        assert!(Deck::dispatch(Arc::downgrade(&a), repeat).await.is_err());
        assert_eq!(mock.counters().trigger_holds, vec![Some(800)]);
        // Let tonic drain the aborted client before requesting graceful server shutdown.
        drop(feed);
        tokio::time::sleep(Duration::from_millis(50)).await;
        tokio::time::timeout(Duration::from_secs(5), mock.shutdown())
            .await
            .expect("mock did not release the stream");
    }
    #[tokio::test]
    async fn tickets_cannot_cross_devices_epochs_or_lease_lifetimes() {
        let (mock, feed, epoch) = setup().await;
        let owner = || Deck::new(Arc::downgrade(&feed), None);
        let a = owner();
        let b = owner();
        let expired = Deck::new(Arc::downgrade(&feed), Some(Instant::now()));
        assert!(expired.view(epoch, Instant::now()).get("actions").is_none());
        assert!(Deck::dispatch(Arc::downgrade(&b), gesture(&a, epoch, 0))
            .await
            .is_err());
        let revoked = gesture(&b, epoch, 0);
        b.revoke();
        assert!(Deck::dispatch(Arc::downgrade(&b), revoked).await.is_err());
        let old = gesture(&a, epoch, 0);
        a.tickets.lock().unwrap().issued.back_mut().unwrap().1 -= Duration::from_secs(1);
        assert!(Deck::dispatch(Arc::downgrade(&a), old).await.is_err());
        let stale = gesture(&a, epoch, 0);
        feed.cancel();
        assert!(Deck::dispatch(Arc::downgrade(&a), stale).await.is_err());
        assert!(mock.counters().trigger_calls.is_empty());
        // Let tonic drain the aborted client before requesting graceful server shutdown.
        drop(feed);
        tokio::time::sleep(Duration::from_millis(50)).await;
        tokio::time::timeout(Duration::from_secs(5), mock.shutdown())
            .await
            .expect("mock did not release the stream");
    }
}
