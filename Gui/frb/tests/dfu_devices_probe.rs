//! Manual DFU enumeration diagnostic.
use gui_frb::api;

#[tokio::test]
#[ignore]
async fn dfu_devices_probe() {
    let devices = api::dfu_devices().await.unwrap();
    println!("{} DFU device(s)", devices.len());
    for d in &devices {
        println!("{} | {}", d.serial, d.product);
    }
    assert!(!devices.is_empty(), "no DFU device");
}
