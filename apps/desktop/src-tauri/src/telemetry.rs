//! Reader and action gate. A connection never generates a gesture.
use serde::{Serialize, Serializer};
use std::{
    collections::{HashSet, VecDeque},
    net::SocketAddr,
    sync::{
        atomic::{AtomicU64, Ordering},
        Arc, Mutex,
    },
    time::{Duration, Instant},
};
use tokio::{
    task::JoinHandle,
    time::{sleep, timeout, timeout_at},
};
use tonic::{
    transport::{Channel, Endpoint},
    Code, Request,
};
use zeroize::Zeroizing;

fn decimal<T: ToString, S: Serializer>(n: &T, s: S) -> Result<S::Ok, S::Error> {
    s.serialize_str(&n.to_string())
}
pub mod v1 {
    tonic::include_proto!("sc.game.telemetry.v1");
}
use v1::{
    game_telemetry_service_client::GameTelemetryServiceClient, ListTriggerableActionsRequest,
    TelemetryStreamRequest, TelemetryStreamResponse as Frame, TriggerGameActionRequest,
    TriggerableAction,
};

type Client = GameTelemetryServiceClient<Channel>;
// Match sc-5.0.4 sc-telemetry-client::conn for TCP. The game can hold even
// the response headers until it has a frame (Viewer grpc.rs), so bound startup
// separately from both action RPCs and an established stream.
const CONNECT: Duration = Duration::from_secs(5);
const FIRST_FRAME: Duration = Duration::from_secs(30);
const RPC: Duration = Duration::from_secs(2);
const STALE: Duration = Duration::from_millis(1500);
const LIMIT: usize = 80;
static EPOCH: AtomicU64 = AtomicU64::new(1);

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn socket_failures_use_local_codes_not_raw_messages_or_auth_status() {
        use std::io::{Error, ErrorKind};
        for (kind, expected) in [
            (ErrorKind::ConnectionRefused, "refused"),
            (ErrorKind::TimedOut, "timeout"),
            (ErrorKind::PermissionDenied, "permission"),
            (ErrorKind::NetworkUnreachable, "unreachable"),
        ] {
            assert_eq!(
                connect_detail(&Error::new(kind, "private context")),
                expected
            );
        }
        assert_eq!(connect_detail(&std::fmt::Error), "unreachable");
    }
    #[test]
    fn invalidation_clears_incident_and_action_context() {
        let mut s = State {
            life: LifeLock::Downed,
            ..Default::default()
        };
        s.invalidate("disconnected");
        assert!(s.life == LifeLock::Clear);
        s.actions.push(TriggerableAction::default());
        s.push(Frame {
            events: Some(v1::EventsFrame {
                events: vec![v1::GameEvent { r#type: 4 }],
            }),
            ..Frame::default()
        });
        assert!(s.actions.is_empty());
    }
    #[test]
    fn downed_pilot_requires_new_entry_and_fresh_action_list() {
        let mut state = State::default();
        let mut pilot = Frame {
            game: Some(v1::GameFrame {
                state: 3,
                ..Default::default()
            }),
            actor: Some(v1::ActorFrame {
                state: Some(v1::ActorState {
                    locomotion: 3,
                    crew_role: 1,
                    ..Default::default()
                }),
                ..Default::default()
            }),
            vehicle: Some(v1::VehicleFrame {
                state: Some(v1::VehicleState {
                    class_name: "fixture".into(),
                    ..Default::default()
                }),
            }),
            ..Default::default()
        };
        state.push(pilot.clone());
        let old = state.epoch;
        state.actions.push(TriggerableAction::default());
        pilot.events = Some(v1::EventsFrame {
            events: vec![v1::GameEvent { r#type: 6 }],
        });
        state.push(pilot.clone());
        pilot.events = None;
        state.push(pilot.clone());
        assert!(state.seat.is_none() && state.actions.is_empty());
        assert_ne!(state.epoch, old);
        let locked = state.epoch;
        pilot.events = Some(v1::EventsFrame {
            events: vec![v1::GameEvent { r#type: 3 }],
        });
        state.push(pilot.clone());
        assert!(state.seat.is_some());
        assert_ne!(state.epoch, locked);
        assert!(state.actions.is_empty());

        for (events, ready) in [
            (vec![6, 3], false),
            (vec![2, 3], false),
            (vec![3], false),
            (vec![6, 3], false),
            (vec![5], true),
            (vec![3, 6], false),
            (vec![1], true),
        ] {
            pilot.events = Some(v1::EventsFrame {
                events: events
                    .into_iter()
                    .map(|r#type| v1::GameEvent { r#type })
                    .collect(),
            });
            state.push(pilot.clone());
            assert_eq!(state.seat.is_some(), ready);
        }
    }
    #[test]
    fn late_reader_cannot_restore_a_rejected_connection() {
        let mut s = State::default();
        s.push(Frame::default());
        s.invalidate("unauthenticated");
        let epoch = s.epoch;
        s.push(Frame::default());
        assert_eq!(s.status, "unauthenticated");
        assert_eq!(s.epoch, epoch);
        assert!(s.fresh.is_none() && s.frames.is_empty());
    }
    #[tokio::test]
    async fn pending_reader_wakes_on_samples_and_invalidation_without_holding_the_feed() {
        let state = Arc::new(Mutex::new(State::default()));
        let feed = Arc::new(Feed {
            state: state.clone(),
            armed: false,
            gate: tokio::sync::Mutex::new(()),
            task: tokio::spawn(std::future::pending()),
        });
        let read = || Feed::next_batch(Arc::downgrade(&feed));
        for _ in 0..3 {
            state.lock().unwrap().push(Frame::default());
        }
        let batch = timeout(Duration::from_millis(100), read())
            .await
            .unwrap()
            .unwrap();
        assert_eq!(batch.frames.len(), 3);
        let pending = tokio::spawn(read());
        tokio::task::yield_now().await;
        assert!(!pending.is_finished());
        state.lock().unwrap().invalidate("stale");
        let b = timeout(Duration::from_millis(100), pending)
            .await
            .unwrap()
            .unwrap()
            .unwrap();
        assert_eq!(b.status, "stale");
        assert!(b.frames.is_empty());
        let pending = tokio::spawn(read());
        tokio::task::yield_now().await;
        let weak = Arc::downgrade(&feed);
        drop(feed);
        assert!(weak.upgrade().is_none());
        state.lock().unwrap().invalidate("disconnected");
        assert!(pending.await.unwrap().is_none());
    }
    #[test]
    fn ordinary_samples_do_not_evict_discrete_events() {
        let mut s = State::default();
        for _ in 0..LIMIT {
            s.push(Frame {
                events: Some(v1::EventsFrame {
                    events: vec![v1::GameEvent { r#type: 4 }],
                }),
                ..Frame::default()
            });
        }
        s.push(Frame::default());
        assert_eq!(
            s.frames.iter().filter(|f| f.events.is_some()).count(),
            LIMIT
        );
    }
}
fn epoch() -> u64 {
    EPOCH.fetch_add(1, Ordering::Relaxed)
}

#[derive(Serialize)]
pub struct Batch {
    pub status: &'static str,
    // Mobile FFI supplies a local troubleshooting hint without changing desktop status codes.
    #[serde(skip)]
    pub link_detail: Option<&'static str>,
    pub epoch: u64,
    pub generation: u64,
    // A new snapshot replaces the entire list. Ordinary telemetry batches omit it.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub actions: Option<Vec<TriggerableAction>>,
    pub list_state: &'static str,
    pub frames: VecDeque<Frame>,
    pub dropped: usize,
    pub armed: bool,
    pub received: u64,
    pub age_ms: Option<u64>,
    pub retry_ms: Option<u64>,
    pub action_state: &'static str,
}
// Field treatment is not a respawn. Display-side vital estimates never authorize actions.
#[derive(Default, PartialEq)]
enum LifeLock {
    #[default]
    Clear,
    Downed,
    Dead,
}
#[derive(Default)]
struct State {
    changed: Arc<tokio::sync::Notify>,
    status: &'static str,
    link_detail: Option<&'static str>,
    received: u64,
    retry_at: Option<Instant>,
    list_status: Option<&'static str>,
    frames: VecDeque<Frame>,
    dropped: usize,
    epoch: u64,
    generation: u64,
    actions: Vec<TriggerableAction>,
    list_pending: bool,
    // Only an active stream has credentials available for action requests.
    client: Option<(Client, Arc<Zeroizing<String>>)>,
    seat: Option<(String, String)>,
    life: LifeLock,
    fresh: Option<Instant>,
    ready: Option<Instant>,
}
type Shared = Arc<Mutex<State>>;
#[path = "telemetry/deck.rs"]
mod deck;
pub(crate) use deck::{Deck, Gesture};
impl State {
    fn controllable(&self) -> bool {
        self.status == "connected"
            && self.seat.is_some()
            && self
                .fresh
                .is_some_and(|t| t.elapsed() < Duration::from_millis(500))
    }
    fn replace_list(&mut self, actions: Vec<TriggerableAction>) {
        self.epoch = epoch();
        self.list_status = Some(if actions.is_empty() { "empty" } else { "ready" });
        self.actions = actions;
        self.list_pending = true;
        self.changed.notify_one();
    }
    fn clear_actions(&mut self) {
        self.actions.clear();
        self.list_status = None;
        self.list_pending = false;
    }
    fn invalidate(&mut self, status: &'static str) {
        self.dropped += self.frames.len();
        self.frames.clear();
        self.status = status;
        self.link_detail = None;
        self.client = None;
        self.clear_actions();
        self.retry_at = None;
        self.fresh = None;
        self.seat = None;
        self.life = LifeLock::Clear;
        self.epoch = epoch();
        self.generation = self.epoch;
        self.changed.notify_one();
    }
    fn push(&mut self, frame: Frame) {
        // An action RPC can revoke this feed while the reader is already polling a frame.
        // Cancellation alone cannot prevent that final poll from reaching this lock.
        if self.status == "unauthenticated" {
            return;
        }
        use v1::game_event::GameEventType::*;
        if frame.game.as_ref().is_some_and(|g| g.state == 1) {
            self.life = LifeLock::Clear;
        }
        let mut changed = false;
        let mut seat_event = None;
        let mut injured_now = false;
        for e in frame.events.iter().flat_map(|x| &x.events) {
            changed = true;
            match e.r#type() {
                ActorSpawn | ActorRespawn => self.life = LifeLock::Clear,
                ActorDead => {
                    self.life = LifeLock::Dead;
                    injured_now = true;
                }
                ActorDowned if self.life != LifeLock::Dead => {
                    self.life = LifeLock::Downed;
                    injured_now = true;
                }
                ActorEnterSeat => seat_event = Some(true),
                ActorLeaveSeat => seat_event = Some(false),
                _ => {}
            }
        }
        let actor = frame.actor.as_ref().and_then(|a| a.state.as_ref());
        // Only a subsequent SDK seat-entry event corroborated by actual seat state can
        // lift the downed lock without spawning. A new epoch still requires a fresh list.
        if self.life == LifeLock::Downed
            && !injured_now
            && seat_event == Some(true)
            && frame.game.as_ref().is_some_and(|g| g.state == 3)
            && actor.is_some_and(|a| a.locomotion == 3)
        {
            self.life = LifeLock::Clear;
        }
        let seat = actor
            .filter(|a| {
                seat_event != Some(false)
                    && a.crew_role == 1
                    && a.locomotion == 3
                    && self.life == LifeLock::Clear
                    && frame.turret.is_none()
            })
            .filter(|_| {
                frame
                    .game
                    .as_ref()
                    .is_some_and(|g| g.state == 3 && !g.menu_open)
            })
            .and_then(|a| {
                frame
                    .vehicle
                    .as_ref()?
                    .state
                    .as_ref()
                    .filter(|v| !v.class_name.is_empty())
                    .map(|v| (v.class_name.clone(), a.seat_name.clone()))
            });
        if changed || self.seat != seat {
            self.epoch = epoch();
            self.seat = seat;
            self.clear_actions();
        }
        self.received += 1;
        self.retry_at = None;
        self.fresh = Some(Instant::now());
        self.status = "connected";
        self.link_detail = None;
        // Reserve one extra slot for the latest state when all LIMIT queued frames are discrete.
        self.frames.push_back(frame);
        self.changed.notify_one();
        if self.frames.len() > LIMIT {
            let count = self.frames.len();
            let ordinary = self.frames.iter().take(count - 1).position(|f| {
                f.events.as_ref().is_none_or(|e| e.events.is_empty())
                    && f.actor
                        .as_ref()
                        .and_then(|a| a.state.as_ref())
                        .and_then(|a| a.tracked_contract.as_ref())
                        .and_then(|c| c.details.as_ref())
                        .is_none()
            });
            if ordinary.is_some() || count > LIMIT + 1 {
                self.frames.remove(ordinary.unwrap_or(0));
                self.dropped += 1;
            }
        }
    }
}

pub struct Feed {
    state: Shared,
    task: JoinHandle<()>,
    gate: tokio::sync::Mutex<()>,
    armed: bool,
}
impl Drop for Feed {
    fn drop(&mut self) {
        self.task.abort();
    }
}
impl Feed {
    pub fn start(addr: SocketAddr, secret: String, armed: bool) -> Self {
        assert!(addr.ip().is_loopback());
        Self::open(addr, secret, armed)
    }
    /// The mobile FFI validates a literal private game address before calling.
    pub(crate) fn open(addr: SocketAddr, secret: String, armed: bool) -> Self {
        let secret = Arc::new(Zeroizing::new(secret));
        let state = Arc::new(Mutex::new(State {
            status: "connecting",
            ..Default::default()
        }));
        let task = tokio::spawn(run(addr, secret, armed, state.clone()));
        Self {
            state,
            task,
            armed,
            gate: tokio::sync::Mutex::new(()),
        }
    }
    pub(crate) fn cancel(&self) {
        self.task.abort();
        self.state.lock().unwrap().invalidate("disconnected");
    }
    /// One host reader per feed. Coalesce wakeups, not the queued frames.
    /// A pending read must not keep a replaced connection or its credentials alive.
    pub async fn next_batch(feed: std::sync::Weak<Self>) -> Option<Batch> {
        let changed = feed.upgrade()?.state.lock().unwrap().changed.clone();
        let _ = timeout(Duration::from_millis(180), changed.notified()).await;
        Some(feed.upgrade()?.drain())
    }
    pub fn drain(&self) -> Batch {
        let mut s = self.state.lock().unwrap();
        let list_state = s.list_status.unwrap_or("loading");
        let action_state = if !self.armed {
            "readonly"
        } else if s.seat.is_none() {
            "locked"
        } else {
            list_state
        };
        Batch {
            status: s.status,
            link_detail: s.link_detail,
            received: s.received,
            age_ms: s.fresh.map(|t| t.elapsed().as_millis() as u64),
            retry_ms: s
                .retry_at
                .map(|t| t.saturating_duration_since(Instant::now()).as_millis() as u64),
            action_state,
            epoch: s.epoch,
            generation: s.generation,
            frames: std::mem::take(&mut s.frames),
            dropped: std::mem::take(&mut s.dropped),
            list_state,
            actions: std::mem::take(&mut s.list_pending).then(|| s.actions.clone()),
            armed: action_state == "ready",
        }
    }
    pub async fn tap(&self, name: &str, hold: u32, epoch: u64) -> Result<i32, &'static str> {
        self.tap_if(name, hold, epoch, || true).await
    }
    async fn tap_if(
        &self,
        name: &str,
        hold: u32,
        epoch: u64,
        authorized: impl Fn() -> bool,
    ) -> Result<i32, &'static str> {
        // Shared by all screens and the old desktop. No queue behind an outstanding RPC.
        let _pending = self.gate.try_lock().map_err(|_| "已有操作处理中")?;
        let check = |s: &State| {
            if !self.armed || !authorized() || s.epoch != epoch || !s.controllable() {
                return Err("座位、授权或会话已变更，操作锁定");
            }
            if protected(name)
                || s.list_status != Some("ready")
                || !s
                    .actions
                    .iter()
                    .any(|a| a.action_name == name && (hold == 0 || a.holdable && hold <= 10000))
            {
                return Err("当前场景不支持此动作或时长");
            }
            if s.ready.is_some_and(|until| until > Instant::now()) {
                return Err("限频，请稍后手动重试");
            }
            Ok(())
        };
        let (mut client, secret) = {
            let s = self.state.lock().unwrap();
            check(&s)?;
            s.client.clone().ok_or("连接已关闭")?
        };
        // The periodic list drives layout, not consent to use a key up to three seconds later.
        let list =
            request(ListTriggerableActionsRequest {}, &secret).map_err(|_| "凭据格式无效")?;
        let current = match timeout(RPC, client.list_triggerable_actions(list)).await {
            Ok(Ok(r)) => live_actions(r.into_inner().actions),
            Ok(Err(e)) if e.code() == Code::Unauthenticated => return self.rejected(),
            _ => return Err("无法核对动作清单 · 请检查 Game Telemetry Actions"),
        };
        {
            let mut s = self.state.lock().unwrap();
            check(&s)?;
            if current != s.actions {
                s.replace_list(current);
                return Err("可用动作已变化 · 请重新核对");
            }
            s.ready = Some(Instant::now() + Duration::from_millis(hold.max(200) as u64));
        }
        let req = request(
            TriggerGameActionRequest {
                action_name: name.into(),
                hold_ms: (hold > 0).then_some(hold),
            },
            &secret,
        )
        .map_err(|_| "凭据格式无效")?;
        // Never retry a trigger, including when the reply is lost.
        match timeout(RPC, client.trigger_game_action(req)).await {
            Ok(Ok(r)) => Ok(r.into_inner().status),
            Ok(Err(e)) if e.code() == Code::Unauthenticated => self.rejected(),
            Ok(Err(e)) if e.code() == Code::PermissionDenied => {
                Err("游戏拒绝 · 请检查 Game Telemetry Actions")
            }
            _ => Err("回执未知，不会重试"),
        }
    }
    fn rejected(&self) -> Result<i32, &'static str> {
        self.task.abort();
        self.state.lock().unwrap().invalidate("unauthenticated");
        Err("凭据已失效")
    }
}
// These commands require the dedicated safety flow in the game. Listing them is not consent.
fn protected(name: &str) -> bool {
    matches!(
        name.to_ascii_lowercase().as_str(),
        "v_eject" | "v_emergency_exit" | "v_self_destruct" | "v_jettison_volatile_cargo"
    )
}

// The game, not the translation table, owns action identity, order and hold support.
fn live_actions(actions: Vec<TriggerableAction>) -> Vec<TriggerableAction> {
    let mut seen = HashSet::new();
    actions
        .into_iter()
        .filter(|a| {
            !a.action_name.is_empty()
                && a.action_name.bytes().all(|b| b.is_ascii_graphic())
                && seen.insert(a.action_name.clone())
        })
        .collect()
}
fn request<T>(body: T, secret: &str) -> Result<Request<T>, Code> {
    let mut req = Request::new(body);
    if !secret.is_empty() {
        let bearer = Zeroizing::new(format!("Bearer {secret}"));
        let mut auth = tonic::metadata::MetadataValue::try_from(bearer.as_str())
            .map_err(|_| Code::Unauthenticated)?;
        auth.set_sensitive(true);
        req.metadata_mut().insert("authorization", auth);
    }
    Ok(req)
}

// Only classify the underlying socket error. Never expose an address, gRPC message
// or transport error string, and never interpret a local denial as a bad passphrase.
fn connect_detail(mut error: &(dyn std::error::Error + 'static)) -> &'static str {
    use std::io::{Error, ErrorKind};
    loop {
        if let Some(io) = error.downcast_ref::<Error>() {
            return match io.kind() {
                ErrorKind::ConnectionRefused => "refused",
                ErrorKind::TimedOut => "timeout",
                ErrorKind::PermissionDenied => "permission",
                _ => "unreachable",
            };
        }
        let Some(source) = error.source() else {
            return "unreachable";
        };
        error = source;
    }
}

enum Failure {
    Connect(&'static str),
    Rpc(Code),
}

async fn run(addr: SocketAddr, secret: Arc<Zeroizing<String>>, armed: bool, state: Shared) {
    let Ok(endpoint) = Endpoint::from_shared(format!("http://{addr}")) else {
        state.lock().unwrap().invalidate("incompatible");
        return;
    };
    let endpoint = endpoint.connect_timeout(CONNECT);
    let mut backoff = 1;
    loop {
        let started = tokio::time::Instant::now();
        let result = match endpoint.connect().await {
            Ok(channel) => subscribe(channel, &secret, armed, &state)
                .await
                .map_err(Failure::Rpc),
            Err(error) => Err(Failure::Connect(connect_detail(&error))),
        };
        let wait = {
            let mut s = state.lock().unwrap();
            if s.status == "unauthenticated" {
                return;
            }
            if s.fresh.is_some() && started.elapsed() > Duration::from_secs(10) {
                backoff = 1;
            }
            let (status, detail) = match result {
                Err(Failure::Rpc(Code::Unauthenticated | Code::PermissionDenied)) => {
                    s.invalidate("unauthenticated");
                    return;
                }
                Err(Failure::Rpc(Code::Unimplemented | Code::DataLoss | Code::InvalidArgument)) => {
                    s.invalidate("incompatible");
                    return;
                }
                Err(Failure::Connect(detail)) => ("disconnected", Some(detail)),
                Err(Failure::Rpc(Code::ResourceExhausted)) => ("limited", None),
                Err(Failure::Rpc(Code::DeadlineExceeded)) if s.fresh.is_none() => {
                    ("disconnected", Some("first_frame_timeout"))
                }
                Err(Failure::Rpc(Code::DeadlineExceeded)) => ("stale", None),
                _ if s.fresh.is_none() => ("disconnected", Some("unavailable")),
                _ => ("disconnected", None),
            };
            s.invalidate(status);
            s.link_detail = detail;
            let wait = Duration::from_secs(backoff);
            s.retry_at = Some(Instant::now() + wait);
            wait
        };
        sleep(wait).await;
        backoff = (backoff * 2).min(16);
    }
}
async fn subscribe(
    channel: Channel,
    secret: &Arc<Zeroizing<String>>,
    armed: bool,
    state: &Shared,
) -> Result<(), Code> {
    {
        let mut s = state.lock().unwrap();
        if s.status == "unauthenticated" {
            return Err(Code::Unauthenticated);
        }
        s.status = "connecting";
        s.link_detail = Some("waiting_frame");
        s.retry_at = None;
        s.changed.notify_one();
    }
    let mut client = Client::new(channel);
    let mut deadline = tokio::time::Instant::now() + FIRST_FRAME;
    let mut stream = timeout_at(
        deadline,
        client.telemetry_stream(request(TelemetryStreamRequest {}, secret)?),
    )
    .await
    .map_err(|_| Code::DeadlineExceeded)?
    .map_err(|e| e.code())?
    .into_inner();
    if armed {
        let mut s = state.lock().unwrap();
        if s.status == "unauthenticated" {
            return Err(Code::Unauthenticated);
        }
        s.client = Some((client.clone(), secret.clone()));
    }
    let refresh = tokio::sync::Notify::new();
    let read = async {
        let mut seq = None;
        loop {
            let frame = timeout_at(deadline, stream.message())
                .await
                .map_err(|_| Code::DeadlineExceeded)?
                .map_err(|e| e.code())?
                .ok_or(Code::Unavailable)?;
            // v1 guarantees header + game even in the front end. Actor, ship, debug etc. are optional.
            frame.game.as_ref().ok_or(Code::DataLoss)?;
            let n = frame.header.as_ref().ok_or(Code::DataLoss)?.sequence;
            if seq.is_some_and(|old| old >= n) {
                continue;
            }
            seq = Some(n);
            deadline = tokio::time::Instant::now() + STALE;
            let mut s = state.lock().unwrap();
            let first_frame = s.fresh.is_none();
            let before = s.epoch;
            s.push(frame);
            if first_frame || s.epoch != before {
                refresh.notify_one();
            }
        }
    };
    let list = async {
        loop {
            tokio::select! { _=refresh.notified()=>(), _=sleep(Duration::from_secs(3))=>() }
            let requested = {
                let s = state.lock().unwrap();
                // Discovery is read-only. Never request a list before the first authenticated frame.
                if s.status != "connected" || s.fresh.is_none() {
                    continue;
                }
                s.epoch
            };
            let req = request(ListTriggerableActionsRequest {}, secret)?;
            let (actions, status) = match timeout(RPC, client.list_triggerable_actions(req)).await {
                Ok(Ok(r)) => {
                    let allowed = live_actions(r.into_inner().actions);
                    let status = if allowed.is_empty() { "empty" } else { "ready" };
                    (allowed, status)
                }
                Ok(Err(e)) if e.code() == Code::Unauthenticated => {
                    return Err(Code::Unauthenticated)
                }
                _ => (Vec::new(), "failed"),
            };
            let mut s = state.lock().unwrap();
            if s.epoch == requested {
                // Invalidate in-flight UI selections when the game changes the roster in place.
                if s.list_status.is_some() && s.actions != actions {
                    s.epoch = epoch();
                }
                s.actions = actions;
                // One snapshot per discovery, not per frame. A later refresh also repairs a lost IPC reply.
                s.list_pending = true;
                s.list_status = Some(status);
                s.changed.notify_one();
            }
        }
    };
    tokio::select! {result=read=>result,result=list=>result}
}
