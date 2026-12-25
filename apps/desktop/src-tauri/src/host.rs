//! Single owner of the live session. Views read snapshots; only this pump drains the feed.
use crate::{
    archive::{self, Query, Writer},
    credentials::Vault,
    lan::Lan,
    mirror::Display,
    session::{connection, Notice, Session},
    telemetry::Feed,
    Link, LinkInfo, Selection, Update,
};
use serde_json::{json, Value};
use std::{
    path::PathBuf,
    sync::{Arc, Mutex},
    time::{Duration, Instant},
};
use tokio::{sync::Notify, task::JoinHandle, time::timeout};

type Result<T> = std::result::Result<T, &'static str>;

pub struct Host {
    pub link: Link,
    pub lan: Lan,
    pub display: Display,
    dir: Option<PathBuf>,
    // Serialize explicit writer transitions without making display reads or
    // frame consumption wait for a database commit or a thread join.
    recording_gate: Mutex<()>,
    run: Mutex<Run>,
    changed: Notify,
}

#[derive(Default)]
struct Run {
    pump: Option<JoinHandle<()>>,
    session: Session,
    writer: Option<Writer>,
    error: Option<&'static str>,
    credential: Option<&'static str>,
    actions: Option<Value>,
    meta: Value,
    last_publish: Option<Instant>,
    // SSE sends each edge immediately. The private pipe may read less often,
    // so retain a bounded batch separately, never in the LAN projection.
    pending: Vec<Notice>,
    overflow: bool,
    exiting: bool,
    // Only the private pipe can authorize a restart, never a paired device.
    update: Option<UpdateTicket>,
}
struct UpdateTicket {
    id: String,
    devices: Option<(usize, usize, usize)>,
}
impl Run {
    fn take_writer(&mut self) -> Option<(Writer, archive::Recording)> {
        let writer = self.writer.take()?;
        let last = writer.final_sample(&self.session.snapshot);
        Some((writer, last))
    }
    fn finish(&mut self) -> Result<()> {
        if let Some((writer, last)) = self.take_writer() {
            writer.finish(last)?;
        }
        Ok(())
    }
    fn publish(&mut self, host: &Host, urgent: bool, epoch: u64) {
        if !urgent
            && self
                .last_publish
                .is_some_and(|at| at.elapsed() < Duration::from_millis(90))
        {
            return;
        }
        self.last_publish = Some(Instant::now());
        let snap = &self.session.snapshot;
        // The two projections are independent. A failed LAN server must not starve loopback.
        if let Err(err) = host
            .lan
            .publish(snap, epoch)
            .and(host.display.publish(snap))
        {
            self.error = Some(err);
        }
    }
    fn apply(&mut self, host: &Host, update: Update) {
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
        // A new SDK subscription may restart both the clock and sequence at
        // zero. Keep the recording choice, never its samples/counters/incident.
        if batch.status == "connected" && (reset || status_changed) && self.session.has_samples() {
            if let Some(writer) = &mut self.writer {
                if let Err(e) = writer.rotate(&self.session.snapshot) {
                    self.error = Some(e);
                    self.writer = None;
                }
            }
            self.session.new_segment();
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
        let mut sample = false;
        if batch.frames.is_empty() && status_changed {
            self.publish(host, true, batch.epoch);
        }
        let mut frames = std::mem::take(&mut batch.frames);
        while let Some(frame) = frames.pop_front() {
            let before = self.session.snapshot.transitions();
            sample |= self.session.accept(&frame);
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
            let urgent =
                !snap.notices.is_empty() || before != after || self.meta["epoch"] != batch.epoch;
            // Only the final sample in a drained batch matches its action context.
            self.publish(
                host,
                urgent,
                if frames.is_empty() { batch.epoch } else { 0 },
            );
        }
        if let Some(writer) = &self.writer {
            if let Err(err) = writer.checkpoint(&self.session.snapshot, sample || status_changed) {
                self.error = Some(err);
                self.writer = None;
            }
        }
        self.meta = json!({"status":batch.status,"epoch":batch.epoch,"generation":batch.generation,"list_state":batch.list_state,
            "received":batch.received,"age_ms":batch.age_ms,"retry_ms":batch.retry_ms,"armed":batch.armed,"action_state":batch.action_state,"dropped":batch.dropped});
        host.changed.notify_one();
    }
}

impl Host {
    pub fn new(vault: Option<Box<dyn Vault>>, dir: Option<PathBuf>) -> Arc<Self> {
        Arc::new(Self {
            link: Link::new(vault),
            lan: Lan::default(),
            display: Display::default(),
            dir,
            recording_gate: Mutex::default(),
            run: Mutex::default(),
            changed: Notify::new(),
        })
    }
    pub fn switch(self: &Arc<Self>, request: Selection) -> Result<LinkInfo> {
        let _guard = self.recording_gate.lock().unwrap();
        let mut run = self.run.lock().unwrap();
        if run.exiting {
            return Err("正在退出");
        }
        run.finish()?;
        let info = self.link.switch(request)?;
        if let Some(task) = run.pump.take() {
            task.abort();
        }
        self.stop_sharing();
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
                    run.apply(&host, update);
                }
            }));
        }
        Ok(info)
    }
    pub fn stop_sharing(&self) {
        self.lan.stop();
        self.display.stop();
    }
    fn update_allowed(run: &Run) -> Result<()> {
        if run.exiting {
            return Err("正在退出");
        }
        if run.writer.is_some() {
            return Err("黑匣子正在记录，请先在 09 停止记录，再重新发起更新");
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
        run.update = Some(UpdateTicket {
            id: id.clone(),
            devices: self.lan.summary(),
        });
        Ok(id)
    }
    pub(crate) fn cancel_update(&self, id: &str) {
        let mut run = self.run.lock().unwrap();
        if run.update.as_ref().is_some_and(|t| t.id == id) {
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
        let _guard = self.recording_gate.lock().unwrap();
        let mut run = self.run.lock().unwrap();
        // Final check and shutdown share the writer gate with remote Start.
        if let Some(id) = ticket {
            let pending = run.update.take();
            Self::update_allowed(&run)?;
            if !pending.is_some_and(|t| t.id == id && t.devices == self.lan.summary()) {
                return Err("连接、告警或记录状态已变化，请重新发起更新");
            }
        }
        run.exiting |= exit;
        if let Some(task) = run.pump.take() {
            task.abort();
        }
        self.link.switch(Selection::Disconnect)?;
        self.stop_sharing();
        self.changed.notify_waiters();
        let result = run.finish();
        *run = Run {
            exiting: run.exiting,
            ..Run::default()
        };
        result
    }
    pub fn record(&self, enabled: bool) -> Result<()> {
        self.archive(
            if enabled { Query::Start } else { Query::Stop },
            || Some(()),
        )
        .map(|_| ())
    }
    pub fn clear(&self) -> Result<()> {
        // Legacy Tauri already confirms a full purge in its own window.
        let recording = self.run.lock().unwrap().writer.is_some();
        let catalog = archive::index(self.dir.as_deref().ok_or("记录目录不可用")?, recording)?;
        if catalog.total == 0 {
            return Ok(());
        }
        self.archive(
            Query::Trim {
                keep: 0,
                confirmed: true,
                revision: catalog.revision,
            },
            || Some(()),
        )
        .map(|_| ())
    }
    // Order: writer gate -> run -> pairing book. A write is accepted at
    // the in-lock lease check, not at HTTP receipt. An accepted operation
    // is not retried or reversed if its caller disconnects during commit.
    pub(crate) fn archive<G>(
        &self,
        query: Query,
        authorize: impl Fn() -> Option<G>,
    ) -> Result<Value> {
        let dir = self.dir.as_deref().ok_or("记录目录不可用")?;
        let denied = "设备连接已失效";
        let _guard = query.writes().then(|| self.recording_gate.lock().unwrap());
        // Check before stopping a writer, then again in the deletion transaction
        // after its final sample, in case a reconnect created a new segment.
        if let Query::Trim {
            keep,
            confirmed: true,
            revision,
        } = &query
        {
            let recording = {
                let run = self.run.lock().unwrap();
                let _permit = authorize().ok_or(denied)?;
                run.writer.is_some()
            };
            archive::index(dir, recording)?.validate(*keep, revision)?;
        }
        let mut run = self.run.lock().unwrap();
        let permit = authorize().ok_or(denied)?;
        if run.exiting {
            return Err(denied);
        }
        let connected = run.session.snapshot.status == "connected";
        let recording = run.writer.is_some();
        let current = (connected && matches!(query, Query::Current))
            .then(|| run.session.snapshot.recording(0));
        match query {
            Query::Start => {
                if !connected {
                    return Err("请先连接游戏");
                }
                if !recording {
                    let (writer, ready) = Writer::start(dir.to_owned(), &run.session.snapshot)?;
                    run.update = None;
                    run.writer = Some(writer);
                    drop(permit);
                    drop(run);
                    if let Err(e) = ready.recv().unwrap_or(Err("无法初始化记录")) {
                        let failed = self.run.lock().unwrap().take_writer();
                        if let Some((writer, last)) = failed {
                            writer.finish(last)?;
                        }
                        return Err(e);
                    }
                }
                return Ok(json!({"recording":true}));
            }
            Query::Stop
            | Query::Trim {
                keep: 0 | 3,
                confirmed: true,
                ..
            } => {
                let writer = run.take_writer();
                drop(permit);
                drop(run);
                if let Some((writer, last)) = writer {
                    writer.finish(last)?;
                }
                if let Query::Trim { keep, revision, .. } = query {
                    archive::trim(dir, keep, &revision, recording, authorize)?;
                }
                return Ok(json!({"recording":false}));
            }
            Query::Trim { .. } => return Err("清理前请确认删除范围"),
            _ => (),
        }
        drop(permit);
        drop(run);
        let data = match query {
            Query::Open { id } => archive::open(dir, id)?.project(),
            Query::Current => {
                let mut data = current.map_or_else(|| json!({}), |c| c.project());
                data["recording"] = json!(recording);
                data["connected"] = json!(connected);
                data
            }
            Query::Index => {
                let catalog = archive::index(dir, recording)?;
                json!({"recording":recording,"connected":connected,"ids":catalog.ids,
                    "truncated":catalog.truncated,"total":catalog.total,"revision":catalog.revision})
            }
            _ => unreachable!(),
        };
        let _permit = authorize().ok_or(denied)?;
        Ok(data)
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
        view["recording"] = json!(run.writer.is_some());
        view["error"] = json!(run.error.take());
        view["credential"] = json!(run.credential.take());
        if let Some(actions) = run.actions.take() {
            view["actions"] = actions;
        }
        view["lan"] = json!(self.lan.summary().is_some());
        view["sharing"] = json!(self.display.active());
        Ok(view)
    }
    pub fn local_deck(&self, manual: bool) -> Option<Arc<crate::telemetry::Deck>> {
        let active = self.link.active.lock().unwrap();
        active
            .as_ref()
            .filter(|_| manual)
            .map(|a| crate::telemetry::Deck::new(Arc::downgrade(&a.feed), None))
    }
    // Private pipe only. Keep action tickets out of all shared snapshots and logs.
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
        Ok(
            json!({"frame":frame,"recording":run.writer.is_some(),"credential":run.credential.take(),
            "warning":run.error.take(),"devices":self.lan.summary()}),
        )
    }
    pub fn summary(&self) -> String {
        let run = self.run.lock().unwrap();
        let status = if run.pump.is_some() {
            connection(run.session.snapshot.status)
        } else {
            "未连接"
        };
        let local = if self.display.active() {
            "本机共享中"
        } else {
            "本机未共享"
        };
        let remote = self.lan.summary().map_or_else(
            || "设备共享已关".to_owned(),
            |(approved, pending, manual)| {
                format!(
                    "只读授权 {} · 操控授权 {manual} · 待批准 {pending}",
                    approved - manual
                )
            },
        );
        let recording = if run.writer.is_some() {
            " · 记录中"
        } else if run.error.is_some() {
            " · 请检查错误"
        } else {
            ""
        };
        format!("{status} · {local} · {remote}{recording}")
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
        let host = Host::new(None, None);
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
    async fn stop_sharing_keeps_recording_but_reload_and_exit_release_the_feed() {
        let dir = std::env::temp_dir().join(Uuid::new_v4().to_string());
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
        let host = Host::new(None, Some(dir.clone()));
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
        assert!(!dir.exists());
        let feed = Arc::downgrade(&host.link.active.lock().unwrap().as_ref().unwrap().feed);
        let before_record = host.update_ticket().unwrap();
        host.record(true).unwrap();
        assert!(host.commit_update(&before_record).is_err());
        assert!(host.update_ticket().is_err());
        host.record(true).unwrap();
        let url = host.display.set_enabled(true).await.unwrap();
        let addr = url
            .strip_prefix("http://")
            .unwrap()
            .split('/')
            .next()
            .unwrap();
        assert!(host.summary().contains("本机共享中"));
        host.stop_sharing();
        host.stop_sharing();
        assert!(host.summary().contains("记录中"));
        // Mock send completion only enqueues a frame. Observe both ends of
        // the progress interval on the host, using its bounded frame wait.
        timeout(Duration::from_secs(3), async {
            let baseline = host.frames().await.unwrap()["received"].as_u64().unwrap();
            loop {
                let view = host.frames().await.unwrap();
                assert_eq!(view["sharing"], false);
                assert_eq!(view["recording"], true);
                if view["received"].as_u64().unwrap() >= baseline + 8 {
                    break;
                }
            }
        })
        .await
        .expect("host stopped consuming telemetry after sharing stopped");
        assert_eq!(server.counters().stream_opens, 1);
        tokio::task::yield_now().await;
        assert!(tokio::net::TcpStream::connect(addr).await.is_err());
        host.clear().unwrap();
        host.reload();
        assert!(feed.upgrade().is_none());
        assert!(archive::access(&dir, "read", None).unwrap().is_empty());
        assert!(host.record(true).is_err());
        connect().unwrap();
        let fresh = host.frames().await.unwrap();
        assert_eq!(fresh["recording"], false);
        assert_eq!(fresh["lan"], false);
        assert!(!fresh["armed"].as_bool().unwrap_or(false));
        host.shutdown().unwrap();
        host.shutdown().unwrap();
        assert!(connect().is_err());
        server.shutdown().await;
        std::fs::remove_dir_all(dir).unwrap();
    }
}
