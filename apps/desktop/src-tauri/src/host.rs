//! Single owner of the live session. Views read snapshots; only this pump drains the feed.
use crate::{
    archive::{self, Writer},
    credentials::Vault,
    lan::Lan,
    mirror::Display,
    session::{connection, Session},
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
    exiting: bool,
}
impl Run {
    fn finish(&mut self) -> Result<()> {
        if let Some(writer) = self.writer.take() {
            writer.finish(&self.session.snapshot)?;
        }
        Ok(())
    }
    fn publish(&mut self, host: &Host, urgent: bool) {
        if !urgent
            && self
                .last_publish
                .is_some_and(|at| at.elapsed() < Duration::from_millis(90))
        {
            return;
        }
        self.last_publish = Some(Instant::now());
        let snap = &self.session.snapshot;
        if let Err(err) = host
            .lan
            .publish(snap)
            .and_then(|_| host.display.publish(snap))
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
        }
        if let Some(list) = batch.actions.take() {
            self.actions = Some(json!(list));
        }
        if reset || (status_changed && batch.status != "connected") {
            self.session.disconnect();
        }
        if status_changed {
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
            self.publish(host, true);
        }
        for frame in batch.frames.drain(..) {
            let before = self.session.snapshot.transitions();
            sample |= self.session.accept(&frame);
            let urgent =
                before != self.session.snapshot.transitions() || self.meta["epoch"] != batch.epoch;
            self.publish(host, urgent);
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
            run: Mutex::default(),
            changed: Notify::new(),
        })
    }
    pub fn switch(self: &Arc<Self>, request: Selection) -> Result<LinkInfo> {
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
    pub fn reload(&self) {
        if let Err(err) = self.reset(false) {
            eprintln!("{err}");
        }
    }
    pub fn shutdown(&self) -> Result<()> {
        self.reset(true)
    }
    fn reset(&self, exit: bool) -> Result<()> {
        let mut run = self.run.lock().unwrap();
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
        let mut run = self.run.lock().unwrap();
        if !enabled {
            return run.finish();
        }
        if run.exiting || run.session.snapshot.status != "connected" {
            return Err("请先连接游戏");
        }
        if run.writer.is_none() {
            let dir = self.dir.clone().ok_or("记录目录不可用")?;
            run.writer = Some(Writer::start(dir, &run.session.snapshot)?);
        }
        Ok(())
    }
    pub fn clear(&self) -> Result<()> {
        let mut run = self.run.lock().unwrap();
        run.finish()?;
        archive::access(self.dir.as_deref().ok_or("记录目录不可用")?, "clear", None)?;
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
            |(approved, pending)| format!("只读授权 {approved} · 待批准 {pending}"),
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
