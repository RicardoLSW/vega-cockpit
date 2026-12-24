//! Real mock gRPC → headless host → admitted HTTPS SSE client. No WebView or game.
use super::*;
use crate::{archive, host::Host as Cockpit, Selection};
use sc_telemetry_mock::MockServer;
use sc_telemetry_proto::v1::*;
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio_rustls::{
    rustls::{self, pki_types::ServerName, ClientConfig, RootCertStore},
    TlsConnector,
};

fn frame(sequence: u64, end: u64) -> TelemetryStreamResponse {
    TelemetryStreamResponse {
        header: Some(FrameHeader {
            sequence,
            game_time_unix_ms: 1_800_000_000_000 + sequence as i64 * 100,
        }),
        game: Some(GameFrame {
            state: 3,
            ..Default::default()
        }),
        actor: Some(ActorFrame {
            state: Some(ActorState {
                locomotion: 3,
                crew_role: 1,
                player_name: "private-pilot".into(),
                ..Default::default()
            }),
            ..Default::default()
        }),
        vehicle: (sequence != 12).then(|| VehicleFrame {
            state: Some(VehicleState {
                class_name: "fixture".into(),
                flight: Some(VehicleFlight {
                    // The final frame is a transition, not an ordinary sample that
                    // could legally be coalesced with its predecessor under CI jitter.
                    state: Some(VehicleFlightState {
                        gear: Some(if sequence == end { 3 } else { 1 }),
                        ..Default::default()
                    }),
                    instruments: Some(VehicleFlightInstruments {
                        speed: sequence as f32,
                        ..Default::default()
                    }),
                    ..Default::default()
                }),
                annunciators: Some(VehicleAnnunciator {
                    misl: if sequence == 16 { 5 } else { 1 },
                    ..Default::default()
                }),
                ..Default::default()
            }),
        }),
        events: (sequence == 10).then(|| EventsFrame {
            events: vec![GameEvent { r#type: 4 }, GameEvent { r#type: 3 }],
        }),
        ..Default::default()
    }
}

async fn journey(seconds: u64) {
    let dir = std::env::temp_dir().join(Uuid::new_v4().to_string());
    let host = Cockpit::new(None, Some(dir.clone()));
    assert!(host.lan.0.lock().unwrap().server.is_none());
    assert!(host.record(true).is_err());
    let credentials = tls::prepare(Ipv4Addr::LOCALHOST, &dir).unwrap();
    let mut roots = RootCertStore::empty();
    roots.add(credentials.public_root.clone().into()).unwrap();
    let config = ClientConfig::builder_with_provider(Arc::new(
        rustls::crypto::aws_lc_rs::default_provider(),
    ))
    .with_safe_default_protocol_versions()
    .unwrap()
    .with_root_certificates(roots)
    .with_no_client_auth();
    let end = seconds * 10 + 10;
    let mock = MockServer::builder()
        .interval(Duration::from_millis(100))
        .frames((1..=end).map(|n| frame(n, end)))
        .hang()
        .start()
        .await;
    host.switch(Selection::Manual {
        secret: Uuid::new_v4().to_string(),
        port: mock.addr().port(),
        armed: false,
        remember: false,
    })
    .unwrap();
    let first = timeout(Duration::from_secs(3), async {
        loop {
            let view = host.frames().await.unwrap();
            if view["status"] == "connected" {
                break view;
            }
        }
    })
    .await
    .unwrap();
    assert_eq!(first["action_state"], "readonly");
    assert!(first.get("frames").is_none());
    host.record(true).unwrap();
    let server = start(Network::local(), credentials).await.unwrap();
    let addr = server.origin.strip_prefix("https://").unwrap().to_string();
    let hub = server.hub.clone();
    let key = {
        let mut book = hub.book.lock().unwrap();
        let code = book.ticket.as_ref().unwrap().code.clone();
        let key = book.claim(&code, "tablet", Instant::now()).unwrap();
        let id = book.devices[0].id.clone();
        book.change(&id, "approve", "follow", Instant::now())
            .unwrap();
        key
    };
    host.lan.0.lock().unwrap().server = Some(server);
    let tcp = tokio::net::TcpStream::connect(&addr).await.unwrap();
    let mut socket = TlsConnector::from(Arc::new(config))
        .connect(ServerName::try_from("127.0.0.1").unwrap(), tcp)
        .await
        .unwrap();
    socket
        .write_all(
            format!("GET /live HTTP/1.1\r\nHost: {addr}\r\nCookie: {COOKIE}{key}\r\n\r\n")
                .as_bytes(),
        )
        .await
        .unwrap();
    let mut lines = BufReader::new(socket).lines();
    // Model the effect of minimize/hide: no desktop snapshot reads until restore.
    assert!(host.summary().contains("只读授权 1"));
    let start = Instant::now();
    let (mut last, mut missing, mut alert, mut approvals) = (0, false, false, 0);
    loop {
        let line = timeout(Duration::from_secs(4), lines.next_line())
            .await
            .unwrap()
            .unwrap()
            .unwrap();
        let Some(payload) = line.strip_prefix("data:") else {
            continue;
        };
        assert!(!payload.contains("private-pilot"));
        let data: Value = serde_json::from_str(payload).unwrap();
        if data["approved"] == true {
            approvals += 1;
            continue;
        }
        assert!(data.get("log").is_none() && data.get("history").is_none());
        let state = &data["state"];
        if data["status"] == "stale" {
            assert!(state["speed"].is_null() && state["time"].is_null());
            assert_eq!(data["alarms"], json!([]));
            break;
        }
        let n = (state["time"].as_u64().unwrap() - 1_800_000_000_000) / 100;
        assert!(n > last);
        if n == 12 {
            missing = state["speed"].is_null() && state["ship"].is_null();
        } else {
            assert_eq!(state["speed"].as_f64(), Some(n as f64));
        }
        if n == 16 {
            alert = data["alarms"][0] == "导弹来袭，请采取对抗措施";
        }
        last = n;
        if n == end {
            assert!(start.elapsed() >= Duration::from_secs(seconds));
            assert_eq!(approvals, 1);
            assert!(missing && alert);
            for _ in 0..3 {
                let restored = host.frames().await.unwrap();
                assert_eq!(restored["received"], end);
                assert_eq!(restored["snapshot"]["stats"]["missiles"], 1);
                assert_eq!(restored["recording"], true);
            }
            assert_eq!(mock.counters().stream_opens, 1);
        }
    }
    assert_eq!(last, end);
    let resumed = timeout(Duration::from_secs(4), async {
        loop {
            let line = lines.next_line().await.unwrap().unwrap();
            if let Some(payload) = line.strip_prefix("data:") {
                let data: Value = serde_json::from_str(payload).unwrap();
                if data["status"] == "connected" {
                    break data;
                }
            }
        }
    })
    .await
    .unwrap();
    assert!(resumed["state"]["speed"].as_f64().unwrap() < 10.0);
    assert_eq!(mock.counters().stream_opens, 2);
    assert!(mock.counters().trigger_calls.is_empty());
    host.shutdown().unwrap();
    assert!(hub.book.lock().unwrap().devices.is_empty());
    assert!(host.summary().contains("设备共享已关"));
    timeout(Duration::from_secs(2), async {
        while lines.next_line().await.is_ok_and(|s| s.is_some()) {}
    })
    .await
    .unwrap();
    assert!(tokio::net::TcpStream::connect(addr).await.is_err());
    assert!(host.frames().await.is_err());
    let rows = serde_json::to_value(archive::access(&dir, "read", None).unwrap()).unwrap();
    // The mock restarts its clock: the second subscription must not append
    // to the first session's timeline, incident window or totals.
    assert_eq!(rows.as_array().unwrap().len(), 2);
    assert_eq!(rows[0]["stats"]["missiles"], 0);
    assert_eq!(rows[0]["history"][0]["break"], true);
    let history = rows[1]["history"].as_array().unwrap();
    assert!(history.len() >= seconds as usize);
    for pair in history.windows(2) {
        assert_eq!(
            pair[1]["time"].as_i64().unwrap() - pair[0]["time"].as_i64().unwrap(),
            1000
        );
    }
    let events: Vec<_> = rows[1]["log"]
        .as_array()
        .unwrap()
        .iter()
        .rev()
        .filter(|e| e["kind"] == "角色")
        .map(|e| e["text"].as_str().unwrap())
        .collect();
    assert_eq!(events, ["离开座位", "进入座位"]);
    assert_eq!(rows[1]["stats"]["missiles"], 1);
    mock.shutdown().await;
    std::fs::remove_dir_all(dir).unwrap();
}

#[tokio::test]
async fn headless_host() {
    journey(2).await;
}

#[tokio::test]
#[ignore = "real-time 60s soak; run explicitly before delivery"]
async fn headless_minute() {
    journey(60).await;
}
