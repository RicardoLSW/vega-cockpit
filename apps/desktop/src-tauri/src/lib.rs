mod archive;
mod credentials;
mod lan;
mod mirror;
pub mod telemetry;

use credentials::{Profile, Vault};
use std::sync::{Arc, Mutex};
use tauri::Manager;
use telemetry::{Batch, Feed};

#[derive(serde::Deserialize)]
#[serde(tag = "mode", rename_all = "snake_case", deny_unknown_fields)]
enum Selection {
    Startup,
    Manual {
        secret: String,
        port: u16,
        armed: bool,
        remember: bool,
    },
    Saved {
        armed: bool,
    },
    Disconnect,
}
#[derive(serde::Serialize)]
struct LinkInfo {
    available: bool,
    port: Option<u16>,
}
#[derive(serde::Serialize)]
struct Update {
    #[serde(flatten)]
    batch: Batch,
    credential: Option<&'static str>,
}

enum Remember {
    Off,
    Pending(Profile),
    Saved,
}
struct Active {
    feed: Arc<Feed>,
    remember: Remember,
}
struct Link {
    active: Mutex<Option<Active>>,
    vault: Option<Box<dyn Vault>>,
}
impl Link {
    fn new(vault: Option<Box<dyn Vault>>) -> Self {
        Self {
            active: Mutex::new(None),
            vault,
        }
    }

    fn switch(&self, request: Selection) -> Result<LinkInfo, &'static str> {
        let mut active = self.active.lock().unwrap();
        let mut info = LinkInfo {
            available: self.vault.is_some(),
            port: None,
        };
        let reuse = matches!(request, Selection::Startup | Selection::Saved { .. });
        let (profile, armed, remember) = match request {
            Selection::Disconnect => {
                active.take();
                return Ok(info);
            }
            Selection::Manual {
                secret,
                port,
                armed,
                remember,
            } => {
                if remember && !info.available {
                    return Err("无法安全保存口令");
                }
                (Profile { port, secret }, armed, remember)
            }
            Selection::Startup | Selection::Saved { .. } => {
                // Reuse only the protected port. Only an explicit manual reconnect may opt into actions.
                let startup = matches!(request, Selection::Startup);
                if startup && active.is_some() {
                    return Err("连接已启动");
                }
                let Some(profile) = self.vault.as_ref().map(|v| v.read()).transpose()?.flatten()
                else {
                    return if startup {
                        Ok(info)
                    } else {
                        Err("没有已保存的口令")
                    };
                };
                let armed = matches!(request, Selection::Saved { armed: true });
                (profile, armed, true)
            }
        };
        // Validate both manual and protected inputs before replacing a running session.
        let (addr, pass) = local_config(&profile.secret, Some(profile.port))?;
        let remember = if reuse {
            Remember::Saved
        } else if remember {
            Remember::Pending(profile)
        } else {
            Remember::Off
        };
        info.port = Some(addr.port());
        active.take();
        *active = Some(Active {
            feed: Arc::new(Feed::start(addr, pass, armed)),
            remember,
        });
        Ok(info)
    }

    fn forget(&self) -> Result<(), &'static str> {
        let mut active = self.active.lock().unwrap();
        self.vault.as_ref().ok_or("未启用口令保存")?.forget()?;
        if let Some(link) = active.as_mut() {
            link.remember = Remember::Off;
        }
        Ok(())
    }

    async fn next(&self) -> Result<Update, &'static str> {
        let closed = "连接已关闭";
        let feed = self
            .active
            .lock()
            .unwrap()
            .as_ref()
            .map(|a| Arc::downgrade(&a.feed))
            .ok_or(closed)?;
        let batch = Feed::next_batch(feed.clone()).await.ok_or(closed)?;
        // Never let a late read save or delete credentials for a newer connection.
        let mut active = self.active.lock().unwrap();
        let current = active
            .as_mut()
            .filter(|a| feed.ptr_eq(&Arc::downgrade(&a.feed)))
            .ok_or(closed)?;
        let mut credential = None;
        if let Some(vault) = &self.vault {
            match (&current.remember, batch.status) {
                (Remember::Pending(profile), "connected") if !batch.frames.is_empty() => {
                    if vault.save(profile).is_ok() {
                        current.remember = Remember::Saved;
                        credential = Some("saved");
                    } else {
                        current.remember = Remember::Off;
                        credential = Some("save_failed");
                    }
                }
                (Remember::Saved, "unauthenticated") => {
                    current.remember = Remember::Off;
                    credential = Some(if vault.forget().is_ok() {
                        "forgotten"
                    } else {
                        "forget_failed"
                    });
                }
                (Remember::Pending(_), "unauthenticated" | "incompatible") => {
                    current.remember = Remember::Off;
                    credential = Some("cancelled");
                }
                _ => {}
            }
        }
        Ok(Update { batch, credential })
    }
}

#[tauri::command]
async fn source(
    link: tauri::State<'_, Link>,
    display: tauri::State<'_, mirror::Display>,
    lan: tauri::State<'_, lan::Lan>,
    request: Selection,
) -> Result<LinkInfo, &'static str> {
    let info = link.switch(request)?;
    display.stop();
    lan.stop();
    Ok(info)
}
#[tauri::command]
async fn forget_link(link: tauri::State<'_, Link>) -> Result<(), &'static str> {
    link.forget()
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
async fn frames(link: tauri::State<'_, Link>) -> Result<Update, &'static str> {
    link.next().await
}
#[tauri::command]
async fn trigger(
    link: tauri::State<'_, Link>,
    name: String,
    hold: u32,
    epoch: u64,
) -> Result<i32, &'static str> {
    let feed = link
        .active
        .lock()
        .unwrap()
        .as_ref()
        .map(|a| a.feed.clone())
        .ok_or("未连接")?;
    feed.tap(&name, hold, epoch).await
}
#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .setup(|app| {
            app.manage(Link::new(credentials::local(app)));
            Ok(())
        })
        .manage(mirror::Display::default())
        .manage(lan::Lan::default())
        .on_page_load(|webview, payload| {
            // A reload creates a fresh UI. Never leave a hidden armed link or old share behind.
            if payload.event() == tauri::webview::PageLoadEvent::Started {
                if let Some(link) = webview.try_state::<Link>() {
                    link.active.lock().unwrap().take();
                }
                webview.state::<mirror::Display>().stop();
                webview.state::<lan::Lan>().stop();
            }
        })
        .invoke_handler(tauri::generate_handler![
            source,
            forget_link,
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
mod link_tests;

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
