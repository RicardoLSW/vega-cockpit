//! In-process Android/iOS client. No web server, shared session or local ports.
#[path = "../../desktop/src-tauri/src/session.rs"]
pub mod session;
#[path = "../../desktop/src-tauri/src/telemetry.rs"]
pub mod telemetry;

use serde::Deserialize;
use serde_json::{json, Value};
use std::{
    ffi::{c_char, CStr, CString},
    net::Ipv4Addr,
    sync::{Arc, Mutex},
    time::Instant,
};
use telemetry::{Deck, Feed, Gesture};
use tokio::runtime::Runtime;

type Result<T> = std::result::Result<T, &'static str>;

#[derive(Deserialize)]
#[serde(tag = "op", rename_all = "snake_case", deny_unknown_fields)]
enum Request {
    Connect {
        address: Ipv4Addr,
        port: u16,
        secret: String,
    },
    Read {
        #[serde(default)]
        refresh: bool,
    },
    Action {
        command: Gesture,
    },
    Disconnect,
}

struct Client {
    feed: Arc<Feed>,
    deck: Arc<Deck>,
    session: session::Session,
    generation: Option<u64>,
    runtime: Runtime,
}

impl Client {
    fn connect(address: Ipv4Addr, port: u16, secret: String) -> Result<Self> {
        if !(address.is_private() || address == Ipv4Addr::LOCALHOST) || port < 1024 {
            return Err("请核对游戏电脑的私网 IPv4 和端口");
        }
        if secret.is_empty()
            || secret.len() > 128
            || secret.trim() != secret
            || !secret.bytes().all(|b| (32..=126).contains(&b))
        {
            return Err("请从游戏重新复制遥测口令");
        }
        let runtime = tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .enable_all()
            .build()
            .map_err(|_| "无法启动遥测核心")?;
        let feed = {
            let _guard = runtime.enter();
            Arc::new(Feed::open((address, port).into(), secret, true))
        };
        Ok(Self {
            deck: Deck::new(Arc::downgrade(&feed), None),
            feed,
            session: session::Session::default(),
            generation: None,
            runtime,
        })
    }

    fn read(&mut self, refresh: bool) -> Result<Value> {
        let batch = self
            .runtime
            .block_on(Feed::next_batch(Arc::downgrade(&self.feed)))
            .ok_or("连接已关闭")?;
        if self.generation != Some(batch.generation)
            || (self.session.snapshot.status != batch.status && batch.status != "connected")
        {
            self.session.disconnect();
            self.generation = Some(batch.generation);
        }
        if refresh {
            self.deck = Deck::new(Arc::downgrade(&self.feed), None);
        }
        self.session.snapshot.status = batch.status;
        let mut notices = Vec::new();
        let mut gap = batch.dropped > 0;
        for raw in batch.frames {
            let before = self.session.snapshot.transitions().scene;
            self.session.accept(&raw);
            let snapshot = &self.session.snapshot;
            if before != snapshot.transitions().scene {
                gap |= !notices.is_empty();
                notices.clear();
            }
            notices.extend_from_slice(&snapshot.notices);
        }
        let mut frame = self.session.snapshot.public_input();
        if let Some(detail) = batch.link_detail {
            frame["linkDetail"] = json!(detail);
        }
        frame["notices"] = json!(notices);
        frame["noticeGap"] = json!(gap);
        frame["deck"] = self.deck.view(batch.epoch, Instant::now());
        Ok(json!({"frame":frame}))
    }
}

impl Drop for Client {
    fn drop(&mut self) {
        self.feed.cancel();
    }
}

// One UI isolate pair per app. Calls are serialized on the Dart worker, never
// on the render thread. Dropping the client also stops any outstanding retry.
fn dispatch(bytes: &[u8]) -> Result<Value> {
    static CLIENT: Mutex<Option<Client>> = Mutex::new(None);
    let request = serde_json::from_slice(bytes).map_err(|_| "无效的直连请求")?;
    let mut current = CLIENT.lock().map_err(|_| "请重启 VEGA")?;
    match request {
        Request::Connect {
            address,
            port,
            secret,
        } => *current = Some(Client::connect(address, port, secret)?),
        Request::Disconnect => *current = None,
        Request::Read { refresh } => return current.as_mut().ok_or("尚未连接")?.read(refresh),
        Request::Action { command } => {
            let client = current.as_ref().ok_or("尚未连接")?;
            return Ok(client
                .runtime
                .block_on(Deck::submit(Arc::downgrade(&client.deck), command)));
        }
    }
    Ok(Value::Null)
}

/// # Safety
/// `input` must be a valid NUL-terminated UTF-8 request until return. Free the
/// returned string exactly once with `vega_free`; never echo request contents.
#[no_mangle]
pub unsafe extern "C" fn vega_request(input: *const c_char) -> *mut c_char {
    let result = std::panic::catch_unwind(|| {
        if input.is_null() {
            return Err("请求为空");
        }
        dispatch(unsafe { CStr::from_ptr(input) }.to_bytes())
    })
    .unwrap_or(Err("遥测核心不可用"));
    let response = match result {
        Ok(data) => json!({"ok":data}),
        Err(error) => json!({"error":error}),
    };
    CString::new(response.to_string())
        .expect("JSON contains no NUL")
        .into_raw()
}

/// # Safety
/// Pass only a live, unmodified result of `vega_request`, once.
#[no_mangle]
pub unsafe extern "C" fn vega_free(reply: *mut c_char) {
    if !reply.is_null() {
        drop(unsafe { CString::from_raw(reply) });
    }
}
