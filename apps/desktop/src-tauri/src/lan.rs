//! A single explicitly selected HTTPS listener. Admin operations are Tauri commands, never routes.
mod pairing;
use crate::telemetry::{Deck, Gesture};
mod tls;
use axum::{
    extract::Request,
    http::{header, HeaderMap, Method, StatusCode},
    middleware::{self, Next},
    response::{
        sse::{Event, Sse},
        IntoResponse, Response,
    },
    routing::{get, post},
    Router,
};
use base64::{engine::general_purpose::URL_SAFE_NO_PAD, Engine};
use hyper_util::{
    rt::{TokioIo, TokioTimer},
    service::TowerToHyperService,
};
use pairing::{Book, Device};
use serde::Serialize;
use serde_json::{json, Value};
use std::{
    convert::Infallible,
    io::Write,
    net::Ipv4Addr,
    sync::{Arc, Mutex},
    time::{Duration, Instant},
};
use tauri::Manager;
use tokio::{
    net::TcpListener,
    sync::broadcast,
    task::{JoinHandle, JoinSet},
    time::timeout,
};
use uuid::Uuid;

const PORT: u16 = 39421;
const COOKIE: &str = "__Host-vega21=";
const NO_SERVER: &str = "共享已关闭，请重新开启";

#[derive(Serialize, Clone, Copy)]
struct Network {
    ip: Ipv4Addr,
    mask: Ipv4Addr,
}
impl Network {
    fn local() -> Self {
        Self {
            ip: Ipv4Addr::LOCALHOST,
            mask: Ipv4Addr::BROADCAST,
        }
    }
    fn accepts(self, ip: Ipv4Addr) -> bool {
        if self.ip.is_loopback() {
            return ip == Ipv4Addr::LOCALHOST;
        }
        let mask = u32::from(self.mask);
        self.ip.is_private()
            && ip.is_private()
            && mask != 0
            && mask.leading_ones() == mask.count_ones()
            && (u32::from(self.ip) & mask) == (u32::from(ip) & mask)
    }
}
fn interfaces() -> Result<Vec<Network>, &'static str> {
    let mut nets = Vec::new();
    for nic in if_addrs::get_if_addrs().map_err(|_| "无法读取本机网卡")? {
        if let if_addrs::IfAddr::V4(v) = nic.addr {
            let net = Network {
                ip: v.ip,
                mask: v.netmask,
            };
            if v.ip.is_private() && net.accepts(v.ip) {
                nets.push(net);
            }
        }
    }
    nets.sort_by_key(|n| n.ip);
    nets.dedup_by_key(|n| n.ip);
    Ok(nets)
}
#[tauri::command]
pub fn lan_addresses() -> Result<Vec<Ipv4Addr>, &'static str> {
    Ok(interfaces()?.into_iter().map(|n| n.ip).collect())
}

#[derive(Default)]
struct Host {
    revision: u64,
    status: Option<&'static str>,
    server: Option<Server>,
}
#[derive(Default, Clone)]
pub struct Lan(Arc<Mutex<Host>>);
impl Lan {
    pub fn stop(&self) {
        let mut h = self.0.lock().unwrap();
        h.revision += 1;
        h.server.take();
        h.status = None;
    }
}
struct Server {
    id: String,
    origin: String,
    hub: Arc<Hub>,
    task: JoinHandle<()>,
    root: Vec<u8>,
    fingerprint: String,
}
impl Drop for Server {
    fn drop(&mut self) {
        self.task.abort();
        let mut book = self.hub.book.lock().unwrap();
        for slot in &book.devices {
            slot.revoke();
        }
        *book = Book::default();
    }
}
struct Hub {
    book: Mutex<Book>,
    // Only connection state is retained across subscriptions, never an old frame.
    status: Mutex<Option<&'static str>>,
    frames: broadcast::Sender<(Instant, u64, DisplayFrames)>,
}

#[derive(Serialize)]
pub struct Report {
    id: String,
    origin: String,
    fingerprint: String,
    connection: String,
    remaining: u64,
    devices: Vec<Device>,
    invite: Option<Invite>,
}
#[derive(Serialize)]
struct Invite {
    code: String,
    qr: Vec<String>,
}
impl Server {
    fn report(&self, full: bool) -> Result<Report, &'static str> {
        if self.task.is_finished() {
            return Err("HTTPS 服务已停止，请关闭共享后重试");
        }
        let mut book = self.hub.book.lock().unwrap();
        let now = Instant::now();
        book.prune(now);
        let invite = if let Some(ticket) = book.ticket.as_ref().filter(|_| full) {
            let content = format!("{}/#pair={}", self.origin, ticket.token);
            let qr = qrcode::QrCode::new(content).map_err(|_| "二维码生成失败")?;
            let rows = qr
                .to_colors()
                .chunks(qr.width())
                .map(|row| {
                    row.iter()
                        .map(|c| if *c == qrcode::Color::Dark { '1' } else { '0' })
                        .collect()
                })
                .collect();
            Some(Invite {
                code: ticket.code.clone(),
                qr: rows,
            })
        } else {
            None
        };
        Ok(Report {
            id: self.id.clone(),
            origin: self.origin.clone(),
            fingerprint: self.fingerprint.clone(),
            // Public trust anchor only. Never put an invitation or cookie in a link.
            connection: format!(
                "{}/v3/#ca={}",
                self.origin,
                URL_SAFE_NO_PAD.encode(&self.root)
            ),
            remaining: book.remaining(now),
            devices: book.devices.clone(),
            invite,
        })
    }
}

#[tauri::command]
pub async fn lan_start(
    app: tauri::AppHandle,
    lan: tauri::State<'_, Lan>,
    address: Ipv4Addr,
    confirmed: bool,
) -> Result<Report, &'static str> {
    let dir = app
        .path()
        .app_local_data_dir()
        .map_err(|_| "本机证书目录不可用")?
        .join("display-tls");
    // Legacy Tauri display-only host: never advertise a history grant.
    open(&lan, address, confirmed, dir, None, Default::default()).await
}
pub(crate) async fn open(
    lan: &Lan,
    address: Ipv4Addr,
    confirmed: bool,
    dir: std::path::PathBuf,
    deck: Option<&Deck>,
    host: std::sync::Weak<crate::host::Host>,
) -> Result<Report, &'static str> {
    if !confirmed {
        return Err("请先确认仅共享给自己的设备");
    }
    let network = if address == Ipv4Addr::LOCALHOST {
        Network::local()
    } else {
        interfaces()?
            .into_iter()
            .find(|n| n.ip == address)
            .ok_or("请选择当前网卡的私网 IPv4 地址")?
    };
    let version = {
        let h = lan.0.lock().unwrap();
        if h.server.is_some() {
            return Err("请先停止已有共享");
        }
        h.revision
    };
    let (creds, mut devices) = tokio::task::spawn_blocking(move || {
        let creds = tls::prepare(address, &dir)?;
        let mut devices = Book::default();
        if host.upgrade().is_some() {
            devices.load_trusted(
                dir.join(format!("devices-{}", creds.fingerprint)),
                Instant::now(),
            )?;
            devices.host = host;
        }
        Ok::<_, &'static str>((creds, devices))
    })
    .await
    .map_err(|_| "无法初始化证书")??;
    let server = start(network, creds).await?;
    let mut h = lan.0.lock().unwrap();
    if h.revision != version || h.server.is_some() {
        return Err("会话已切换，未启用共享");
    }
    if let Some(owner) = deck {
        devices.feed = owner.feed.clone();
    }
    {
        let mut book = server.hub.book.lock().unwrap();
        devices.ticket = book.ticket.take();
        *book = devices;
    }
    let report = server.report(true)?;
    *server.hub.status.lock().unwrap() = h.status;
    h.server = Some(server);
    Ok(report)
}
#[tauri::command]
pub fn lan_manage(
    lan: tauri::State<'_, Lan>,
    id: String,
    action: String,
    device: Option<String>,
    panel: Option<String>,
) -> Result<Option<Report>, &'static str> {
    manage(&lan, id, action, device, panel)
}
pub(crate) fn manage(
    lan: &Lan,
    id: String,
    action: String,
    device: Option<String>,
    panel: Option<String>,
) -> Result<Option<Report>, &'static str> {
    let mut h = lan.0.lock().unwrap();
    let server = h.server.as_ref().filter(|s| s.id == id).ok_or(NO_SERVER)?;
    match action.as_str() {
        "stop" => {
            h.server.take();
            h.revision += 1;
            return Ok(None);
        }
        "status" | "details" => (),
        "invite" => {
            server.hub.book.lock().unwrap().issue(Instant::now())?;
        }
        "grant" | "approve" | "assign" | "remove" => server.hub.book.lock().unwrap().change(
            &device.ok_or("缺少设备")?,
            &action,
            panel.as_deref().unwrap_or("resume"),
            Instant::now(),
        )?,
        _ => return Err("不支持的操作"),
    }
    server
        .report(action == "invite" || action == "details")
        .map(Some)
}
#[tauri::command]
pub fn lan_export(
    app: tauri::AppHandle,
    lan: tauri::State<'_, Lan>,
    id: String,
) -> Result<String, &'static str> {
    let dir = app.path().download_dir().map_err(|_| "下载目录不可用")?;
    export(&lan, id, dir)
}
pub(crate) fn export(
    lan: &Lan,
    id: String,
    dir: std::path::PathBuf,
) -> Result<String, &'static str> {
    let h = lan.0.lock().unwrap();
    let server = h.server.as_ref().filter(|s| s.id == id).ok_or(NO_SERVER)?;
    let filename = format!(
        "VEGA-{}-{}-{}.cer",
        server
            .origin
            .trim_start_matches("https://")
            .replace(':', "-"),
        &server.fingerprint[..12],
        &Uuid::new_v4().simple().to_string()[..6]
    );
    std::fs::File::create_new(dir.join(&filename))
        .and_then(|mut file| file.write_all(&server.root))
        .map_err(|_| "导出失败，请检查下载目录权限")?;
    Ok(filename)
}

// Closed projections only: neither includes credentials, action tickets, logs or recordings.
#[derive(Clone)]
struct DisplayFrames {
    cockpit: Arc<str>,
    legacy: Arc<str>,
}

fn public_frame(data: &Value) -> Result<DisplayFrames, &'static str> {
    let err = "副屏快照格式错误";
    fn fields(input: &Value, keys: &str) -> Value {
        let mut result = serde_json::Map::new();
        for key in keys.split_ascii_whitespace() {
            if let Some(v) = input.get(key).filter(|v| !v.is_array() && !v.is_object()) {
                result.insert(key.into(), v.clone());
            }
        }
        Value::Object(result)
    }
    fn list(input: &Value, keys: &str) -> Value {
        Value::Array(
            input
                .as_array()
                .into_iter()
                .flatten()
                .map(|item| fields(item, keys))
                .collect(),
        )
    }
    fn strings(input: &Value) -> Value {
        Value::Array(
            input
                .as_array()
                .into_iter()
                .flatten()
                .filter(|v| v.is_string())
                .cloned()
                .collect(),
        )
    }
    let s = &data["state"];
    if !s.is_object() {
        return Err(err);
    }
    let mut state=fields(s,concat!("time game menu mode ship key seated seat role movement turret turretNight pilot ",
        "approach sinkWarning landed gear speed heading altitude radar vertical density g hydrogen quantum boost ",
        "hull shield missile hit prox decoy noise preset phase spool calibration destination eta remaining ",
        "jurisdiction safe heart health oxygen food water temperature intoxication pressure gravity external ",
        "radiation breathable quantumActive down aid scene shieldPaused tracking"));
    state["power"]=fields(&s["power"],"powerplants engines weapons coolers life_support gravity_generators sensors shield_generators shield_emitters");
    state["indicators"] = fields(
        &s["indicators"],
        "pwr thr wpn cool radr qdrv shld misl hit prox",
    );
    state["switches"] = fields(
        &s["switches"],
        "gear doors lock lights cruise coupled night gsafe limit",
    );
    state["weapons"] = list(
        &s["weapons"],
        "name is_powered ready_to_fire contained_in_preset",
    );
    state["faces"] = list(&s["faces"], "name value low");
    state["path"] = strings(&s["path"]);
    if let Some(debug) = s.get("debug").filter(|v| v.is_object()) {
        state["debug"] = fields(
            debug,
            "fps frame_time_ms main_thread_ms render_thread_ms gpu_ms",
        );
        state["debug"]["vram"] = fields(&debug["vram"], "used_mb budget_mb");
        state["debug"]["server"] = fields(
            &debug["server"],
            "fps hitch_count min_frame_time_ms max_frame_time_ms",
        );
        state["debug"]["network"] = fields(
            &debug["network"],
            "ping_ms packet_loss_percent bits_per_second_in bits_per_second_out",
        );
    }
    if let Some(contract) = s.get("contract").filter(|v| v.is_object()) {
        state["contract"] = fields(
            contract,
            "title giver_name objectives_completed objectives_total ends_at_unix_ms",
        );
        state["contract"]["current_objective"] = fields(&contract["current_objective"], "text");
    }
    if let Some(feedback) = s.get("feedback").filter(|v| v.is_object()) {
        state["feedback"] = fields(feedback, "gunfire stick_shaker");
        for group in ["angular", "linear"] {
            for axis in ["x", "y", "z"] {
                state["feedback"][group][axis] =
                    fields(&feedback[group][axis], "resistance damping");
            }
        }
    }
    let mut result = fields(data, "view status");
    result["alarms"] = strings(&data["alarms"]);
    result["notices"] = list(&data["notices"], "time text alarm");
    result["state"] = state;
    // The old /live page has no V3 screen binding. These extra readings
    // belong only to the cockpit session confirmed on the desktop.
    let legacy = result.to_string();
    let state = &mut result["state"];
    for key in ["player", "crime", "uec"] {
        if let Some(v) = s.get(key).filter(|v| !v.is_object() && !v.is_array()) {
            state[key] = v.clone();
        }
    }
    for key in ["shard_name", "shard_id"] {
        if let Some(value) = s["debug"][key].as_str() {
            state["debug"][key] = json!(value);
        }
    }
    let cockpit = result.to_string();
    if cockpit.len() > 131072 {
        return Err("副屏快照过大");
    }
    Ok(DisplayFrames {
        cockpit: cockpit.into(),
        legacy: legacy.into(),
    })
}
impl Lan {
    pub fn summary(&self) -> Option<(usize, usize, usize)> {
        let h = self.0.lock().unwrap();
        let s = h.server.as_ref()?;
        let mut book = s.hub.book.lock().unwrap();
        book.prune(Instant::now());
        let approved = book.devices.iter().filter(|d| d.approved).count();
        let manual = book.devices.iter().filter(|d| d.manual).count();
        Some((approved, book.devices.len() - approved, manual))
    }
    pub fn publish(
        &self,
        snapshot: &crate::session::Snapshot,
        epoch: u64,
    ) -> Result<(), &'static str> {
        let mut h = self.0.lock().unwrap();
        h.status = Some(snapshot.status);
        let Some(s) = h.server.as_ref() else {
            return Ok(());
        };
        if s.task.is_finished() {
            return Err(NO_SERVER);
        }
        *s.hub.status.lock().unwrap() = Some(snapshot.status);
        let payload = public_frame(&snapshot.public_input())?;
        let _ = s.hub.frames.send((Instant::now(), epoch, payload));
        Ok(())
    }
}

fn header_value<'a>(headers: &'a HeaderMap, name: &str) -> &'a str {
    headers
        .get(name)
        .and_then(|v| v.to_str().ok())
        .unwrap_or("")
}
const COCKPIT: &str = "__Host-vega3=";
const TRUST: &str = "__Host-vega3trust=";
fn key<'a>(headers: &'a HeaderMap, cookie: &str) -> &'a str {
    header_value(headers, "cookie")
        .split(';')
        .find_map(|c| c.trim().strip_prefix(cookie))
        .unwrap_or("")
}
fn compatible(headers: &HeaderMap) -> bool {
    header_value(headers, "x-vega-version") == "3"
}
fn leave_v3(hub: &Hub, headers: &HeaderMap) -> Response {
    if !compatible(headers) {
        return StatusCode::UPGRADE_REQUIRED.into_response();
    }
    let mut book = hub.book.lock().unwrap();
    if let Some(device) = book.cockpit(key(headers, COCKPIT), Instant::now()) {
        if device.screen != header_value(headers, "x-vega-screen") {
            return StatusCode::FORBIDDEN.into_response();
        }
        if book
            .change(&device.id, "remove", "", Instant::now())
            .is_err()
        {
            return StatusCode::INTERNAL_SERVER_ERROR.into_response();
        }
    }
    let mut response = StatusCode::NO_CONTENT.into_response();
    for cookie in [COCKPIT, TRUST] {
        response.headers_mut().append(
            header::SET_COOKIE,
            format!("{cookie}; Max-Age=0; Path=/; HttpOnly; Secure; SameSite=Strict")
                .parse()
                .unwrap(),
        );
    }
    response
}

fn valid_screen(screen: &str) -> bool {
    screen.len() == 32
        && screen
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
}

// No display or action is authorized by the initial connect request. The
// desktop grants it once after comparing the proof. A remembered device can
// then exchange its separate HttpOnly token for a fresh tab-bound session.
fn connect_v3(hub: &Hub, headers: &HeaderMap, resume: bool) -> Response {
    let screen = header_value(headers, "x-vega-screen");
    if !compatible(headers) || !valid_screen(screen) {
        return StatusCode::BAD_REQUEST.into_response();
    }
    let mut book = hub.book.lock().unwrap();
    if !book.cockpit_ready() {
        return StatusCode::SERVICE_UNAVAILABLE.into_response();
    }
    let now = Instant::now();
    let (session, trust) = if resume {
        let Ok(session) = book.resume(key(headers, TRUST), screen, now) else {
            return StatusCode::FORBIDDEN.into_response();
        };
        (session, None)
    } else {
        let remember = header_value(headers, "x-vega-remember") == "1";
        let Ok(result) = book.request(
            header_value(headers, "x-vega-device"),
            screen,
            remember,
            now,
        ) else {
            return StatusCode::CONFLICT.into_response();
        };
        result
    };
    let mut response = StatusCode::NO_CONTENT.into_response();
    let cookies = response.headers_mut();
    cookies.append(
        header::SET_COOKIE,
        format!("{COCKPIT}{session}; Path=/; HttpOnly; Secure; SameSite=Strict")
            .parse()
            .unwrap(),
    );
    if let Some(token) = trust {
        cookies.append(
            header::SET_COOKIE,
            format!("{TRUST}{token}; Max-Age=31536000; Path=/; HttpOnly; Secure; SameSite=Strict")
                .parse()
                .unwrap(),
        );
    }
    response
}
fn pair_v3(hub: &Hub, headers: &HeaderMap) -> Response {
    if !compatible(headers) {
        return StatusCode::UPGRADE_REQUIRED.into_response();
    }
    claim(hub, headers, COCKPIT)
}
fn claim(hub: &Hub, headers: &HeaderMap, cookie: &str) -> Response {
    let token = header_value(headers, "x-vega-pair");
    let class = header_value(headers, "x-vega-device");
    if token.is_empty() {
        return StatusCode::BAD_REQUEST.into_response();
    }
    let mut book = hub.book.lock().unwrap();
    let result = if cookie == COCKPIT {
        let screen = header_value(headers, "x-vega-screen");
        if !screen.is_empty() && !valid_screen(screen) {
            return StatusCode::BAD_REQUEST.into_response();
        }
        book.claim_for(token, class, Instant::now(), Some(screen))
    } else {
        book.claim(token, class, Instant::now())
    };
    let Ok(key) = result else {
        return StatusCode::FORBIDDEN.into_response();
    };
    (
        StatusCode::NO_CONTENT,
        [(
            header::SET_COOKIE,
            format!("{cookie}{key}; Path=/; HttpOnly; Secure; SameSite=Strict"),
        )],
    )
        .into_response()
}
fn live(hub: Arc<Hub>, headers: HeaderMap, cookie: &'static str) -> Response {
    if cookie == COCKPIT && !compatible(&headers) {
        return StatusCode::UPGRADE_REQUIRED.into_response();
    }
    let key = key(&headers, cookie).to_owned();
    let lookup = if cookie == COCKPIT {
        Book::cockpit
    } else {
        Book::lookup
    };
    let mut frames = hub.frames.subscribe();
    let stream = async_stream::stream! {
        let mut version = None;
        let mut last: Option<Instant> = None;
        let mut deck: Option<Arc<Deck>> = None;
        loop {
            let slot = {
                let mut book = hub.book.lock().unwrap();
                let slot = lookup(&mut book, &key, Instant::now())
                    .filter(|d| d.screen == header_value(&headers, "x-vega-screen"))
                    .filter(|_| deck.as_ref().is_none_or(|d| d.active()));
                if let Some(d) = slot.as_ref().filter(|d| d.approved && d.manual && !d.screen.is_empty() && version != Some(d.revision)) {
                    // Reconnecting or assigning a new station clears the client roster.
                    // Send it again, and invalidate any gesture from the previous view.
                    d.revoke();
                    let owner = Deck::new(book.feed.clone(), Some(d.deadline));
                    let current = book.devices.iter_mut().find(|v| v.id == d.id).unwrap();
                    current.stream = Arc::downgrade(&owner);
                    deck = Some(owner);
                }
                slot
            };
            let Some(slot) = slot else {
                yield Ok::<Event, Infallible>(Event::default().event("denied").data("closed"));
                break;
            };
            if version != Some(slot.revision) {
                // Don't release a backlog collected before desktop approval.
                if slot.approved && last.is_none() { frames = hub.frames.subscribe(); }
                version = Some(slot.revision);
                yield Ok(Event::default().event("access").data(serde_json::to_string(&slot).unwrap()));
                if cookie == COCKPIT && slot.approved && last.is_none() {
                    let status = *hub.status.lock().unwrap();
                    if let Some(status) = status.filter(|s| *s != "connected") {
                        yield Ok(Event::default().event("status").data(status));
                    }
                    last = Some(Instant::now());
                }
                if cookie == COCKPIT && slot.approved && slot.manual {
                    let data = json!({"access":"manage","revision":slot.revision});
                    yield Ok(Event::default().event("history").data(data.to_string()));
                }
            }
            // A slow reader gets an explicit gap, not an unbounded replay or silent
            // loss of a short-lived alarm between two ordinary snapshots.
            match timeout(Duration::from_millis(600), frames.recv()).await {
                Ok(Ok((at, epoch, payload))) if slot.approved && at.elapsed() < Duration::from_secs(2) => {
                    if lookup(&mut hub.book.lock().unwrap(), &key, Instant::now()).is_none() { continue; }
                    if let Some(owner) = &deck {
                        if !owner.active() { continue; }
                        yield Ok(Event::default().event("deck").data(owner.view(epoch, at).to_string()));
                        if !owner.active() { continue; }
                    }
                    last = Some(at);
                    let frame = if cookie == COCKPIT && slot.manual { &payload.cockpit } else { &payload.legacy };
                    yield Ok(Event::default().event("frame").data(frame.as_ref()));
                }
                Ok(Ok(_)) if !slot.approved => continue,
                Err(_) if last.is_none_or(|at| at.elapsed() < Duration::from_secs(2)) => continue,
                Err(_) if cookie == COCKPIT && hub.status.lock().unwrap().is_some_and(|s| s != "connected") => continue,
                _ => {
                    yield Ok(Event::default().event("stale").data("stale"));
                    break;
                }
            }
        }
    };
    Sse::new(stream)
        .keep_alive(axum::response::sse::KeepAlive::new().interval(Duration::from_secs(1)))
        .into_response()
}

async fn action(hub: Arc<Hub>, headers: HeaderMap, command: Gesture) -> Response {
    let slot = hub
        .book
        .lock()
        .unwrap()
        .cockpit(key(&headers, COCKPIT), Instant::now());
    let Some(device) = slot.filter(|d| {
        compatible(&headers)
            && d.approved
            && d.manual
            && !d.screen.is_empty()
            && d.screen == header_value(&headers, "x-vega-screen")
    }) else {
        return StatusCode::FORBIDDEN.into_response();
    };
    axum::Json(Deck::submit(device.stream, command).await).into_response()
}

// No history on the broadcast bus. Only a versioned, same-origin POST
// bound to this specific screen and grant can fetch one bounded projection.
async fn archive(hub: Arc<Hub>, headers: HeaderMap, query: crate::archive::Query) -> Response {
    let deny = StatusCode::FORBIDDEN;
    let screen = header_value(&headers, "x-vega-screen");
    if !compatible(&headers) || screen.is_empty() {
        return deny.into_response();
    }
    let revision = header_value(&headers, "x-vega-history").parse::<u32>().ok();
    let (host, id, slot) = {
        let mut book = hub.book.lock().unwrap();
        let now = Instant::now();
        let Some(d) = book.cockpit(key(&headers, COCKPIT), now).filter(|d| {
            d.approved && d.screen == screen && Some(d.revision) == revision && d.manual
        }) else {
            return deny.into_response();
        };
        let Some(host) = book.host.upgrade() else {
            return deny.into_response();
        };
        let Ok(slot) = d.history_slots.try_acquire_owned() else {
            return StatusCode::TOO_MANY_REQUESTS.into_response();
        };
        (host, d.id, slot)
    };
    let result = tokio::task::spawn_blocking(move || {
        let _slot = slot;
        let allowed = || {
            let book = hub.book.lock().unwrap();
            book.devices
                .iter()
                .any(|d| {
                    d.id == id
                        && d.approved
                        && d.deadline > Instant::now()
                        && Some(d.revision) == revision
                        && d.manual
                })
                .then_some(book)
        };
        host.archive(query, allowed)
    })
    .await;
    match result {
        Ok(Ok(data)) => axum::Json(data).into_response(),
        Ok(Err(reason)) => axum::Json(json!({"error":reason})).into_response(),
        Err(_) => StatusCode::INTERNAL_SERVER_ERROR.into_response(),
    }
}

fn routes(origin: String, hub: Arc<Hub>) -> Router {
    let history = hub.clone();
    let control = hub.clone();
    let pair = hub.clone();
    let protocol = hub.clone();
    let connect = hub.clone();
    let resume = hub.clone();
    let cockpit_pair = hub.clone();
    let cockpit_leave = hub.clone();
    let cockpit_live = hub.clone();
    let host = origin.trim_start_matches("https://").to_owned();
    let mut app=crate::mirror::assets(true)
        .route("/api/v3/protocol",get(move || async move {
            let ready = protocol.book.lock().unwrap().cockpit_ready();
            axum::Json(json!({"version":3,"access":"display","deck":u8::from(ready),
                "history":u8::from(ready),"unified":ready,"quick":1}))
        }))
        .route("/api/v3/archive",post(move|headers:HeaderMap, axum::Json(query):axum::Json<crate::archive::Query>| archive(history,headers,query)).layer(axum::extract::DefaultBodyLimit::max(512)))
        .route("/api/v3/action",post(move|headers:HeaderMap, axum::Json(command):axum::Json<Gesture>| action(control,headers,command)).layer(axum::extract::DefaultBodyLimit::max(2048)))
        .route("/api/v3/connect",post(move|headers:HeaderMap|async move{connect_v3(&connect,&headers,false)}))
        .route("/api/v3/resume",post(move|headers:HeaderMap|async move{connect_v3(&resume,&headers,true)}))
        .route("/api/v3/pair",post(move|headers:HeaderMap|async move{pair_v3(&cockpit_pair,&headers)}))
        .route("/api/v3/leave",post(move|headers:HeaderMap|async move{leave_v3(&cockpit_leave,&headers)}))
        .route("/api/v3/live",get(move|headers:HeaderMap|async move{live(cockpit_live,headers,COCKPIT)}))
        .route("/pair",post(move|headers:HeaderMap|async move{claim(&pair,&headers,COOKIE)}))
        .route("/live",get(move|headers:HeaderMap|async move{live(hub,headers,COOKIE)}))
        .route("/manifest.webmanifest",get(||async{
            ([(header::CONTENT_TYPE,"application/manifest+json")],json!({
             "name":"VEGA · 只读副屏","short_name":"VEGA","start_url":"/","scope":"/","display":"standalone","lang":"zh-CN",
             "background_color":"#041017","theme_color":"#041017","icons":[
              {"src":"/icon-192.png","sizes":"192x192","type":"image/png"},
              {"src":"/icon-512.png","sizes":"512x512","type":"image/png"}
             ]}).to_string())
        }));
    for (url, bytes) in [
        (
            "/icon-192.png",
            include_bytes!("../../web/icon-192.png").as_slice(),
        ),
        (
            "/icon-512.png",
            include_bytes!("../../web/icon-512.png").as_slice(),
        ),
    ] {
        app = app.route(
            url,
            get(move || async move { ([(header::CONTENT_TYPE, "image/png")], bytes) }),
        );
    }
    // Only the packaged static Flutter bundle, never the working directory or app data.
    if let Ok(exe) = std::env::current_exe() {
        let web = exe.with_file_name("cockpit-web");
        if web.join("index.html").is_file() {
            app = app.nest_service("/v3", tower_http::services::ServeDir::new(web));
        }
    }
    app.layer(middleware::from_fn(move |req: Request, next: Next| {
        let request_origin = header_value(req.headers(), "origin");
        let valid = header_value(req.headers(), "host") == host
            && (request_origin == origin
                || (request_origin.is_empty() && req.method() != Method::POST));
        async move {
            if !valid {
                return StatusCode::FORBIDDEN.into_response();
            }
            let mut res = next.run(req).await;
            let headers = res.headers_mut();
            headers.insert(header::CACHE_CONTROL, "no-store".parse().unwrap());
            headers.insert(header::X_FRAME_OPTIONS, "DENY".parse().unwrap());
            headers.insert(
                header::CONTENT_SECURITY_POLICY,
                "frame-ancestors 'none'".parse().unwrap(),
            );
            headers.insert(header::X_CONTENT_TYPE_OPTIONS, "nosniff".parse().unwrap());
            headers.insert(
                "cross-origin-resource-policy",
                "same-origin".parse().unwrap(),
            );
            res
        }
    }))
}

async fn start(network: Network, creds: tls::Credentials) -> Result<Server, &'static str> {
    let socket = TcpListener::bind((network.ip, if network.ip.is_loopback() { 0 } else { PORT }))
        .await
        .map_err(|_| "无法监听选定地址，请检查网卡及 TCP 39421 是否被占用")?;
    let origin = format!("https://{}", socket.local_addr().map_err(|_| "地址不可用")?);
    let hub = Arc::new(Hub {
        book: Mutex::default(),
        status: Mutex::default(),
        frames: broadcast::channel(32).0,
    });
    hub.book.lock().unwrap().issue(Instant::now())?;
    let app = routes(origin.clone(), hub.clone());
    let acceptor = creds.acceptor;
    let task = tokio::spawn(async move {
        // Dropping this set on shutdown cancels accepted connections as well as the listener.
        let mut clients = JoinSet::new();
        loop {
            tokio::select! {
                _=clients.join_next(),if !clients.is_empty()=>(),
                incoming=socket.accept()=>{
                    let Ok((tcp,peer))=incoming else {break;};
                    let std::net::IpAddr::V4(ip)=peer.ip() else {continue;};
                    if clients.len()>=48 || !network.accepts(ip){continue;}
                    let accept=acceptor.clone();let service=TowerToHyperService::new(app.clone());
                    clients.spawn(async move{
                        let Ok(Ok(stream))=timeout(Duration::from_secs(5),accept.accept(tcp)).await else{return;};
                        let _=hyper::server::conn::http1::Builder::new().timer(TokioTimer::new()).header_read_timeout(Duration::from_secs(8)).max_buf_size(16384).serve_connection(TokioIo::new(stream),service).await;
                    });
                }
            }
        }
    });
    Ok(Server {
        id: Uuid::new_v4().simple().to_string(),
        origin,
        hub,
        task,
        root: creds.public_root,
        fingerprint: creds.fingerprint,
    })
}

#[cfg(test)]
mod background;

#[cfg(test)]
mod tests {
    use super::*;
    #[tokio::test]
    async fn trusted_issuer_matches_the_selected_ip_only() {
        use tokio::io::{AsyncReadExt, AsyncWriteExt};
        use tokio_rustls::{
            rustls::{
                self,
                pki_types::{CertificateDer, ServerName},
                ClientConfig, RootCertStore,
            },
            TlsConnector,
        };
        let credentials = tls::prepare(Ipv4Addr::LOCALHOST, std::path::Path::new(".")).unwrap();
        let mut trust = RootCertStore::empty();
        trust
            .add(CertificateDer::from(credentials.public_root.clone()))
            .unwrap();
        let client = ClientConfig::builder_with_provider(Arc::new(
            rustls::crypto::aws_lc_rs::default_provider(),
        ))
        .with_safe_default_protocol_versions()
        .unwrap()
        .with_root_certificates(trust)
        .with_no_client_auth();
        let connector = TlsConnector::from(Arc::new(client));
        let running = start(Network::local(), credentials).await.unwrap();
        let host = running.origin.strip_prefix("https://").unwrap();
        for (ip, authority, expected) in [
            ("127.0.0.1", host, "200 OK"),
            ("127.0.0.1", "wrong.invalid", "403 Forbidden"),
            ("127.0.0.2", host, ""),
        ] {
            let tcp = tokio::net::TcpStream::connect(host).await.unwrap();
            let conn = connector
                .connect(ServerName::try_from(ip).unwrap(), tcp)
                .await;
            if expected.is_empty() {
                assert!(conn.is_err());
                continue;
            }
            let mut stream = conn.unwrap();
            stream
                .write_all(
                    format!("GET / HTTP/1.1\r\nHost: {authority}\r\nConnection: close\r\n\r\n")
                        .as_bytes(),
                )
                .await
                .unwrap();
            let mut response = String::new();
            stream.read_to_string(&mut response).await.unwrap();
            assert!(response.contains(expected));
            if expected == "200 OK" {
                assert!(response.contains("data-lan"));
                assert!(!response.contains("id=\"secret\""));
            }
        }
    }
    #[tokio::test]
    async fn browser_gesture_requires_exact_origin_version_and_screen() {
        use tokio::io::{AsyncReadExt, AsyncWriteExt};
        use tokio_rustls::{
            rustls::{self, pki_types::ServerName, ClientConfig, RootCertStore},
            TlsConnector,
        };
        let tls = tls::prepare(Ipv4Addr::LOCALHOST, std::path::Path::new(".")).unwrap();
        let mut trust = RootCertStore::empty();
        trust.add(tls.public_root.clone().into()).unwrap();
        let client = ClientConfig::builder_with_provider(Arc::new(
            rustls::crypto::aws_lc_rs::default_provider(),
        ))
        .with_safe_default_protocol_versions()
        .unwrap()
        .with_root_certificates(trust)
        .with_no_client_auth();
        let connector = TlsConnector::from(Arc::new(client));
        let server = start(Network::local(), tls).await.unwrap();
        let authority = server.origin.strip_prefix("https://").unwrap();
        let screen = Uuid::new_v4().simple().to_string();
        let host = crate::host::Host::new(
            None,
            Some(std::env::temp_dir().join(Uuid::new_v4().to_string())),
        );
        let key = {
            let mut book = server.hub.book.lock().unwrap();
            book.host = Arc::downgrade(&host);
            let now = Instant::now();
            let code = book.ticket.as_ref().unwrap().code.clone();
            let key = book
                .claim_for(&code, "browser", now, Some(&screen))
                .unwrap();
            // Simulate a granted ticket with no live stream. Even a valid request
            // can only receive a refusal, never invoke the game.
            let d = &mut book.devices[0];
            d.approved = true;
            d.manual = true;
            key
        };
        for (origin, version, tab, cookie, expected) in [
            ("https://other.invalid", "3", screen.as_str(), COCKPIT, 403),
            ("", "3", screen.as_str(), COCKPIT, 403),
            (&server.origin, "2", screen.as_str(), COCKPIT, 403),
            (&server.origin, "3", "", COCKPIT, 403),
            (&server.origin, "3", "different", COCKPIT, 403),
            (&server.origin, "3", screen.as_str(), COOKIE, 403),
            (&server.origin, "3", screen.as_str(), COCKPIT, 200),
        ] {
            for (route, body) in [
                (
                    "action",
                    r#"{"ticket":"expired","name":"v_lights","hold":0}"#,
                ),
                ("archive", r#"{"mode":"current"}"#),
            ] {
                let tcp = tokio::net::TcpStream::connect(authority).await.unwrap();
                let mut conn = connector
                    .connect(ServerName::try_from("127.0.0.1").unwrap(), tcp)
                    .await
                    .unwrap();
                let request=format!("POST /api/v3/{route} HTTP/1.1\r\nHost: {authority}\r\nOrigin: {origin}\r\nCookie: {cookie}{key}\r\nX-Vega-Version: {version}\r\nX-Vega-Screen: {tab}\r\nX-Vega-History: 0\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",body.len());
                conn.write_all(request.as_bytes()).await.unwrap();
                let mut response = String::new();
                conn.read_to_string(&mut response).await.unwrap();
                assert!(response.starts_with(&format!("HTTP/1.1 {expected} ")));
                if expected == 200 {
                    assert!(response.contains(if route == "action" {
                        "过期"
                    } else {
                        "recording"
                    }));
                    assert!(response.contains("no-store"));
                    assert!(!response.contains(&screen) && !response.contains(&key));
                }
            }
        }
    }
    #[tokio::test]
    async fn confirmed_pair_includes_archive_but_wrong_screen_stale_revision_and_old_cookies_fail()
    {
        use crate::archive::Query;
        let host = crate::host::Host::new(
            None,
            Some(std::env::temp_dir().join(Uuid::new_v4().to_string())),
        );
        let now = Instant::now();
        let mut book = Book {
            host: Arc::downgrade(&host),
            ..Default::default()
        };
        let code = book.issue(now).unwrap().code.clone();
        let old = book.claim(&code, "browser", now).unwrap();
        let old_id = book.lookup(&old, now).unwrap().id;
        book.change(&old_id, "approve", "resume", now).unwrap();
        assert!(book.change(&old_id, "history_manage", "", now).is_err());
        let code = book.issue(now).unwrap().code.clone();
        let key = book
            .claim_for(&code, "tablet", now, Some("screen"))
            .unwrap();
        let id = book.cockpit(&key, now).unwrap().id;
        assert!(book.change(&id, "history_view", "", now).is_err());
        // Model a V3-capable screen, without a live game or action channel.
        book.devices.last_mut().unwrap().capable = true;
        assert!(book.change(&id, "approve", "archive", now).is_err());
        book.change(&id, "grant", "archive", now).unwrap();
        let hub = Arc::new(Hub {
            book: Mutex::new(book),
            status: Mutex::default(),
            frames: broadcast::channel(2).0,
        });
        let mut h = HeaderMap::new();
        h.insert("cookie", format!("{COCKPIT}{key}").parse().unwrap());
        h.insert("x-vega-screen", "screen".parse().unwrap());
        h.insert("x-vega-version", "3".parse().unwrap());
        h.insert("x-vega-history", "0".parse().unwrap());
        let read = |headers: HeaderMap| archive(hub.clone(), headers, Query::Current);
        assert_eq!(read(h.clone()).await.status(), 403);
        h.insert("x-vega-history", "1".parse().unwrap());
        assert_eq!(read(h.clone()).await.status(), 200);
        assert_eq!(
            archive(hub.clone(), h.clone(), Query::Stop).await.status(),
            200
        );
        for (name, wrong) in [
            ("cookie", format!("{COOKIE}{old}")),
            ("x-vega-screen", "other".into()),
            ("x-vega-version", "2".into()),
        ] {
            let mut other = h.clone();
            other.insert(name, wrong.parse().unwrap());
            assert_eq!(read(other).await.status(), 403);
        }
        hub.book
            .lock()
            .unwrap()
            .prune(now + Duration::from_secs(8 * 3600 + 1));
        assert_eq!(read(h).await.status(), 403);
    }
    #[test]
    fn cockpit_requires_version_and_separates_legacy_pairing() {
        let hub = Hub {
            book: Mutex::default(),
            status: Mutex::default(),
            frames: broadcast::channel(2).0,
        };
        let code = hub
            .book
            .lock()
            .unwrap()
            .issue(Instant::now())
            .unwrap()
            .code
            .clone();
        let mut headers = HeaderMap::new();
        headers.insert("x-vega-pair", code.parse().unwrap());
        headers.insert("x-vega-version", "4".parse().unwrap());
        assert_eq!(
            pair_v3(&hub, &headers).status(),
            StatusCode::UPGRADE_REQUIRED
        );
        headers.insert("x-vega-version", "3".parse().unwrap());
        let paired = pair_v3(&hub, &headers);
        assert_eq!(paired.status(), StatusCode::NO_CONTENT);
        let cookie = header_value(paired.headers(), "set-cookie");
        assert!(cookie.starts_with("__Host-vega3="));
        assert!(cookie.contains("HttpOnly; Secure; SameSite=Strict"));
        assert_eq!(pair_v3(&hub, &headers).status(), StatusCode::FORBIDDEN);
        let key = cookie.split(';').next().unwrap().split_once('=').unwrap().1;
        let mut book = hub.book.lock().unwrap();
        assert!(book.lookup(key, Instant::now()).is_none());
        assert!(!book.cockpit(key, Instant::now()).unwrap().approved);
        let code = book.issue(Instant::now()).unwrap().code.clone();
        let old = book.claim(&code, "phone", Instant::now()).unwrap();
        assert!(book.cockpit(&old, Instant::now()).is_none());
        drop(book);
        headers.insert("cookie", cookie.parse().unwrap());
        assert_eq!(leave_v3(&hub, &headers).status(), StatusCode::NO_CONTENT);
        let mut book = hub.book.lock().unwrap();
        assert!(book.cockpit(key, Instant::now()).is_none());
        assert!(book.lookup(&old, Instant::now()).is_some());
    }
    #[test]
    fn displays_receive_confirmed_shield_flags_not_private_fields() {
        let packet = public_frame(&json!({"state":{"faces":[{"name":"front","value":0,"low":false,"private":42},{"name":"back","value":21,"low":true}]}})).unwrap();
        let frame: serde_json::Value = serde_json::from_str(&packet.legacy).unwrap();
        assert_eq!(
            frame["state"]["faces"],
            serde_json::json!([
                {"name":"front","value":0,"low":false}, {"name":"back","value":21,"low":true}
            ])
        );
    }
    #[test]
    fn cockpit_receives_live_readings_but_not_unlisted_fields() {
        let payload = public_frame(&json!({
            "state":{"player":"mock","uec":"9007199254740993","crime":0,"quantumActive":true,
                "debug":{"shard_name":"sample","shard_id":"sample-id","extra":"hidden"},
                "recovery":2,"secret":"hidden"},
            "history":["hidden"],"log":["hidden"],"trip":42
        }))
        .unwrap();
        let payload = payload.cockpit;
        assert!(!payload.contains("hidden"));
        let frame: Value = serde_json::from_str(&payload).unwrap();
        let s = &frame["state"];
        assert_eq!(s["player"], "mock");
        assert_eq!(s["uec"], "9007199254740993");
        assert_eq!(s["crime"], 0);
        assert_eq!(s["debug"]["shard_name"], "sample");
        assert_eq!(s["debug"]["shard_id"], "sample-id");
        assert_eq!(s["quantumActive"], true);
        assert!(s.get("recovery").is_none() && frame.get("trip").is_none());
    }

    #[test]
    fn live_station_projection_excludes_private_context() {
        let payload = public_frame(&json!({
            "state":{"shieldPaused":true,"tracking":true,"aid":"recovered","crime":"hidden",
                "debug":{"shard_name":"hidden","server":{"min_frame_time_ms":0,"max_frame_time_ms":40}}},
            "notices":[{"time":42,"alarm":false,"text":"舰体下降","extra":"hidden"}],
            "log":["hidden"],"history":["hidden"]
        })).unwrap();
        let payload = payload.legacy;
        assert!(!payload.contains("hidden"));
        let frame: Value = serde_json::from_str(&payload).unwrap();
        assert_eq!(frame["state"]["shieldPaused"], true);
        assert_eq!(frame["state"]["tracking"], true);
        assert_eq!(frame["state"]["aid"], "recovered");
        assert_eq!(frame["state"]["debug"]["server"]["min_frame_time_ms"], 0);
        assert_eq!(
            frame["notices"],
            json!([{"time":42,"alarm":false,"text":"舰体下降"}])
        );
    }

    #[test]
    fn subnet_and_privacy_boundaries() {
        let net = Network {
            ip: Ipv4Addr::new(192, 168, 7, 8),
            mask: Ipv4Addr::new(255, 255, 255, 0),
        };
        assert!(net.accepts(Ipv4Addr::new(192, 168, 7, 11)));
        for addr in [
            Ipv4Addr::UNSPECIFIED,
            Ipv4Addr::LOCALHOST,
            Ipv4Addr::new(203, 0, 113, 7),
            Ipv4Addr::new(192, 168, 8, 1),
        ] {
            assert!(!net.accepts(addr));
        }
        assert!(!Network::local().accepts(net.ip));
        let projected=public_frame(&json!({"state":{"speed":0,"player":"hidden","uec":"hidden","debug":{"shard_id":"hidden","network":{"token":"hidden"}},"weapons":[{"name":"synthetic","key":"hidden"}],"contract":{"current_objective":{"text":"text","id":"hidden"}},"secret":"hidden"},"history":["hidden"],"log":["hidden"],"status":{"secret":"hidden"},"alarms":[{"key":"hidden"}]})).unwrap();
        let projected = projected.legacy;
        assert!(projected.contains("synthetic"));
        assert!(!projected.contains("hidden"));
        assert!(projected.contains("\"speed\":0"));
    }
}
