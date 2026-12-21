mod archive;
mod lan;
mod mirror;
pub mod telemetry;

use std::sync::{Arc, Mutex};
use telemetry::{Batch, Feed};
#[derive(Default)]
struct Link(Mutex<Option<Arc<Feed>>>);

#[tauri::command]
async fn source(
    link: tauri::State<'_, Link>,
    display: tauri::State<'_, mirror::Display>,
    lan: tauri::State<'_, lan::Lan>,
    secret: Option<String>,
    port: Option<u16>,
    armed: bool,
) -> Result<(), &'static str> {
    // Validate before changing a running session. The caller cannot supply a host or URL.
    let config = secret
        .as_deref()
        .map(|pass| local_config(pass, port))
        .transpose()?;
    display.stop();
    lan.stop();
    let mut guard = link.0.lock().unwrap();
    guard.take();
    if let Some((addr, pass)) = config {
        *guard = Some(Arc::new(Feed::start(addr, pass, armed)));
    }
    Ok(())
}
fn local_config(
    secret: &str,
    port: Option<u16>,
) -> Result<(std::net::SocketAddr, String), &'static str> {
    let port = port.unwrap_or(2942);
    if port < 1024 {
        return Err("端口须在 1024–65535 之间");
    }
    let pass = secret.trim();
    if pass.is_empty() || pass.len() > 128 || !pass.bytes().all(|c| (32..=126).contains(&c)) {
        return Err("请从游戏重新复制遥测口令（1–128 个可打印 ASCII 字符）");
    }
    Ok((([127, 0, 0, 1], port).into(), pass.to_owned()))
}
#[tauri::command]
async fn frames(link: tauri::State<'_, Link>) -> Result<Batch, &'static str> {
    let feed = link
        .0
        .lock()
        .unwrap()
        .as_ref()
        .map(Arc::downgrade)
        .ok_or("连接已关闭")?;
    Feed::next_batch(feed).await.ok_or("连接已关闭")
}
#[tauri::command]
async fn trigger(
    link: tauri::State<'_, Link>,
    name: String,
    hold: u32,
    epoch: u64,
) -> Result<i32, &'static str> {
    let feed = link.0.lock().unwrap().clone().ok_or("未连接")?;
    feed.tap(&name, hold, epoch).await
}
#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .manage(Link::default())
        .manage(mirror::Display::default())
        .manage(lan::Lan::default())
        .on_page_load(|webview, payload| {
            use tauri::Manager;
            // A reload creates a fresh UI. Never leave a hidden armed link or old share behind.
            if payload.event() == tauri::webview::PageLoadEvent::Started {
                webview.state::<Link>().0.lock().unwrap().take();
                webview.state::<mirror::Display>().stop();
                webview.state::<lan::Lan>().stop();
            }
        })
        .invoke_handler(tauri::generate_handler![
            source,
            frames,
            trigger,
            mirror::share,
            mirror::publish,
            lan::lan_addresses,
            lan::lan_start,
            lan::lan_manage,
            lan::lan_export,
            lan::lan_publish,
            archive::archive
        ])
        .run(tauri::generate_context!())
        .expect("VEGA could not start the local webview");
}

#[cfg(test)]
mod tests {
    use super::local_config;
    #[test]
    fn endpoint_is_always_loopback_with_a_valid_local_passphrase() {
        let (addr, _) = local_config("test-only", None).unwrap();
        assert!(addr.ip().is_loopback());
        assert_eq!(addr.port(), 2942);
        for port in [1024, 65535] {
            assert_eq!(
                local_config("test-only", Some(port)).unwrap().0.port(),
                port
            );
        }
        for port in [0, 80, 1023] {
            assert!(local_config("test-only", Some(port)).is_err());
        }
        for pass in ["", "   ", "a\nb", "\u{7f}", "非 ASCII", &"a".repeat(129)] {
            assert!(local_config(pass, None).is_err());
        }
        assert!(local_config(&"a".repeat(128), None).is_ok());
    }
}
