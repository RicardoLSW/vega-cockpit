//! One private request/reply pipe inherited from Flutter. No admin HTTP port.
use crate::{credentials, host::Host, lan, Selection};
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
    },
    Connect {
        port: u16,
        secret: String,
        remember: bool,
    },
    Saved,
    Forget,
    Disconnect,
    Read,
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
}
type Result<T> = std::result::Result<T, &'static str>;
impl Bridge {
    async fn handle(&mut self, request: Request) -> Result<Value> {
        let host = &self.host;
        if !self.ready {
            if !matches!(request, Request::Hello { version: 3 }) {
                return Err("本机核心版本不兼容");
            }
            self.ready = true;
            let startup = host.switch(Selection::Startup);
            return Ok(
                json!({"version":3,"vault":host.link.vault.is_some(),"port":startup.as_ref().ok().and_then(|v|v.port),"warning":startup.err()}),
            );
        }
        match request {
            Request::Hello { .. } => return Err("已启动"),
            Request::Connect {
                port,
                secret,
                remember,
            } => {
                host.switch(Selection::Manual {
                    port,
                    secret,
                    remember,
                    armed: false,
                })?;
            }
            Request::Saved => {
                host.switch(Selection::Saved { armed: false })?;
            }
            Request::Forget => host.link.forget()?,
            Request::Disconnect => {
                host.switch(Selection::Disconnect)?;
            }
            Request::Read => return host.cockpit().await,
            Request::Summary => return Ok(json!(host.summary())),
            Request::Addresses => return Ok(json!(lan::lan_addresses()?)),
            Request::Share { address, confirmed } => {
                return Ok(json!(
                    lan::open(&host.lan, address, confirmed, self.dir.join("display-tls")).await?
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
