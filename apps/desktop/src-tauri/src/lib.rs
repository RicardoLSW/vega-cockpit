mod archive;
pub mod bridge;
mod credentials;
mod host;
mod lan;
mod session;
mod tray;
use host::Host;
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
// An empty file is only an OS lock handle. Never persist a PID, address or credential.
#[cfg(any(windows, test))]
fn session_lease(dir: &std::path::Path) -> Result<std::fs::File, &'static str> {
    let file = std::fs::File::options()
        .create(true)
        .truncate(false)
        .read(true)
        .write(true)
        .open(dir.join("session.lock"))
        .map_err(|_| "无法打开本机会话锁")?;
    file.try_lock()
        .map_err(|_| "已有 VEGA 会话或本机锁不可用，请先断开另一窗口")?;
    Ok(file)
}
#[test]
fn one_owner_until_disconnect() {
    let dir = std::env::temp_dir().join(uuid::Uuid::new_v4().to_string());
    std::fs::create_dir(&dir).unwrap();
    let first = session_lease(&dir).unwrap();
    assert!(session_lease(&dir).is_err());
    drop(first);
    drop(session_lease(&dir).unwrap());
    std::fs::remove_dir_all(dir).unwrap();
}
struct Active {
    // The Flutter and legacy launchers share one per-user Windows session slot.
    #[cfg(all(windows, not(test)))]
    lease: Arc<std::fs::File>,
    feed: Arc<Feed>,
    remember: Remember,
}
impl Drop for Active {
    fn drop(&mut self) {
        self.feed.cancel();
    }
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
        #[cfg(all(windows, not(test)))]
        let lease = match active.as_ref() {
            Some(current) => current.lease.clone(),
            None => {
                let err = "无法确认本机会话目录";
                let dir = dirs::data_local_dir()
                    .ok_or(err)?
                    .join("local.vega.flightdeck");
                std::fs::create_dir_all(&dir).map_err(|_| err)?;
                Arc::new(session_lease(&dir)?)
            }
        };
        active.take();
        *active = Some(Active {
            #[cfg(all(windows, not(test)))]
            lease,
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

    #[cfg(test)]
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
        self.verify(&feed, batch)
    }
    fn verify(&self, feed: &std::sync::Weak<Feed>, batch: Batch) -> Result<Update, &'static str> {
        let closed = "连接已关闭";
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
    host: tauri::State<'_, Arc<Host>>,
    request: Selection,
) -> Result<LinkInfo, &'static str> {
    host.inner().switch(request)
}
#[tauri::command]
async fn forget_link(host: tauri::State<'_, Arc<Host>>) -> Result<(), &'static str> {
    host.link.forget()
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
async fn frames(host: tauri::State<'_, Arc<Host>>) -> Result<serde_json::Value, &'static str> {
    host.frames().await
}
#[tauri::command]
async fn trigger(
    host: tauri::State<'_, Arc<Host>>,
    name: String,
    hold: u32,
    epoch: u64,
) -> Result<i32, &'static str> {
    let feed = host
        .link
        .active
        .lock()
        .unwrap()
        .as_ref()
        .map(|a| a.feed.clone())
        .ok_or("未连接")?;
    let result = feed.tap(&name, hold, epoch).await;
    let text = match result {
        Ok(1) => "请求已受理，状态以遥测为准",
        Ok(2) => "未知动作",
        Ok(3) => "当前场景不可用",
        Ok(4) => "已限频，请稍后重试",
        Ok(5) => "操作失败",
        Ok(6) => "不支持长按",
        Ok(7) => "操作已被阻止",
        Ok(_) => "无有效回执",
        Err(_) => "请求失败 · 不自动重试",
    };
    if result.is_ok() {
        host.action_result(&feed, &format!("{name} · {text}"));
    } else {
        host.action_result(&feed, text);
    }
    result
}
#[tauri::command]
fn quit(app: tauri::AppHandle) {
    app.exit(0);
}
#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .setup(|app| {
            let host = Host::new(
                credentials::local(app),
                app.path().app_local_data_dir().ok(),
            );
            app.manage(host.display.clone());
            app.manage(host.lan.clone());
            app.manage(host);
            tray::install(app);
            Ok(())
        })
        .on_page_load(|webview, payload| {
            // A reload is a new UI trust boundary. Hiding/restoring never navigates.
            if payload.event() == tauri::webview::PageLoadEvent::Started {
                if let Some(host) = webview.try_state::<Arc<Host>>() {
                    host.reload();
                }
            }
        })
        .invoke_handler(tauri::generate_handler![
            source,
            forget_link,
            frames,
            trigger,
            quit,
            mirror::share,
            lan::lan_addresses,
            lan::lan_start,
            lan::lan_manage,
            lan::lan_export,
            archive::archive
        ])
        .build(tauri::generate_context!())
        .expect("VEGA could not start the local webview")
        .run(|app, event| {
            if matches!(
                event,
                tauri::RunEvent::ExitRequested { .. } | tauri::RunEvent::Exit
            ) {
                tray::stop(app);
                if let Err(err) = app.state::<Arc<Host>>().shutdown() {
                    eprintln!("{err}");
                }
            }
        });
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
