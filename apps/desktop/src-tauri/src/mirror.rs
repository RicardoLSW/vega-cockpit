//! Ephemeral, authenticated, read-only display. No Tauri IPC bridge or game RPCs exposed.
use axum::{
    http::{header, HeaderMap, StatusCode},
    routing::get,
    Router,
};
use std::{
    sync::{Arc, Mutex},
    time::{Duration, Instant},
};
use tokio::{net::TcpListener, task::JoinHandle};
use uuid::Uuid;

type Screen = Arc<Mutex<Option<(Instant, String)>>>;
#[derive(Default, Clone)]
pub struct Display(Arc<Mutex<(u64, Option<Mirror>)>>);
struct Mirror {
    task: JoinHandle<()>,
    screen: Screen,
}
impl Drop for Mirror {
    fn drop(&mut self) {
        self.task.abort();
        *self.screen.lock().unwrap() = None;
    }
}
impl Display {
    pub fn stop(&self) -> u64 {
        let mut guard = self.0.lock().unwrap();
        guard.0 += 1;
        guard.1.take();
        guard.0
    }
    pub fn active(&self) -> bool {
        self.0.lock().unwrap().1.is_some()
    }
}
async fn serve() -> Result<(Mirror, String), &'static str> {
    let socket = TcpListener::bind((std::net::Ipv4Addr::LOCALHOST, 0))
        .await
        .map_err(|_| "本机回环端口不可用")?;
    let addr = socket.local_addr().map_err(|_| "本地地址不可用")?;
    let key = Uuid::new_v4().simple().to_string();
    let url = format!("http://{addr}/#{key}");
    let screen: Screen = Arc::default();
    let data = screen.clone();
    let app = assets(false).route(
        "/screen",
        get(move |headers: HeaderMap| async move {
            if headers
                .get(header::AUTHORIZATION)
                .and_then(|v| v.to_str().ok())
                .and_then(|s| s.strip_prefix("Bearer "))
                != Some(key.as_str())
            {
                return Err(StatusCode::UNAUTHORIZED);
            }
            let state = data.lock().unwrap();
            let (_, frame) = state
                .as_ref()
                .filter(|(t, _)| t.elapsed() < Duration::from_secs(2))
                .ok_or(StatusCode::SERVICE_UNAVAILABLE)?;
            Ok((
                [
                    (header::CONTENT_TYPE, "application/json"),
                    (header::CACHE_CONTROL, "no-store"),
                ],
                frame.clone(),
            ))
        }),
    );
    let task = tokio::spawn(async move {
        let _ = axum::serve(socket, app).await;
    });
    Ok((Mirror { task, screen }, url))
}

// Only static files are shared. Neither server proxies the game's RPC surface.
pub(super) fn assets(lan: bool) -> Router {
    let mut html = include_str!("../../web/index.html").to_owned();
    if lan {
        html=html.replacen("<html ","<html data-lan ",1).replacen("</head>","<link rel=\"manifest\" href=\"/manifest.webmanifest\"><link rel=\"apple-touch-icon\" href=\"/icon-192.png\"></head>",1);
        let start = html
            .find("<dialog id=\"connectionDialog\"")
            .expect("desktop dialog");
        let end = html
            .find("<dialog id=\"preferences\"")
            .expect("preferences");
        html.replace_range(start..end, "<dialog id=\"connectionDialog\"></dialog>");
    }
    let html = axum::body::Bytes::from(html);
    let mut app = Router::new()
        .route(
            "/",
            get(move || async move {
                (
                    [
                        (header::CONTENT_TYPE, "text/html; charset=utf-8"),
                        (header::CACHE_CONTROL, "no-store"),
                        (header::X_FRAME_OPTIONS, "DENY"),
                        (header::REFERRER_POLICY, "no-referrer"),
                    ],
                    html,
                )
            }),
        )
        .route(
            "/orbit.webp",
            get(|| async {
                (
                    [(header::CONTENT_TYPE, "image/webp")],
                    include_bytes!("../../web/orbit.webp").as_slice(),
                )
            }),
        );
    for (path, kind, body) in [
        ("/lan.css", "text/css", include_str!("../../web/lan.css")),
        (
            "/lan.js",
            "text/javascript",
            include_str!("../../web/lan.js"),
        ),
        ("/mfd.css", "text/css", include_str!("../../web/mfd.css")),
        (
            "/hud.js",
            "text/javascript",
            include_str!("../../web/hud.js"),
        ),
        (
            "/session.js",
            "text/javascript",
            include_str!("../../web/session.js"),
        ),
        (
            "/mfd.js",
            "text/javascript",
            include_str!("../../web/mfd.js"),
        ),
    ] {
        app = app.route(
            path,
            get(move || async move {
                (
                    [
                        (header::CONTENT_TYPE, kind),
                        (header::CACHE_CONTROL, "no-store"),
                        (header::X_FRAME_OPTIONS, "DENY"),
                        (header::REFERRER_POLICY, "no-referrer"),
                    ],
                    body,
                )
            }),
        );
    }
    app
}
#[tauri::command]
pub async fn share(
    display: tauri::State<'_, Display>,
    enabled: bool,
) -> Result<String, &'static str> {
    display.set_enabled(enabled).await
}
impl Display {
    pub async fn set_enabled(&self, enabled: bool) -> Result<String, &'static str> {
        let revision = self.stop();
        if !enabled {
            return Ok(String::new());
        }
        let (server, url) = serve().await?;
        let mut guard = self.0.lock().unwrap();
        if guard.0 != revision {
            return Err("共享已停止");
        }
        guard.1 = Some(server);
        Ok(url)
    }
    pub fn publish(&self, snapshot: &crate::session::Snapshot) -> Result<(), &'static str> {
        let guard = self.0.lock().unwrap();
        let Some(server) = guard.1.as_ref() else {
            return Ok(());
        };
        let snapshot = serde_json::to_string(snapshot).map_err(|_| "副屏快照格式错误")?;
        if snapshot.len() > 262144 || server.task.is_finished() {
            return Err("共享中断或快照过大");
        }
        *server.screen.lock().unwrap() = Some((Instant::now(), snapshot));
        Ok(())
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    async fn get_screen(host: &str, key: &str) -> String {
        let mut socket = tokio::net::TcpStream::connect(host).await.unwrap();
        socket.write_all(format!("GET /screen HTTP/1.1\r\nHost: {host}\r\nConnection: close\r\nAuthorization: Bearer {key}\r\n\r\n").as_bytes()).await.unwrap();
        let mut text = String::new();
        socket.read_to_string(&mut text).await.unwrap();
        text
    }
    #[tokio::test]
    async fn displays_share_fresh_data_only_with_key() {
        let (mirror, url) = serve().await.unwrap();
        let (host, key) = url
            .strip_prefix("http://")
            .unwrap()
            .split_once("/#")
            .unwrap();
        assert!(host.starts_with("127.0.0.1:"));
        assert!(get_screen(host, "wrong").await.contains("401 Unauthorized"));
        assert!(get_screen(host, key)
            .await
            .contains("503 Service Unavailable"));
        *mirror.screen.lock().unwrap() = Some((Instant::now(), "{\"synthetic\":true}".into()));
        let (a, b) = tokio::join!(get_screen(host, key), get_screen(host, key));
        assert!(a.contains("synthetic"));
        assert!(b.contains("synthetic"));
        *mirror.screen.lock().unwrap() =
            Some((Instant::now() - Duration::from_secs(3), "{}".into()));
        assert!(get_screen(host, key)
            .await
            .contains("503 Service Unavailable"));
    }
}
