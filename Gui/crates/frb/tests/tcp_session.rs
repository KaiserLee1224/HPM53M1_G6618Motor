//! FRB API round-trip over the real TCP simulator: verifies the AnyTransport
//! wrapper and the global session used by the Flutter host.

use gui_frb::api;
use gui_sim::SimDevice;
use std::sync::Arc;

async fn start_sim() -> String {
    let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../../config");
    let dev = Arc::new(tokio::sync::Mutex::new(SimDevice::from_config_dir(&dir).unwrap()));
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap().to_string();
    tokio::spawn(async move {
        let _ = gui_sim::serve(listener, dev).await;
    });
    addr
}

#[tokio::test]
async fn frb_api_handshake_and_control_over_any_transport() {
    let addr = start_sim().await;
    api::connect(addr).await.unwrap();
    let (major, _minor, caps, name) = api::proto_info().await.unwrap();
    assert_eq!(major, 1);
    assert_eq!(caps & 0x3, 0x3);
    assert!(!name.is_empty());

    let count = api::param_meta_count().await.unwrap();
    assert!(count > 10);
    api::ctrl_set_mode(2).await.unwrap();
    api::ctrl_set_speed(12.0).await.unwrap();
    api::ctrl_start().await.unwrap();
    let status = api::status_get().await.unwrap();
    assert!(status.motor_running);
    api::ctrl_stop().await.unwrap();
    api::disconnect().await.unwrap();
}
