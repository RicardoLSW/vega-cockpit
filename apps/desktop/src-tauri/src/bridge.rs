//! One private request/reply pipe inherited from Flutter. No admin HTTP port.
use crate::{
    credentials,
    host::Host,
    lan,
    telemetry::{Deck, Gesture},
    Selection,
};
use serde::Deserialize;
use serde_json::{json, Value};
use std::{
    io::{self, BufRead, Read, Write},
    net::Ipv4Addr,
    path::PathBuf,
    sync::Arc,
};
use zeroize::Zeroizing;

#[derive(Deserialize)]
#[serde(tag = "op", rename_all = "snake_case", deny_unknown_fields)]
enum Request {
    Hello {
        version: u32,
        #[serde(default)]
        after_update: bool,
    },
    UpdateTicket,
    CancelUpdate {
        ticket: String,
    },
    CommitUpdate {
        ticket: String,
    },
    Connect {
        port: u16,
        secret: String,
        remember: bool,
        #[serde(default)]
        manual: bool,
    },
    Saved {
        #[serde(default)]
        manual: bool,
    },
    Action {
        command: Gesture,
    },
    Archive {
        query: crate::archive::Query,
    },
    Forget,
    Disconnect,
    Read {
        #[serde(default)]
        refresh: bool,
    },
    Summary,
    Addresses,
    Share {
        address: Ipv4Addr,
        confirmed: bool,
    },
    Devices {
        id: String,
        action: String,
        device: Option<String>,
        panel: Option<String>,
    },
    Certificate {
        id: String,
    },
    Stop,
    Quit,
}
struct Bridge {
    host: Arc<Host>,
    dir: PathBuf,
    ready: bool,
    deck: Option<Arc<Deck>>,
}
type Result<T> = std::result::Result<T, &'static str>;
impl Bridge {
    async fn handle(&mut self, request: Request) -> Result<Value> {
        let host = &self.host;
        if !self.ready {
            let Request::Hello {
                version: 3,
                after_update,
            } = request
            else {
                return Err("本机核心版本不兼容");
            };
            self.ready = true;
            let startup = host.switch(if after_update {
                Selection::Disconnect
            } else {
                Selection::Startup
            });
            let saved = after_update
                && host
                    .link
                    .vault
                    .as_ref()
                    .is_some_and(|v| matches!(v.read(), Ok(Some(_))));
            return Ok(
                json!({"version":3,"build":env!("CARGO_PKG_VERSION"),"saved":saved,
                "vault":host.link.vault.is_some(),"port":startup.as_ref().ok().and_then(|v|v.port),"warning":startup.err()}),
            );
        }
        match request {
            Request::Hello { .. } => return Err("已启动"),
            Request::Connect {
                port,
                secret,
                remember,
                manual,
            } => {
                host.switch(Selection::Manual {
                    port,
                    secret,
                    remember,
                    armed: manual,
                })?;
                self.deck = host.local_deck(manual);
            }
            Request::Saved { manual } => {
                host.switch(Selection::Saved { armed: manual })?;
                self.deck = host.local_deck(manual);
            }
            Request::Action { command } => {
                let owner = self.deck.as_ref().ok_or("请在电脑主动连接游戏")?;
                return Ok(Deck::submit(Arc::downgrade(owner), command).await);
            }
            Request::Archive { query } => return host.archive(query, || Some(())),
            Request::Forget => host.link.forget()?,
            Request::Disconnect => {
                host.switch(Selection::Disconnect)?;
                self.deck = None;
            }
            Request::Read { refresh } => {
                if refresh && self.deck.is_some() {
                    self.deck = host.local_deck(true);
                }
                return host.cockpit(self.deck.as_deref(), refresh).await;
            }
            Request::UpdateTicket => return Ok(json!(host.update_ticket()?)),
            Request::CancelUpdate { ticket } => host.cancel_update(&ticket),
            Request::CommitUpdate { ticket } => host.commit_update(&ticket)?,
            Request::Summary => return Ok(json!(host.summary())),
            Request::Addresses => return Ok(json!(lan::lan_addresses()?)),
            Request::Share { address, confirmed } => {
                return Ok(json!(
                    lan::open(
                        &host.lan,
                        address,
                        confirmed,
                        self.dir.join("display-tls"),
                        self.deck.as_deref(),
                        Arc::downgrade(host)
                    )
                    .await?
                ))
            }
            Request::Devices {
                id,
                action,
                device,
                panel,
            } => return Ok(json!(lan::manage(&host.lan, id, action, device, panel)?)),
            Request::Certificate { id } => {
                return Ok(json!(lan::export(
                    &host.lan,
                    id,
                    dirs::download_dir().ok_or("下载目录不可用")?
                )?))
            }
            Request::Stop => host.stop_sharing(),
            Request::Quit => host.shutdown()?,
        }
        Ok(Value::Null)
    }
}

/// EOF (including parent crash) owns teardown just like explicit quit. No debug
/// serialization of input or parser errors, which may contain a passphrase.
pub fn run() -> io::Result<()> {
    let dir = dirs::data_local_dir()
        .ok_or_else(|| io::Error::other("本机目录不可用"))?
        .join("local.vega.flightdeck");
    let rt = tokio::runtime::Runtime::new()?;
    let host = Host::new(credentials::for_dir(&dir), Some(dir.clone()));
    let mut bridge = Bridge {
        host: host.clone(),
        dir,
        ready: false,
        deck: None,
    };
    let result = serve(&mut bridge, &rt);
    host.shutdown().map_err(io::Error::other)?;
    result
}
fn serve(bridge: &mut Bridge, rt: &tokio::runtime::Runtime) -> io::Result<()> {
    let mut input = io::stdin().lock();
    let mut output = io::stdout().lock();
    loop {
        let mut buf = Zeroizing::new(Vec::new());
        if input.by_ref().take(8192).read_until(b'\n', &mut buf)? == 0 {
            return Ok(());
        }
        if buf.last() != Some(&b'\n') {
            input.skip_until(b'\n')?;
            writeln!(output, "{}", json!({"error":"本机请求过长或不完整"}))?;
            output.flush()?;
            continue;
        }
        let request = serde_json::from_slice::<Request>(&buf);
        let quit = matches!(request, Ok(Request::Quit));
        let result = match request {
            Ok(r) => rt.block_on(bridge.handle(r)),
            Err(_) => Err("不支持的本机请求"),
        };
        let response = match result {
            Ok(data) => json!({"ok":data}),
            Err(e) => json!({"error":e}),
        };
        writeln!(output, "{response}")?;
        output.flush()?;
        if quit {
            return Ok(());
        }
    }
}
