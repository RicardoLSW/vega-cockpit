use sc_telemetry_mock::MockServer;
use sc_telemetry_proto::v1::{FrameHeader, GameFrame, TelemetryStreamResponse};
use std::time::Duration;
use tokio::{
    net::{TcpListener, TcpStream},
    time::{sleep, timeout},
};
use vega_direct::telemetry::Feed;

#[tokio::test]
async fn delayed_stream_open_delivers_the_first_frame_on_the_original_connection() {
    let mock = MockServer::builder()
        .frames((1..100).map(|sequence| TelemetryStreamResponse {
            header: Some(FrameHeader {
                sequence,
                ..Default::default()
            }),
            game: Some(GameFrame::default()),
            ..Default::default()
        }))
        .start()
        .await;
    // Hold the single loopback connection beyond the old 2 s RPC deadline.
    // The official mock itself sends headers immediately, unlike the game menu.
    let listener = TcpListener::bind(("127.0.0.1", 0)).await.unwrap();
    let feed = Feed::start(listener.local_addr().unwrap(), String::new(), true);
    let addr = mock.addr();
    let delayed = tokio::spawn(async move {
        let (mut client, _) = listener.accept().await.unwrap();
        drop(listener);
        sleep(Duration::from_millis(2300)).await;
        let mut server = TcpStream::connect(addr).await.unwrap();
        tokio::io::copy_bidirectional(&mut client, &mut server).await
    });
    timeout(Duration::from_secs(5), async {
        loop {
            let batch = feed.drain();
            if batch.status == "connected" {
                assert!(!batch.frames.is_empty());
                break;
            }
            assert_eq!(batch.status, "connecting");
            assert!(!batch.armed && batch.retry_ms.is_none());
            sleep(Duration::from_millis(20)).await;
        }
    })
    .await
    .unwrap();
    assert_eq!(mock.counters().stream_opens, 1);
    assert!(mock.counters().trigger_calls.is_empty());
    drop(feed);
    delayed.abort();
    mock.shutdown().await;
}

#[tokio::test]
async fn an_open_stream_without_a_first_frame_is_not_stale_or_armed() {
    let mock = MockServer::builder().hang().start().await;
    let feed = Feed::start(mock.addr(), String::new(), true);
    mock.wait_for_stream_opens(1, Duration::from_secs(3)).await;
    sleep(Duration::from_millis(1800)).await;
    let batch = feed.drain();
    assert_eq!(batch.status, "connecting");
    assert!(batch.frames.is_empty() && !batch.armed && batch.retry_ms.is_none());
    assert!(mock.counters().list_actions_calls.is_empty());
    assert!(mock.counters().trigger_calls.is_empty());
    drop(feed);
    mock.shutdown().await;
}
