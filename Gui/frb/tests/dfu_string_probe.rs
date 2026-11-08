use nusb::MaybeFuture;
use std::num::NonZeroU8;
use std::time::Duration;
#[test]
#[ignore]
fn dfu_string_probe() {
    for d in nusb::list_devices().wait().unwrap() {
        if d.vendor_id() == 0x34B7 && d.product_id() == 0x6619 {
            println!("prod={:?} serial={:?}", d.product_string(), d.serial_number());
            for i in d.interfaces() {
                println!("iface {} str={:?}", i.interface_number(), i.interface_string());
            }
            let dev = d.open().wait().unwrap();
            let s = dev.get_string_descriptor(NonZeroU8::new(4).unwrap(), 0x0409, Duration::from_secs(1)).wait();
            println!("desc4={:?}", s);
        }
    }
}
