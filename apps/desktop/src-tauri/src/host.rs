//! Single owner of the live session. Views read snapshots; only this pump drains the feed.
use crate::{
    credentials::Vault,
    session::{connection, Notice, Session},
    telemetry::Feed,
    Link, LinkInfo, Selection, Update,
};
use serde_json::{json, Value};
use std::{
    sync::{Arc, Mutex},
    time::{Duration, Instant},
};
use tokio::{sync::Notify, task::JoinHandle, time::timeout};

type Result<T> = std::result::Result<T, &'static str>;

pub struct Host {
    pub link: Link,
    run: Mutex<Run>,
    changed: Notify,
}

#[derive(Default)]
struct Run {
    pump: Option<JoinHandle<()>>,
    session: Session,
    credential: Option<&'static str>,
    actions: Option<Value>,
    meta: Value,
    // Coalesce frames but retain discrete notices between UI reads.
    pending: Vec<Notice>,
    overflow: bool,
    exiting: bool,
    // Only the private pipe can authorize a restart.
    update: Option<String>,
}
impl Run {
    fn apply(&mut self, update: Update) {
        let mut batch = update.batch;
        if update.credential.is_some() {
            self.credential = update.credential;
        }
        let status_changed = self.session.snapshot.status != batch.status;
        let reset = self.meta["generation"] != batch.generation;
        if reset || status_changed || self.meta["epoch"] != batch.epoch {
            self.actions = None;
            self.update = None;
        }
        if let Some(list) = batch.actions.take() {
            self.actions = Some(json!(list));
        }
        if reset || (status_changed && batch.status != "connected") {
            self.session.disconnect();
            self.pending.clear();
            self.overflow = false;
        }
        if reset || status_changed {
            self.session.snapshot.status = batch.status;
            self.session
                .snapshot
                .record("连接", connection(batch.status));
        }
        if batch.dropped != 0 {
            self.session.snapshot.record(
                "系统",
                &format!("队列移出 {} 帧 · 事件可能不完整", batch.dropped),
            );
        }
        for frame in batch.frames {
            let before = self.session.snapshot.transitions();
            self.session.accept(&frame);
            let snap = &self.session.snapshot;
            let after = snap.transitions();
            if snap.has_alarm() || before.scene != after.scene {
                self.update = None;
            }
            if before.scene != after.scene {
                self.overflow |= !self.pending.is_empty();
                self.pending.clear();
            }
            self.pending.extend_from_slice(&snap.notices);
            if self.pending.len() > 64 {
                self.pending.drain(..self.pending.len() - 64);
                self.overflow = true;
            }
        }
        self.meta = json!({"status":batch.status,"epoch":batch.epoch,"generation":batch.generation,"list_state":batch.list_state,
            "received":batch.received,"age_ms":batch.age_ms,"retry_ms":batch.retry_ms,"armed":batch.armed,"action_state":batch.action_state,"dropped":batch.dropped});
    }
}

impl Host {
    pub fn new(vault: Option<Box<dyn Vault>>) -> Arc<Self> {
        Arc::new(Self {
            link: Link::new(vault),
            run: Mutex::default(),
            changed: Notify::new(),
        })
    }
    pub fn switch(self: &Arc<Self>, request: Selection) -> Result<LinkInfo> {
        let mut run = self.run.lock().unwrap();
        if run.exiting {
            return Err("正在退出");
        }
        let info = self.link.switch(request)?;
        if let Some(task) = run.pump.take() {
            task.abort();
        }
        *run = Run::default();
        if let Some(active) = self.link.active.lock().unwrap().as_ref() {
            // Bind to this feed, not whatever feed happens to be active on the next poll.
            let feed = Arc::downgrade(&active.feed);
            let weak = Arc::downgrade(self);
            run.pump = Some(tokio::spawn(async move {
                while let Some(batch) = Feed::next_batch(feed.clone()).await {
                    let Some(host) = weak.upgrade() else { break };
                    let mut run = host.run.lock().unwrap();
                    let Ok(update) = host.link.verify(&feed, batch) else {
                        break;
                    };
                    run.apply(update);
                    host.changed.notify_one();
                }
            }));
        }
        Ok(info)
    }
    fn update_allowed(run: &Run) -> Result<()> {
        if run.exiting {
            return Err("正在退出");
        }
        if run.session.snapshot.has_alarm() {
            return Err("当前有实时告警，请处理后重新发起更新");
        }
        Ok(())
    }
    pub(crate) fn update_ticket(&self) -> Result<String> {
        let mut run = self.run.lock().unwrap();
        Self::update_allowed(&run)?;
        let id = uuid::Uuid::new_v4().to_string();
        run.update = Some(id.clone());
        Ok(id)
    }
    pub(crate) fn cancel_update(&self, id: &str) {
        let mut run = self.run.lock().unwrap();
        if run.update.as_deref() == Some(id) {
            run.update = None;
        }
    }
    pub(crate) fn commit_update(&self, ticket: &str) -> Result<()> {
        self.reset(true, Some(ticket))
    }
    pub fn reload(&self) {
        if let Err(err) = self.reset(false, None) {
            eprintln!("{err}");
        }
    }
    pub fn shutdown(&self) -> Result<()> {
        self.reset(true, None)
    }
    fn reset(&self, exit: bool, ticket: Option<&str>) -> Result<()> {
        let mut run = self.run.lock().unwrap();
        if let Some(id) = ticket {
            let pending = run.update.take();
            Self::update_allowed(&run)?;
            if pending.as_deref() != Some(id) {
                return Err("连接或告警状态已变化，请重新发起更新");
            }
        }
        run.exiting |= exit;
        if let Some(task) = run.pump.take() {
            task.abort();
        }
        self.link.switch(Selection::Disconnect)?;
        self.changed.notify_waiters();
        *run = Run {
            exiting: run.exiting,
            ..Run::default()
        };
        Ok(())
    }
    pub fn action_result(&self, feed: &Arc<Feed>, text: &str) {
        let mut run = self.run.lock().unwrap();
        if self
            .link
            .active
            .lock()
            .unwrap()
            .as_ref()
            .is_some_and(|a| Arc::ptr_eq(&a.feed, feed))
        {
            run.session.snapshot.record("操控", text);
        }
    }
    pub async fn frames(&self) -> Result<Value> {
        // One outstanding desktop read. A suspended reader coalesces notifications, not input.
        let _ = timeout(Duration::from_millis(200), self.changed.notified()).await;
        let mut run = self.run.lock().unwrap();
        if run.pump.is_none() {
            return Err("连接已关闭");
        }
        let mut view = run.meta.clone();
        if view.is_null() {
            view = json!({"status":"connecting","epoch":0,"generation":0,"received":0});
        }
        view["snapshot"] = json!(run.session.snapshot);
        view["credential"] = json!(run.credential.take());
        if let Some(actions) = run.actions.take() {
            view["actions"] = actions;
        }
        Ok(view)
    }
    pub fn local_deck(&self) -> Option<Arc<crate::telemetry::Deck>> {
        let active = self.link.active.lock().unwrap();
        active
            .as_ref()
            .map(|a| crate::telemetry::Deck::new(Arc::downgrade(&a.feed), None))
    }
    // Private pipe only. Keep action tickets out of snapshots and logs.
    pub async fn cockpit(
        &self,
        deck: Option<&crate::telemetry::Deck>,
        refresh: bool,
    ) -> Result<Value> {
        let _ = timeout(Duration::from_millis(200), self.changed.notified()).await;
        let mut run = self.run.lock().unwrap();
        if run.pump.is_none() {
            return Err("连接已关闭");
        }
        let mut frame = run.session.snapshot.public_input();
        if refresh {
            // First read after restore: current state, no catch-up speech or events.
            run.pending.clear();
            run.overflow = false;
        }
        frame["notices"] = json!(std::mem::take(&mut run.pending));
        frame["noticeGap"] = json!(std::mem::take(&mut run.overflow));
        if let Some(deck) = deck {
            frame["deck"] = deck.view(
                run.meta["epoch"].as_u64().unwrap_or_default(),
                Instant::now(),
            );
        }
        Ok(json!({"frame":frame,"credential":run.credential.take()}))
    }
    pub fn summary(&self) -> String {
        let run = self.run.lock().unwrap();
        let status = if run.pump.is_some() {
            connection(run.session.snapshot.status)
        } else {
            "未连接"
        };
        status.to_owned()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use sc_telemetry_mock::MockServer;
    use sc_telemetry_proto::v1::{FrameHeader, GameFrame, TelemetryStreamResponse};
    use uuid::Uuid;

    #[test]
    fn only_the_most_recent_update_ticket_can_close_the_host_once() {
        let host = Host::new(None);
        let cancelled = host.update_ticket().unwrap();
        host.cancel_update(&cancelled);
        assert!(host.commit_update(&cancelled).is_err());
        let first = host.update_ticket().unwrap();
        let second = host.update_ticket().unwrap();
        assert!(host.commit_update(&first).is_err());
        assert!(host.commit_update(&second).is_err());
        let fresh = host.update_ticket().unwrap();
        host.commit_update(&fresh).unwrap();
        assert!(host.commit_update(&fresh).is_err());
        assert!(host.switch(Selection::Startup).is_err());
    }

    #[tokio::test]
    async fn reload_and_exit_release_the_only_feed() {
        let server = MockServer::builder()
            .frames((1..=200).map(|n| TelemetryStreamResponse {
                header: Some(FrameHeader {
                    sequence: n,
                    game_time_unix_ms: n as i64 * 50,
                }),
                game: Some(GameFrame {
                    state: 1,
                    ..Default::default()
                }),
                ..Default::default()
            }))
            .start()
            .await;
        let host = Host::new(None);
        let connect = || {
            host.switch(Selection::Manual {
                port: server.addr().port(),
                secret: Uuid::new_v4().to_string(),
                armed: false,
                remember: false,
            })
        };
        assert!(host.summary().contains("未连接"));
        let before = host.update_ticket().unwrap();
        connect().unwrap();
        assert!(host.commit_update(&before).is_err());
        timeout(Duration::from_secs(3), async {
            while host.frames().await.unwrap()["status"] != "connected" {}
        })
        .await
        .unwrap();
        let feed = Arc::downgrade(&host.link.active.lock().unwrap().as_ref().unwrap().feed);
        // Mock send completion only enqueues a frame. Observe both ends of
        // the progress interval on the host, using its bounded frame wait.
        timeout(Duration::from_secs(3), async {
            let baseline = host.frames().await.unwrap()["received"].as_u64().unwrap();
            loop {
                let view = host.frames().await.unwrap();
                assert!(view.get("sharing").is_none());
                assert!(view.get("recording").is_none());
                assert!(view["snapshot"].get("history").is_none());
                assert!(view["snapshot"].get("incident").is_none());
                assert!(view["snapshot"].get("stats").is_none());
                if view["received"].as_u64().unwrap() >= baseline + 8 {
                    break;
                }
            }
        })
        .await
        .expect("host stopped consuming telemetry");
        assert_eq!(server.counters().stream_opens, 1);
        tokio::task::yield_now().await;
        let cockpit = host.cockpit(None, false).await.unwrap();
        assert!(cockpit.get("recording").is_none());
        assert!(cockpit["frame"].get("recording").is_none());
        assert!(cockpit["frame"]["state"].get("history").is_none());
        host.reload();
        assert!(feed.upgrade().is_none());
        connect().unwrap();
        let fresh = host.frames().await.unwrap();
        assert!(fresh.get("recording").is_none());
        assert!(fresh.get("lan").is_none());
        assert!(!fresh["armed"].as_bool().unwrap_or(false));
        host.shutdown().unwrap();
        host.shutdown().unwrap();
        assert!(connect().is_err());
        server.shutdown().await;
    }
}
