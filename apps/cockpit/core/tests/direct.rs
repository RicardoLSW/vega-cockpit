use sc_telemetry_mock::{ListActions, MockServer};
use sc_telemetry_proto::v1::*;
use serde_json::{json, Value};
use std::{
    ffi::{CStr, CString},
    time::{Duration, Instant},
};
use vega_direct::{vega_free, vega_request};

fn request(command: Value) -> Value {
    let input = CString::new(command.to_string()).unwrap();
    unsafe {
        let reply = vega_request(input.as_ptr());
        let data = CStr::from_ptr(reply).to_bytes();
        let value = serde_json::from_slice(data).unwrap();
        vega_free(reply);
        value
    }
}

fn pilot(sequence: u64) -> TelemetryStreamResponse {
    TelemetryStreamResponse {
        header: Some(FrameHeader {
            sequence,
            ..Default::default()
        }),
        game: Some(GameFrame {
            state: 3,
            ..Default::default()
        }),
        actor: Some(ActorFrame {
            state: Some(ActorState {
                locomotion: 3,
                crew_role: 1,
                seat_name: "Pilot".into(),
                ..Default::default()
            }),
            ..Default::default()
        }),
        vehicle: Some(VehicleFrame {
            state: Some(VehicleState {
                class_name: "Synthetic".into(),
                ..Default::default()
            }),
        }),
        ..Default::default()
    }
}

#[test]
fn direct_ffi_reads_and_actions_are_gesture_only() {
    let rt = tokio::runtime::Runtime::new().unwrap();
    let secret = uuid::Uuid::new_v4().to_string();
    let mock = rt.block_on(async {
        MockServer::builder()
            .passphrase(secret.clone())
            .interval(Duration::from_millis(30))
            .frames((1..=400).map(pilot))
            .list_actions(ListActions::Ok(vec![TriggerableAction {
                action_name: "v_lights".into(),
                category: "flight".into(),
                holdable: true,
            }]))
            .start()
            .await
    });
    let connect = |address: &str, port: u16| {
        request(json!({"op":"connect","address":address,"port":port,"secret":secret}))
    };
    for bad in [
        "0.0.0.0",
        "example.invalid",
        "https://192.168.0.1",
        "203.0.113.2",
    ] {
        let reply = connect(bad, 2942);
        assert!(reply["error"].is_string());
        assert!(!reply.to_string().contains(&secret));
    }
    assert!(connect("127.0.0.1", 80)["error"].is_string());
    assert!(request(json!({"op":"share"}))["error"].is_string());
    let wait = |ready: fn(&Value) -> bool| {
        let start = Instant::now();
        loop {
            assert!(start.elapsed() < Duration::from_secs(5));
            let data = request(json!({"op":"read"}));
            assert!(!data.to_string().contains(&secret));
            let frame = &data["ok"]["frame"];
            if ready(frame) {
                return frame.clone();
            }
        }
    };
    let closed_port = std::net::TcpListener::bind("127.0.0.1:0")
        .unwrap()
        .local_addr()
        .unwrap()
        .port();
    assert!(connect("127.0.0.1", closed_port)["error"].is_null());
    let refused = wait(|f| f["status"] == "disconnected");
    assert_eq!(refused["linkDetail"], "refused");
    assert!(refused["deck"]["ticket"].is_null());

    let unavailable = rt.block_on(async { MockServer::builder().abort().start().await });
    assert!(connect("127.0.0.1", unavailable.addr().port())["error"].is_null());
    let reply = wait(|f| f["status"] == "disconnected");
    assert_eq!(reply["linkDetail"], "unavailable");
    assert!(!reply.to_string().contains("mock server"));
    request(json!({"op":"disconnect"}));
    rt.block_on(unavailable.shutdown());

    assert!(connect("127.0.0.1", mock.addr().port())["error"].is_null());
    let frame = wait(|f| f["deck"]["state"] == "ready");
    assert!(frame["linkDetail"].is_null());
    assert_eq!(frame["state"]["pilot"], true);
    assert_eq!(mock.counters().trigger_calls.len(), 0);
    let tap = json!({"op":"action","command":{"name":"v_lights","hold":0,"ticket":frame["deck"]["ticket"]}});
    assert_eq!(request(tap.clone())["ok"]["status"], 1);
    assert!(request(tap)["ok"]["error"].is_string());
    assert_eq!(mock.counters().trigger_calls.len(), 1);
    mock.reconfigure(|b| b.passphrase = Some(uuid::Uuid::new_v4().to_string()));
    let cleared = wait(|f| f["status"] == "unauthenticated");
    assert_ne!(cleared["state"]["pilot"], true);
    assert!(cleared["deck"]["ticket"].is_null());
    request(json!({"op":"disconnect"}));
    assert!(request(json!({"op":"read"}))["error"].is_string());
    rt.block_on(mock.shutdown());
}
