//! Manual multi-device enumeration diagnostic.
use gui_frb::api;

#[tokio::test]
#[ignore]
async fn usb_devices_probe() {
    let devices = api::usb_devices().await.unwrap();
    println!("{} application device(s)", devices.len());
    for d in &devices {
        println!("{} | {} | {}", d.serial, d.product, d.manufacturer);
    }
    assert!(!devices.is_empty(), "no application device");
    assert!(devices.iter().any(|d| !d.serial.is_empty()));
}
