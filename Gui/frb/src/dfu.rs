//! Native USB-DFU flasher for the G6618 bootloader (VID:PID 34B7:6619).
//!
//! Implements the standard DFU 1.1 class requests directly through nusb, so
//! the host application no longer depends on a system `dfu-util` install.

use nusb::transfer::{ControlIn, ControlOut, ControlType, Recipient};
use nusb::MaybeFuture;
use std::fs;
use std::num::NonZeroU8;
use std::time::Duration;

const VID: u16 = 0x34B7;
const PID: u16 = 0x6619;
const IFACE: u8 = 0;
const TIMEOUT: Duration = Duration::from_secs(6);
const BLOCK: usize = 1024;

const DFU_DNLOAD: u8 = 0x01;
const DFU_GETSTATUS: u8 = 0x03;
const DFU_CLRSTATUS: u8 = 0x04;
const DFU_ABORT: u8 = 0x06;

#[derive(Debug, Clone)]
pub struct DfuDeviceDto {
    pub serial: String,
    pub product: String,
    pub target_slot: Option<u8>,
}

#[derive(Debug, Clone, Copy)]
struct DfuStatus {
    status: u8,
    poll_ms: u32,
    state: u8,
}

impl DfuStatus {
    fn parse(data: &[u8]) -> Result<Self, String> {
        if data.len() < 6 {
            return Err(format!("DFU_GETSTATUS short reply: {} bytes", data.len()));
        }
        Ok(Self {
            status: data[0],
            poll_ms: u32::from_le_bytes([data[1], data[2], data[3], 0]),
            state: data[4],
        })
    }
}

fn dfu_label(info: &nusb::DeviceInfo) -> String {
    let mut label = info
        .interfaces()
        .find_map(|i| i.interface_string().map(str::to_string))
        .unwrap_or_default();
    if label.is_empty() {
        if let Ok(dev) = info.open().wait() {
            if let Ok(s) = dev
                .get_string_descriptor(
                    NonZeroU8::new(4).unwrap(),
                    0x0409,
                    Duration::from_millis(600),
                )
                .wait()
            {
                label = s;
            }
        }
    }
    if label.is_empty() {
        label = info
            .product_string()
            .unwrap_or("G6618 DFU Bootloader")
            .to_string();
    }
    label
}

fn slot_from_label(label: &str) -> Option<u8> {
    if label.contains("(B)") || label.contains("BACKUP") {
        Some(1)
    } else if label.contains("(A)") || label.contains("ACTIVE") {
        Some(0)
    } else {
        None
    }
}

fn slot_name(slot: u8) -> &'static str {
    match slot {
        0 => "A",
        1 => "B",
        _ => "?",
    }
}

#[derive(Debug, Clone)]
pub struct PackageSlot {
    pub slot: u8,
    pub version: u32,
    pub image_size: u32,
    pub image_crc32: u32,
    pub data: Vec<u8>,
}

#[derive(Debug, Clone)]
pub struct PackageInfo {
    pub version: u32,
    pub slots: [Option<PackageSlot>; 2],
}

fn crc32_ieee(data: &[u8]) -> u32 {
    let mut crc = 0xFFFF_FFFFu32;
    for &b in data {
        crc ^= b as u32;
        for _ in 0..8 {
            crc = if crc & 1 != 0 { (crc >> 1) ^ 0xEDB8_8320 } else { crc >> 1 };
        }
    }
    !crc
}

pub(crate) fn parse_firmware_package(data: &[u8]) -> Result<PackageInfo, String> {
    const HEADER: usize = 96;
    const ENTRY: usize = 32;
    if data.len() < HEADER || &data[0..4] != b"GOTA" {
        return Err("not a GOTA firmware package".to_string());
    }
    let u16_at = |o: usize| u16::from_le_bytes(data[o..o + 2].try_into().unwrap());
    let u32_at = |o: usize| u32::from_le_bytes(data[o..o + 4].try_into().unwrap());
    if u16_at(4) != 1 || u16_at(6) != 2 || u32_at(12) != HEADER as u32
        || u32_at(16) as usize != data.len()
    {
        return Err("bad GOTA package header".to_string());
    }
    let version = u32_at(8);
    let mut slots: [Option<PackageSlot>; 2] = [None, None];
    for i in 0..2 {
        let base = 0x20 + i * ENTRY;
        let slot = data[base];
        let flags = data[base + 1];
        let slot_version = u32_at(base + 4);
        let image_size = u32_at(base + 8);
        let image_crc32 = u32_at(base + 12);
        let offset = u32_at(base + 16);
        if slot > 1 || (flags & 1) == 0 {
            continue;
        }
        let start = offset as usize;
        let end = start.saturating_add(image_size as usize);
        if end > data.len() || image_size < 64 {
            return Err(format!("bad GOTA slot {slot} range"));
        }
        let payload = data[start..end].to_vec();
        if crc32_ieee(&payload) != image_crc32 {
            return Err(format!("bad GOTA slot {slot} CRC"));
        }
        if image_slot(&payload)? != slot {
            return Err(format!("GOTA slot {slot} payload header mismatch"));
        }
        slots[slot as usize] = Some(PackageSlot {
            slot,
            version: slot_version,
            image_size,
            image_crc32,
            data: payload,
        });
    }
    Ok(PackageInfo { version, slots })
}

fn image_slot(image: &[u8]) -> Result<u8, String> {
    if image.len() < 64 {
        return Err(format!("image too small: {} < 64", image.len()));
    }
    let u16_at = |o: usize| u16::from_le_bytes(image[o..o + 2].try_into().unwrap());
    let u32_at = |o: usize| u32::from_le_bytes(image[o..o + 4].try_into().unwrap());
    if u32_at(0) != 0x0A4D_5048 || u32_at(4) != 0x4749_4D47 {
        return Err("bad image signature/magic".to_string());
    }
    if u16_at(8) != 1 {
        return Err(format!("unsupported image header version {}", u16_at(8)));
    }
    let slot = u16_at(10) as u8;
    if slot > 1 {
        return Err(format!("bad image slot {slot}"));
    }
    let expected_base = if slot == 0 { 0x8002_0000u32 } else { 0x8008_F000u32 };
    if u32_at(24) != expected_base {
        return Err(format!("image load address 0x{:08X} != slot base", u32_at(24)));
    }
    if u32_at(16) as usize + 64 != image.len() {
        return Err("image payload length does not match file size".to_string());
    }
    Ok(slot)
}

pub fn list_dfu_devices() -> Result<Vec<DfuDeviceDto>, String> {
    let mut out = Vec::new();
    for info in nusb::list_devices()
        .wait()
        .map_err(|e| format!("DFU enumerate: {e}"))?
    {
        if info.vendor_id() == VID && info.product_id() == PID {
            let label = dfu_label(&info);
            out.push(DfuDeviceDto {
                serial: info.serial_number().unwrap_or("").to_string(),
                product: label.clone(),
                target_slot: slot_from_label(&label),
            });
        }
    }
    Ok(out)
}

fn get_status(iface: &nusb::Interface) -> Result<DfuStatus, String> {
    let data = iface
        .control_in(
            ControlIn {
                control_type: ControlType::Class,
                recipient: Recipient::Interface,
                request: DFU_GETSTATUS,
                value: 0,
                index: IFACE as u16,
                length: 6,
            },
            TIMEOUT,
        )
        .wait()
        .map_err(|e| format!("DFU_GETSTATUS: {e}"))?;
    DfuStatus::parse(&data)
}

fn clear_status(iface: &nusb::Interface) -> Result<(), String> {
    iface
        .control_out(
            ControlOut {
                control_type: ControlType::Class,
                recipient: Recipient::Interface,
                request: DFU_CLRSTATUS,
                value: 0,
                index: IFACE as u16,
                data: &[],
            },
            TIMEOUT,
        )
        .wait()
        .map_err(|e| format!("DFU_CLRSTATUS: {e}"))
}

fn abort(iface: &nusb::Interface) -> Result<(), String> {
    iface
        .control_out(
            ControlOut {
                control_type: ControlType::Class,
                recipient: Recipient::Interface,
                request: DFU_ABORT,
                value: 0,
                index: IFACE as u16,
                data: &[],
            },
            TIMEOUT,
        )
        .wait()
        .map_err(|e| format!("DFU_ABORT: {e}"))
}

fn dnload(iface: &nusb::Interface, block: u16, data: &[u8]) -> Result<(), String> {
    iface
        .control_out(
            ControlOut {
                control_type: ControlType::Class,
                recipient: Recipient::Interface,
                request: DFU_DNLOAD,
                value: block,
                index: IFACE as u16,
                data,
            },
            TIMEOUT,
        )
        .wait()
        .map_err(|e| format!("DFU_DNLOAD block {block}: {e}"))
}

fn wait_idle(iface: &nusb::Interface) -> Result<DfuStatus, String> {
    loop {
        let st = get_status(iface)?;
        if st.state == 10 {
            return Err(format!("DFU device error status=0x{:02X}", st.status));
        }
        if st.state != 4 {
            return Ok(st);
        }
        std::thread::sleep(Duration::from_millis(st.poll_ms.max(1) as u64));
    }
}

/// Flash a prepared slot image (including its 64-byte image header).
pub fn flash_image(serial: Option<&str>, path: &str) -> Result<String, String> {
    flash_image_with_progress(serial, path, |_, _, _, _| {})
}

/// Same as [`flash_image`], with a per-block progress callback.
pub fn flash_image_with_progress<F>(
    serial: Option<&str>,
    path: &str,
    mut progress: F,
) -> Result<String, String>
where
    F: FnMut(u64, u64, u32, u32),
{
    let raw = fs::read(path).map_err(|e| format!("read {path}: {e}"))?;
    if raw.is_empty() {
        return Err("firmware image is empty".to_string());
    }
    let info = nusb::list_devices()
        .wait()
        .map_err(|e| format!("DFU enumerate: {e}"))?
        .find(|d| {
            d.vendor_id() == VID
                && d.product_id() == PID
                && serial.is_none_or(|want| d.serial_number() == Some(want))
        })
        .ok_or_else(|| "G6618 DFU device 34B7:6619 not found".to_string())?;
    let label = dfu_label(&info);
    let target = slot_from_label(&label).ok_or_else(|| {
        format!(
            "cannot determine DFU target slot from '{label}'; enter DFU again and refresh"
        )
    })?;
    let image = if raw.starts_with(b"GOTA") {
        let package = parse_firmware_package(&raw)?;
        package
            .slots
            .get(target as usize)
            .and_then(|x| x.as_ref())
            .map(|s| s.data.clone())
            .ok_or_else(|| format!("package has no slot {} payload", slot_name(target)))?
    } else {
        raw
    };
    let image_slot = image_slot(&image)?;
    if image_slot != target {
        let want = if target == 0 { "slot A payload" } else { "slot B payload" };
        return Err(format!(
            "image slot {} does not match DFU target {}; select {want}",
            slot_name(image_slot),
            slot_name(target)
        ));
    }
    let device = info.open().wait().map_err(|e| format!("DFU open: {e}"))?;
    let iface = device
        .claim_interface(IFACE)
        .wait()
        .map_err(|e| format!("DFU claim interface: {e}"))?;
    let _ = iface.set_alt_setting(0).wait();

    let mut st = get_status(&iface)?;
    if st.status != 0 || st.state == 10 {
        let _ = clear_status(&iface);
        st = get_status(&iface)?;
    }
    if st.status != 0 {
        let _ = abort(&iface);
        return Err(format!(
            "DFU device error status=0x{:02X} state={}",
            st.status, st.state
        ));
    }
    if st.state != 2 && st.state != 5 {
        let _ = abort(&iface);
        return Err(format!("DFU not idle (state={})", st.state));
    }

    let total = image.len() as u64;
    let blocks = image.len().div_ceil(BLOCK);
    progress(0, total, 0, blocks as u32);
    let mut written = 0u64;
    for (index, chunk) in image.chunks(BLOCK).enumerate() {
        dnload(&iface, index as u16, chunk)?;
        let st = wait_idle(&iface)?;
        if st.state != 5 && st.state != 2 {
            return Err(format!("DFU block {index} unexpected state {}", st.state));
        }
        written += chunk.len() as u64;
        progress(written, total, (index + 1) as u32, blocks as u32);
    }
    // Zero-length DNLOAD finalizes the manifest and triggers the reset.
    dnload(&iface, blocks as u16, &[])?;
    let _ = wait_idle(&iface);
    progress(total, total, blocks as u32, blocks as u32);
    Ok(format!("flashed {} bytes in {} blocks", image.len(), blocks))
}

#[allow(dead_code)]
fn _dfu_upload_marker() {}
