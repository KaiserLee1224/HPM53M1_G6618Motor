use gui_frb::api;
#[test]
#[ignore]
fn firmware_package_probe() {
    let path = std::env::var_os("G6618_ARTIFACTS")
        .map(std::path::PathBuf::from)
        .unwrap_or_else(|| std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../../build/output"))
        .join("g6618_firmware.ota")
        .to_string_lossy()
        .to_string();
    let info = api::inspect_firmware(path).unwrap();
    println!("pkg={} valid={} version={} A={:?} B={:?} size={}", info.is_package, info.valid, info.package_version, info.slot_a_version, info.slot_b_version, info.file_size);
    assert!(info.is_package && info.valid);
    assert!(info.slot_a_version.is_some() && info.slot_b_version.is_some());
}
