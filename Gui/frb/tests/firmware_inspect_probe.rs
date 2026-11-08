//! Manual firmware image header verification.
use gui_frb::api;

#[test]
#[ignore]
fn firmware_inspect_probe() {
    let path = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../build/output/ota/slot_active.bin");
    let info = api::inspect_firmware(path.to_string_lossy().to_string()).unwrap();
    println!("valid={} slot={} version={} size={} crc=0x{:08X} err={}", info.valid, info.slot, info.version, info.payload_size, info.payload_crc32, info.error);
    assert!(info.valid);
    assert_eq!(info.slot, 0);
}
