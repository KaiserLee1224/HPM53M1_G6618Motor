//! Manual host serial-port diagnostic.
use gui_frb::api;

#[test]
#[ignore]
fn serial_ports_probe() {
    let ports = api::serial_ports().unwrap();
    println!("{} serial ports", ports.len());
    for p in &ports {
        println!("{} kind={} vid={:?} pid={:?} detail={}", p.port_name, p.kind, p.usb_vid, p.usb_pid, p.detail);
    }
    assert!(!ports.is_empty(), "no serial ports found");
}
