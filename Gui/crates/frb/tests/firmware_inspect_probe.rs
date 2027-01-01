//! Manual firmware image header verification.
use gui_frb::api;

#[test]
#[ignore]
fn firmware_inspect_probe() {
    let path = std::env::var_os("G6618_ARTIFACTS")
        .map(std::path::PathBuf::from)
        .unwrap_or_else(|| std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../../build/output"))
        .join("g6618_firmware.ota");
    let info = api::inspect_firmware(path.to_string_lossy().to_string()).unwrap();
    println!("valid={} slot={} version={} size={} crc=0x{:08X} err={}", info.valid, info.slot, info.version, info.payload_size, info.payload_crc32, info.error);
    assert!(info.valid);
    assert!(info.is_package);
    assert_eq!(info.slot_a_version, Some(info.package_version));
    assert_eq!(info.slot_b_version, Some(info.package_version));
}
