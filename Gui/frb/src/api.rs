//! frb 导出面：Gui 客户端 API（全局单会话 + tokio runtime）。
use gui_core::params::{
    decode_meta_resp, decode_value, encode_name, encode_value, ParamMeta, ParamType, ParamValue,
};
use gui_core::proto::{cmd, ctrl};
use gui_core::session::{RequestKind, Session, SessionError};
use gui_core::transport::{TcpTransport, Transport};
use crate::frb_generated::StreamSink;
use crate::usb_transport::{list_usb_devices, UsbTransport};
use std::future::Future;
use std::sync::atomic::{AtomicBool, AtomicU8, AtomicU64, Ordering};
use std::sync::OnceLock;
use tokio::sync::Mutex;

static RUNTIME: OnceLock<tokio::runtime::Runtime> = OnceLock::new();
static CLIENT: OnceLock<Mutex<Option<Session<AnyTransport>>>> = OnceLock::new();
static CONNECTED: AtomicBool = AtomicBool::new(false);
static RECONNECTS: AtomicU64 = AtomicU64::new(0);
/// 0 = probe, 1 = STATUS_EXT supported, 2 = fallback STATUS_GET.
static EXT_STATUS: AtomicU8 = AtomicU8::new(0);

#[derive(Debug, Clone)]
pub struct FirmwareInfoDto {
    pub path: String,
    pub file_size: u32,
    pub slot: u8,
    pub version: u32,
    pub payload_size: u32,
    pub payload_crc32: u32,
    pub load_addr: u32,
    pub entry: u32,
    pub valid: bool,
    pub error: String,
    pub is_package: bool,
    pub package_version: u32,
    pub slot_a_version: Option<u32>,
    pub slot_a_crc32: Option<u32>,
    pub slot_b_version: Option<u32>,
    pub slot_b_crc32: Option<u32>,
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

/// Parse and verify a 64-byte G6618 slot image header, including payload CRC.
pub fn inspect_firmware(path: String) -> Result<FirmwareInfoDto, FrbError> {
    let data = std::fs::read(&path).map_err(|e| FrbError { code: 0x401, message: format!("read {path}: {e}") })?;
    if data.len() < 64 {
        return Ok(FirmwareInfoDto { path, file_size: data.len() as u32, slot: 0, version: 0, payload_size: 0, payload_crc32: 0, load_addr: 0, entry: 0, valid: false, error: "file smaller than 64-byte header".into(), is_package: false, package_version: 0, slot_a_version: None, slot_a_crc32: None, slot_b_version: None, slot_b_crc32: None });
    }
    if data.starts_with(b"GOTA") {
        return match crate::dfu::parse_firmware_package(&data) {
            Ok(pkg) => Ok(FirmwareInfoDto {
                path,
                file_size: data.len() as u32,
                slot: 0xFF,
                version: pkg.version,
                payload_size: 0,
                payload_crc32: 0,
                load_addr: 0,
                entry: 0,
                valid: true,
                error: String::new(),
                is_package: true,
                package_version: pkg.version,
                slot_a_version: pkg.slots[0].as_ref().map(|s| s.version),
                slot_a_crc32: pkg.slots[0].as_ref().map(|s| s.image_crc32),
                slot_b_version: pkg.slots[1].as_ref().map(|s| s.version),
                slot_b_crc32: pkg.slots[1].as_ref().map(|s| s.image_crc32),
            }),
            Err(e) => Ok(FirmwareInfoDto {
                path,
                file_size: data.len() as u32,
                slot: 0xFF,
                version: 0,
                payload_size: 0,
                payload_crc32: 0,
                load_addr: 0,
                entry: 0,
                valid: false,
                error: e,
                is_package: true,
                package_version: 0,
                slot_a_version: None,
                slot_a_crc32: None,
                slot_b_version: None,
                slot_b_crc32: None,
            }),
        };
    }
    let u16_at = |o: usize| u16::from_le_bytes(data[o..o + 2].try_into().unwrap());
    let u32_at = |o: usize| u32::from_le_bytes(data[o..o + 4].try_into().unwrap());
    let signature = u32_at(0);
    let magic = u32_at(4);
    let header_version = u16_at(8);
    let slot = u16_at(10) as u8;
    let version = u32_at(12);
    let payload_size = u32_at(16);
    let payload_crc32 = u32_at(20);
    let load_addr = u32_at(24);
    let entry_offset = u32_at(28);
    let header_crc32 = u32_at(32);
    let mut error = String::new();
    if signature != 0x0A4D_5048 { error = format!("bad signature 0x{signature:08X}"); }
    else if magic != 0x4749_4D47 { error = "bad magic".into(); }
    else if header_version != 1 { error = format!("unsupported header version {header_version}"); }
    else if slot > 1 { error = format!("bad slot {slot}"); }
    else if load_addr != if slot == 0 { 0x8002_0000 } else { 0x8008_F000 } { error = "load address mismatch".into(); }
    else if entry_offset != 64 { error = "entry offset mismatch".into(); }
    else if crc32_ieee(&data[..32]) != header_crc32 { error = "header CRC mismatch".into(); }
    else if data.len() as u32 != 64 + payload_size { error = format!("file length {} != header payload {}", data.len(), payload_size); }
    else if crc32_ieee(&data[64..]) != payload_crc32 { error = "payload CRC mismatch".into(); }
    Ok(FirmwareInfoDto {
        path,
        file_size: data.len() as u32,
        slot,
        version,
        payload_size,
        payload_crc32,
        load_addr,
        entry: load_addr.saturating_add(entry_offset),
        valid: error.is_empty(),
        error,
        is_package: false,
        package_version: 0,
        slot_a_version: None,
        slot_a_crc32: None,
        slot_b_version: None,
        slot_b_crc32: None,
    })
}

#[derive(Debug, Clone)]
pub struct TuneStatusDto {
    pub kind: u8,
    pub flags: u8,
    pub failure: u8,
    pub progress: f32,
    pub elapsed_ms: u32,
    pub f0: f32,
    pub f1: f32,
    pub f2: f32,
    pub f3: f32,
    pub f4: f32,
    pub f5: f32,
    pub f6: f32,
    pub f7: f32,
    pub u0: u32,
    pub u1: u32,
    pub u2: u32,
    pub u3: u32,
}

#[derive(Debug, Clone)]
pub struct DfuProgressDto {
    pub written: u32,
    pub total: u32,
    pub block: u32,
    pub blocks: u32,
    pub state: String,
    pub message: String,
}

/// DFU flash with per-block progress events. The returned Dart value is a
/// stream; it closes after a final DONE/ERROR event.
pub fn dfu_flash_with_progress(
    serial: String,
    path: String,
    sink: StreamSink<DfuProgressDto>,
) -> Result<(), FrbError> {
    std::thread::spawn(move || {
        let result = crate::dfu::flash_image_with_progress(
            if serial.is_empty() { None } else { Some(serial.as_str()) },
            &path,
            |written, total, block, blocks| {
                let _ = sink.add(DfuProgressDto {
                    written: written.min(u32::MAX as u64) as u32,
                    total: total.min(u32::MAX as u64) as u32,
                    block,
                    blocks,
                    state: "FLASHING".to_string(),
                    message: String::new(),
                });
            },
        );
        match result {
            Ok(msg) => {
                let _ = sink.add(DfuProgressDto {
                    written: 0,
                    total: 0,
                    block: 0,
                    blocks: 0,
                    state: "DONE".to_string(),
                    message: msg,
                });
            }
            Err(e) => {
                let _ = sink.add(DfuProgressDto {
                    written: 0,
                    total: 0,
                    block: 0,
                    blocks: 0,
                    state: "ERROR".to_string(),
                    message: e,
                });
            }
        }
    });
    Ok(())
}

#[derive(Debug, Clone)]
pub struct BootInfoDto {
    pub running_slot: u8,
    pub active_slot: u8,
    pub pending_slot: u8,
    pub attempts: u8,
    pub confirmed: u8,
    pub target_slot: u8,
    pub target_valid: bool,
    pub version: u32,
    pub slot_a_version: Option<u32>,
    pub slot_a_valid: bool,
    pub slot_b_version: Option<u32>,
    pub slot_b_valid: bool,
}

/// v1.6 boot metadata: active slot, pending slot, boot attempts and version.
pub async fn boot_info() -> Result<BootInfoDto, FrbError> {
    let b = on_tokio(request(cmd::BOOT_INFO, vec![], RequestKind::Read)).await??;
    if !matches!(b.len(), 11 | 21) {
        return Err(FrbError { code: 0x104, message: format!("BOOT_INFO length: {} bytes", b.len()) });
    }
    Ok(BootInfoDto {
        running_slot: b[0],
        active_slot: b[1],
        pending_slot: b[2],
        attempts: b[3],
        confirmed: b[4],
        target_slot: b[5],
        target_valid: b[6] != 0,
        version: u32::from_le_bytes(b[7..11].try_into().unwrap()),
        slot_a_version: (b.len() >= 21).then(|| u32::from_le_bytes(b[11..15].try_into().unwrap())),
        slot_a_valid: b.len() >= 21 && b[15] != 0,
        slot_b_version: (b.len() >= 21).then(|| u32::from_le_bytes(b[16..20].try_into().unwrap())),
        slot_b_valid: b.len() >= 21 && b[20] != 0,
    })
}

pub(crate) fn runtime() -> &'static tokio::runtime::Runtime {
    RUNTIME.get_or_init(|| tokio::runtime::Runtime::new().expect("tokio runtime"))
}
pub use crate::serial_terminal::SerialPortDto;

/// List host serial ports for the standalone terminal. The G6618 CDC port
/// usually appears as an `USB` entry with the application VID/PID.
pub fn serial_ports() -> Result<Vec<SerialPortDto>, FrbError> {
    crate::serial_terminal::list_serial_ports().map_err(|e| FrbError { code: 0x201, message: e })
}

/// Open a raw serial terminal. Bytes are streamed to Dart unchanged so the UI
/// can render ANSI/VT100 colour and control sequences.
pub fn serial_open(port_name: String, baud: u32, sink: StreamSink<Vec<u8>>) -> Result<(), FrbError> {
    crate::serial_terminal::open_serial(port_name, baud, sink)
        .map_err(|e| FrbError { code: 0x202, message: e })
}

pub fn serial_write(data: Vec<u8>) -> Result<(), FrbError> {
    crate::serial_terminal::write_serial(data).map_err(|e| FrbError { code: 0x203, message: e })
}

pub fn serial_close() {
    crate::serial_terminal::close_serial();
}

pub fn serial_is_open() -> bool {
    crate::serial_terminal::serial_is_open()
}

pub use crate::dfu::DfuDeviceDto;

/// Enumerate G6618 native DFU bootloader devices (34B7:6619).
pub async fn dfu_devices() -> Result<Vec<DfuDeviceDto>, FrbError> {
    on_tokio(async move {
        crate::dfu::list_dfu_devices().map_err(|e| FrbError { code: 0x301, message: e })
    })
    .await?
}

/// Flash a prepared slot image with the host-side DFU implementation.
pub async fn dfu_flash(serial: String, path: String) -> Result<String, FrbError> {
    on_tokio(async move {
        tokio::task::spawn_blocking(move || {
            let serial = if serial.is_empty() { None } else { Some(serial.as_str()) };
            crate::dfu::flash_image(serial, &path)
        })
        .await
        .map_err(|e| FrbError { code: 0x302, message: format!("DFU task: {e}") })?
        .map_err(|e| FrbError { code: 0x303, message: e })
    })
    .await?
}

#[derive(Debug, Clone)]
pub struct UsbDeviceDto {
    pub serial: String,
    pub product: String,
    pub manufacturer: String,
}

/// Enumerate connected G6618 application devices by serial.
pub async fn usb_devices() -> Result<Vec<UsbDeviceDto>, FrbError> {
    on_tokio(async move {
        list_usb_devices()
            .map(|v| {
                v.into_iter()
                    .map(|d| UsbDeviceDto {
                        serial: d.serial,
                        product: d.product,
                        manufacturer: d.manufacturer,
                    })
                    .collect()
            })
            .map_err(|e| FrbError {
                code: 0x101,
                message: e,
            })
    })
    .await?
}

/// Transport carrier for the single global session. RPITIT is not
/// object-safe, so the two concrete links are wrapped in a small enum instead
/// of a trait object.
pub enum AnyTransport {
    Tcp(TcpTransport),
    Usb(UsbTransport),
}

impl Transport for AnyTransport {
    async fn write_all(&mut self, buf: &[u8]) -> Result<(), gui_core::transport::TransportError> {
        match self {
            Self::Tcp(t) => t.write_all(buf).await,
            Self::Usb(t) => t.write_all(buf).await,
        }
    }

    async fn read_some(&mut self, buf: &mut [u8]) -> Result<usize, gui_core::transport::TransportError> {
        match self {
            Self::Tcp(t) => t.read_some(buf).await,
            Self::Usb(t) => t.read_some(buf).await,
        }
    }
}

fn client() -> &'static Mutex<Option<Session<AnyTransport>>> {
    CLIENT.get_or_init(|| Mutex::new(None))
}

#[derive(Debug, Clone)]
pub struct FrbError {
    pub code: u32,
    pub message: String,
}
impl std::fmt::Display for FrbError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "code={} {}", self.code, self.message)
    }
}
impl std::error::Error for FrbError {}

fn map_err(e: SessionError) -> FrbError {
    match e {
        SessionError::Status(s) => FrbError {
            code: s as u32,
            message: format!("device status {s}"),
        },
        SessionError::Timeout => FrbError {
            code: 0x100,
            message: "request timeout".into(),
        },
        SessionError::Transport(err) => {
            CONNECTED.store(false, Ordering::SeqCst);
            FrbError {
                code: 0x101,
                message: format!("transport: {err}"),
            }
        }
        SessionError::Closed => {
            CONNECTED.store(false, Ordering::SeqCst);
            FrbError {
                code: 0x102,
                message: "connection closed".into(),
            }
        }
        SessionError::BadPayload => FrbError {
            code: 0x1FF,
            message: "payload too long".into(),
        },
    }
}

/// 在自有 tokio runtime 上执行（frb 线程无 reactor 上下文）。
async fn on_tokio<F, T>(fut: F) -> Result<Result<T, FrbError>, FrbError>
where
    F: Future<Output = Result<T, FrbError>> + Send + 'static,
    T: Send + 'static,
{
    runtime()
        .spawn(fut)
        .await
        .map_err(|e| FrbError {
            code: 0x1FF,
            message: e.to_string(),
        })
}

/// 请求便捷封装：锁定单会话 → request → 剥 status（Session 已剥）。
async fn request(cmd: u8, payload: Vec<u8>, kind: RequestKind) -> Result<Vec<u8>, FrbError> {
    let mut guard = client().lock().await;
    let Some(sess) = guard.as_mut() else {
        return Err(FrbError {
            code: 0x102,
            message: "not connected".into(),
        });
    };
    sess.request(cmd, &payload, kind).await.map_err(map_err)
}

// ---- 连接 ----

pub async fn connect(addr: String) -> Result<(), FrbError> {
    on_tokio(async move {
        // A DFU reboot/unplug can leave the previous Session holding the
        // WinUSB interface. Drop it before opening the new transport,
        // otherwise reconnect fails with "claim interface ... error 5" until
        // the whole host application is restarted.
        crate::watch::stop()?;
        EXT_STATUS.store(0, Ordering::Relaxed);
        {
            let mut old = client().lock().await;
            *old = None;
        }
        CONNECTED.store(false, Ordering::SeqCst);

        let transport = if addr.eq_ignore_ascii_case("usb") || addr.eq_ignore_ascii_case("usb:auto") || addr.starts_with("usb:") {
            let serial = addr
                .strip_prefix("usb:")
                .filter(|s| !s.is_empty() && !s.eq_ignore_ascii_case("auto"))
                .map(str::to_string);
            AnyTransport::Usb(UsbTransport::open(serial.as_deref()).map_err(|e| FrbError {
                code: 0x101,
                message: format!("USB: {e}"),
            })?)
        } else {
            AnyTransport::Tcp(TcpTransport::connect(&addr).await.map_err(|e| FrbError {
                code: 0x101,
                message: format!("connect {addr}: {e}"),
            })?)
        };
        let mut guard = client().lock().await;
        *guard = Some(Session::new(transport));
        CONNECTED.store(true, Ordering::SeqCst);
        // 握手：版本不符即拒绝（协议规则）
        let body = {
            let Some(sess) = guard.as_mut() else {
                *guard = None;
                CONNECTED.store(false, Ordering::SeqCst);
                return Err(FrbError {
                    code: 0x1FF,
                    message: "internal: session missing".into(),
                });
            };
            sess.request(cmd::PROTO_INFO, &[], RequestKind::Read)
                .await
                .map_err(map_err)?
        };
        EXT_STATUS.store(0, Ordering::Relaxed);
        if body.is_empty() || body[0] != 1 {
            *guard = None;
            CONNECTED.store(false, Ordering::SeqCst);
            return Err(FrbError {
                code: 0x1FF,
                message: "proto major mismatch".into(),
            });
        }
        Ok(())
    })
    .await?
}

pub async fn disconnect() -> Result<(), FrbError> {
    on_tokio(async move {
        // 先隐式停止采样任务，避免断连后野任务继续打请求。
        crate::watch::stop()?;
        EXT_STATUS.store(0, Ordering::Relaxed);
        *client().lock().await = None;
        CONNECTED.store(false, Ordering::SeqCst);
        Ok(())
    })
    .await?
}

pub fn is_connected() -> bool {
    CONNECTED.load(Ordering::SeqCst)
}

/// 解析 PROTO_INFO 应答体：major u8 | minor u8 | caps u32 | name_len u8 | name。
/// 头部长度或 name 越界均返回本地 `0x1FF`，绝不 panic。
fn parse_proto_info_body(body: &[u8]) -> Result<(u8, u8, u32, String), FrbError> {
    if body.len() < 7 {
        return Err(FrbError {
            code: 0x1FF,
            message: "short PROTO_INFO".into(),
        });
    }
    let caps = u32::from_le_bytes(body[2..6].try_into().unwrap());
    let n = body[6] as usize;
    let end = 7usize.checked_add(n).ok_or_else(|| FrbError {
        code: 0x1FF,
        message: "short PROTO_INFO name".into(),
    })?;
    if end > body.len() {
        return Err(FrbError {
            code: 0x1FF,
            message: "short PROTO_INFO name".into(),
        });
    }
    let name = String::from_utf8_lossy(&body[7..end]).into_owned();
    Ok((body[0], body[1], caps, name))
}

pub async fn proto_info() -> Result<(u8, u8, u32, String), FrbError> {
    on_tokio(async move {
        let body = request(cmd::PROTO_INFO, vec![], RequestKind::Read).await?;
        parse_proto_info_body(&body)
    })
    .await?
}

// ---- 参数 ----

pub async fn param_meta_count() -> Result<u16, FrbError> {
    on_tokio(async move {
        let body = request(cmd::PARAM_META_COUNT, vec![], RequestKind::Read).await?;
        if body.len() < 2 {
            return Err(FrbError {
                code: 0x1FF,
                message: "short META_COUNT".into(),
            });
        }
        Ok(u16::from_le_bytes([body[0], body[1]]))
    })
    .await?
}

#[derive(Debug, Clone)]
pub struct ParamMetaDto {
    pub index: u16,
    pub name: String,
    pub ty: u8,
    pub apply: u8,
    pub unit: String,
    pub min: f32,
    pub max: f32,
}

pub async fn param_meta_get(index: u16) -> Result<ParamMetaDto, FrbError> {
    on_tokio(async move {
        let body = request(
            cmd::PARAM_META_GET,
            index.to_le_bytes().to_vec(),
            RequestKind::Read,
        )
        .await?;
        let m: ParamMeta = decode_meta_resp(&body).map_err(|_| FrbError {
            code: 0x1FF,
            message: "bad META resp".into(),
        })?;
        Ok(ParamMetaDto {
            index: m.index,
            name: m.name,
            ty: m.ty.to_u8(),
            apply: m.apply.to_u8(),
            unit: m.unit,
            min: m.min,
            max: m.max,
        })
    })
    .await?
}

#[derive(Debug, Clone)]
pub struct ParamValueDto {
    pub ty: u8,
    pub raw: u32,
}

pub async fn param_read(name: String) -> Result<ParamValueDto, FrbError> {
    on_tokio(async move {
        let payload = encode_name(&name).map_err(|_| FrbError {
            code: 0x1FF,
            message: "name too long".into(),
        })?;
        let body = request(cmd::PARAM_READ, payload, RequestKind::Read).await?;
        let (ty, v) = decode_value(&body).map_err(|_| FrbError {
            code: 0x1FF,
            message: "bad VALUE resp".into(),
        })?;
        Ok(ParamValueDto {
            ty: ty.to_u8(),
            raw: v.raw,
        })
    })
    .await?
}

pub async fn param_write(name: String, ty: u8, raw: u32) -> Result<(), FrbError> {
    on_tokio(async move {
        let mut payload = encode_name(&name).map_err(|_| FrbError {
            code: 0x1FF,
            message: "name too long".into(),
        })?;
        let ty = ParamType::from_u8(ty).ok_or_else(|| FrbError {
            code: 0x1FF,
            message: "bad type".into(),
        })?;
        payload.extend_from_slice(&encode_value(ParamValue { raw }, ty));
        request(cmd::PARAM_WRITE, payload, RequestKind::Write).await?;
        Ok(())
    })
    .await?
}

pub async fn param_commit() -> Result<(), FrbError> {
    on_tokio(async move {
        request(cmd::PARAM_COMMIT, vec![], RequestKind::Write).await?;
        Ok(())
    })
    .await?
}

/// 将已编码名字按 `MP_MAX_PAYLOAD (512)` 上限切分成分片请求体。
///
/// 每片形如 `count u8 | [name_len u8 | name]×count`，且长度不超过上限；
/// 名字总数不受单帧 `count` 限制（超过 255 时另起一片）。空输入返回空表。
fn pack_reset_payloads(encoded: &[Vec<u8>]) -> Vec<Vec<u8>> {
    const MAX: usize = gui_core::proto::MAX_PAYLOAD;
    let mut out: Vec<Vec<u8>> = Vec::new();
    let mut entries: Vec<u8> = Vec::new();
    let mut count: u8 = 0;
    for entry in encoded {
        let full = !entries.is_empty() && 1 + entries.len() + entry.len() > MAX;
        if full || count == u8::MAX {
            let mut payload = Vec::with_capacity(1 + entries.len());
            payload.push(count);
            payload.extend_from_slice(&entries);
            out.push(payload);
            entries.clear();
            count = 0;
        }
        entries.extend_from_slice(entry);
        count += 1;
    }
    if count > 0 {
        let mut payload = Vec::with_capacity(1 + entries.len());
        payload.push(count);
        payload.extend_from_slice(&entries);
        out.push(payload);
    }
    out
}

/// v1.3：把指定参数恢复为出厂默认值（独立命令字 `PARAM_RESET`）。
/// 空 `names` = 全部参数恢复出厂（`count=0`）。
/// 运行中或故障锁存 → `LOCKED (0x04)`；名单含未知名 → `BAD_PARAM (0x02)`。
///
/// 单帧请求体上限为 `MP_MAX_PAYLOAD (512)`；名单整体超出时**自动按帧分片**逐条下发，
/// 避免旧的「整份编码 → BadPayload → 0x1FF」缺陷。名字编码失败（>255 字节）仍属
/// 内部错误，返回 `0x1FF`。
pub async fn param_reset_factory(names: Vec<String>) -> Result<(), FrbError> {
    on_tokio(async move {
        // 先整体编码：名字超过 255 字节属主机侧编码错误，发送前即拒绝（0x1FF）。
        let mut encoded: Vec<Vec<u8>> = Vec::with_capacity(names.len());
        for name in &names {
            encoded.push(encode_name(name).map_err(|_| FrbError {
                code: 0x1FF,
                message: "name too long".into(),
            })?);
        }
        // 空名单 = 全部参数恢复出厂（空 payload 与 count=0 等价）。
        if encoded.is_empty() {
            request(cmd::PARAM_RESET, vec![0], RequestKind::Write).await?;
            return Ok(());
        }
        for payload in pack_reset_payloads(&encoded) {
            request(cmd::PARAM_RESET, payload, RequestKind::Write).await?;
        }
        Ok(())
    })
    .await?
}

// ---- 状态 / 控制 / 故障 ----

#[derive(Debug, Clone)]
pub struct StatusDto {
    pub fault_flags: u32,
    pub motor_running: bool,
    pub motor_state: u8,
    pub freq_hz: f32,
    pub mod_pct: f32,
    pub i_u: f32,
    pub i_v: f32,
    pub i_w: f32,
    pub vbus: f32,
    pub ntc_temp: f32,
    pub enc_rotor_deg: f32,
    pub enc_output_deg: f32,
    pub ntc1_temp: Option<f32>,
    pub i_d: Option<f32>,
    pub i_q: Option<f32>,
    pub speed_rad_s: Option<f32>,
    pub torque_nm: Option<f32>,
    pub pos_rad: Option<f32>,
}

fn f32_at(b: &[u8], o: usize) -> f32 {
    f32::from_le_bytes(b[o..o + 4].try_into().unwrap())
}

fn parse_status(b: &[u8]) -> Result<StatusDto, FrbError> {
    if b.len() < 42 {
        return Err(FrbError {
            code: 0x1FF,
            message: "short STATUS".into(),
        });
    }
    Ok(StatusDto {
        fault_flags: u32::from_le_bytes(b[0..4].try_into().unwrap()),
        motor_running: b[4] != 0,
        motor_state: b[5],
        freq_hz: f32_at(b, 6),
        mod_pct: f32_at(b, 10),
        i_u: f32_at(b, 14),
        i_v: f32_at(b, 18),
        i_w: f32_at(b, 22),
        vbus: f32_at(b, 26),
        ntc_temp: f32_at(b, 30),
        enc_rotor_deg: f32_at(b, 34),
        enc_output_deg: f32_at(b, 38),
        ntc1_temp: (b.len() >= 66).then(|| f32_at(b, 42)),
        i_d: (b.len() >= 66).then(|| f32_at(b, 46)),
        i_q: (b.len() >= 66).then(|| f32_at(b, 50)),
        speed_rad_s: (b.len() >= 66).then(|| f32_at(b, 54)),
        torque_nm: (b.len() >= 66).then(|| f32_at(b, 58)),
        pos_rad: (b.len() >= 66).then(|| f32_at(b, 62)),
    })
}

/// 单次状态采样：优先 STATUS_EXT（含 NTC1 / dq / motion），旧固件自动回退
/// 到 STATUS_GET。探测结果缓存在 [EXT_STATUS]，避免每拍多发一次失败请求。
pub(crate) async fn status_sample() -> Result<StatusDto, FrbError> {
    if EXT_STATUS.load(Ordering::Relaxed) != 2 {
        match request(cmd::STATUS_EXT, vec![], RequestKind::Read).await {
            Ok(body) => {
                EXT_STATUS.store(1, Ordering::Relaxed);
                return parse_status(&body);
            }
            Err(e) if e.code == 1 || e.code == 5 => {
                EXT_STATUS.store(2, Ordering::Relaxed);
            }
            Err(e) => return Err(e),
        }
    }
    let b = request(cmd::STATUS_GET, vec![], RequestKind::Read).await?;
    parse_status(&b)
}

/// Subscribe once to the firmware's 1 kHz telemetry stream. The stream is
/// read opportunistically while status requests are in flight; this keeps the
/// single-session request/response path unchanged.
pub(crate) async fn subscribe_stream() -> Result<(), FrbError> {
    let mut payload = Vec::with_capacity(4);
    payload.extend_from_slice(&1000u16.to_le_bytes());
    payload.extend_from_slice(&7u16.to_le_bytes());
    request(cmd::STREAM_SUB, payload, RequestKind::Read).await?;
    Ok(())
}

pub(crate) async fn unsubscribe_stream() {
    let mut guard = client().lock().await;
    // A delayed stop must not cancel a newly started watch. Check under the request lock.
    if !crate::watch::is_active() {
        if let Some(session) = guard.as_mut() {
            let _ = session.request(cmd::STREAM_UNSUB, &[], RequestKind::Read).await;
        }
    }
}

/// Decode each batch once. The cursor belongs to one watch/subscription, not the connection.
fn decode_stream(
    base: &StatusDto,
    frames: Vec<gui_core::codec::Frame>,
    last_index: &mut Option<u32>,
) -> Vec<StatusDto> {
    let mut samples = Vec::new();
    for frame in frames {
        if frame.cmd != cmd::STREAM_DATA {
            continue;
        }
        let Some(start) = gui_core::proto::stream_header(frame.seq, &frame.payload) else {
            continue;
        };
        for (i, b) in frame.payload[8..].chunks_exact(72).enumerate() {
            let index = start.wrapping_add(i as u32);
            if let Some(last) = *last_index {
                if !matches!(index.wrapping_sub(last), 1..=0x7fff_ffff) {
                    continue;
                }
            }
            *last_index = Some(index);
            samples.push(StatusDto {
                fault_flags: u32::from_le_bytes(b[64..68].try_into().unwrap()),
                i_u: f32_at(b, 4),
                i_v: f32_at(b, 8),
                i_w: f32_at(b, 12),
                vbus: f32_at(b, 16),
                ntc_temp: f32_at(b, 20),
                ntc1_temp: Some(f32_at(b, 24)),
                enc_rotor_deg: f32_at(b, 36),
                enc_output_deg: f32_at(b, 40),
                i_d: Some(f32_at(b, 44)),
                i_q: Some(f32_at(b, 48)),
                speed_rad_s: Some(f32_at(b, 52)),
                torque_nm: Some(f32_at(b, 56)),
                pos_rad: Some(f32_at(b, 60)),
                ..base.clone()
            });
        }
    }
    if let Some(latest) = samples.last_mut() {
        // UI 使用最后一项显示当前故障，不允许旧批次清掉 STATUS 刚返回的保护位。
        latest.fault_flags = base.fault_flags;
    }
    samples
}

pub(crate) async fn stream_batch(base: &StatusDto, last_index: &mut Option<u32>) -> Vec<StatusDto> {
    let events = {
        let mut guard = client().lock().await;
        let Some(session) = guard.as_mut() else { return Vec::new() };
        session.drain_events()
    };
    decode_stream(base, events, last_index)
}

#[cfg(test)]
mod stream_tests {
    use super::*;
    use gui_core::codec::Frame;

    fn batch(start: u32, count: u8) -> Frame {
        let mut payload = vec![0; 8 + 72 * count as usize];
        payload[..4].copy_from_slice(&start.to_le_bytes());
        payload[4] = count;
        payload[6] = 72;
        for (i, b) in payload[8..].chunks_exact_mut(72).enumerate() {
            b[60..64].copy_from_slice(&(i as f32 + 1.0).to_le_bytes());
        }
        Frame { ver: 1, cmd: cmd::STREAM_DATA, seq: start as u8, payload }
    }

    #[test]
    fn all_samples_once_even_across_wrap_and_no_stale_replay() {
        let mut base = parse_status(&[0; 66]).unwrap();
        base.fault_flags = 0x200;
        let mut cursor = None;
        let frames = vec![batch(u32::MAX - 4, 7), batch(1, 2)];
        let samples = decode_stream(&base, frames, &mut cursor);
        assert_eq!(samples.len(), 8);
        assert_eq!(samples[6].pos_rad, Some(7.0));
        assert_eq!(samples.last().unwrap().pos_rad, Some(2.0));
        assert_eq!(samples.last().unwrap().fault_flags, 0x200);
        assert_eq!(cursor, Some(2));
        assert!(decode_stream(&base, vec![], &mut cursor).is_empty());
        assert!(decode_stream(&base, vec![batch(0, 3)], &mut cursor).is_empty());
        assert_eq!(decode_stream(&base, vec![batch(0, 1)], &mut None).len(), 1);
    }

    #[test]
    fn malformed_batches_do_not_advance_cursor() {
        let base = parse_status(&[0; 42]).unwrap();
        let mut cursor = None;
        let mut short = batch(0, 2);
        short.payload.pop();
        let mut bad_seq = batch(1, 1);
        bad_seq.seq = 0;
        let frames = vec![short, batch(0, 0), batch(0, 8), bad_seq];
        assert!(decode_stream(&base, frames, &mut cursor).is_empty());
        assert_eq!(cursor, None);
    }
}

pub async fn status_get() -> Result<StatusDto, FrbError> {
    on_tokio(status_sample()).await?
}

/// 一批状态样本：`samples` 保序，`seq` 每批递增。
#[derive(Debug, Clone)]
pub struct StatusBatchDto {
    pub samples: Vec<StatusDto>,
    pub seq: u64,
}

/// 启动 1 kHz 状态采样任务（`rate_hz` 钳位 1..=5000），
/// 有遥测时按设备批次推送，断流或旧固件回退到逐次状态采样。
/// 重复调用 = 停旧启新；断连或连续失败 3 次自动停并结束流。
pub fn start_status_watch(
    rate_hz: u32,
    sink: crate::frb_generated::StreamSink<StatusBatchDto>,
) -> Result<(), FrbError> {
    crate::watch::start_with(rate_hz, move |batch| sink.add(batch).is_ok())
}

/// 停止状态采样任务（幂等）；`disconnect()` 亦隐式调用。
pub fn stop_status_watch() -> Result<(), FrbError> {
    crate::watch::stop()?;
    runtime().spawn(unsubscribe_stream());
    Ok(())
}

async fn ctrl_op(opcode: u8, value: f32) -> Result<(), FrbError> {
    let mut payload = vec![opcode];
    payload.extend_from_slice(&value.to_le_bytes());
    request(cmd::CTRL_CMD, payload, RequestKind::Write).await?;
    Ok(())
}

pub async fn ctrl_start() -> Result<(), FrbError> {
    on_tokio(ctrl_op(ctrl::START, 0.0)).await?
}
pub async fn ctrl_stop() -> Result<(), FrbError> {
    on_tokio(ctrl_op(ctrl::STOP, 0.0)).await?
}
pub async fn ctrl_set_freq(freq_hz: f32) -> Result<(), FrbError> {
    on_tokio(ctrl_op(ctrl::SET_FREQ, freq_hz)).await?
}
pub async fn ctrl_set_mod(mod_pct: f32) -> Result<(), FrbError> {
    on_tokio(ctrl_op(ctrl::SET_MOD, mod_pct)).await?
}

/// v1.1：把当前出轴角设为零点（停机窗口联锁；运行中/故障锁存 → `LOCKED`）。
pub async fn ctrl_set_output_zero_now() -> Result<(), FrbError> {
    on_tokio(ctrl_op(ctrl::SET_OUTPUT_ZERO_NOW, 0.0)).await?
}

/// v1.1：把指定角度（度）设为出轴零点（非法非有限值 → `RANGE_ERR`）。
pub async fn ctrl_set_output_zero_abs(deg: f32) -> Result<(), FrbError> {
    on_tokio(ctrl_op(ctrl::SET_OUTPUT_ZERO_ABS, deg)).await?
}

/// v1.1：设置控制模式（1=力矩 / 2=速度 / 3=角度；非法 → `BAD_CMD`）。
/// `value` 以 f32 位型低字节承载 u8 模式。
pub async fn ctrl_set_mode(mode: u8) -> Result<(), FrbError> {
    on_tokio(ctrl_op(ctrl::SET_MODE, f32::from_bits(mode as u32))).await?
}

/// v1.2：设置力矩设定（N·m；负值允许；非有限值 → `RANGE_ERR`；运行中 → `LOCKED`）。
pub async fn ctrl_set_torque(nm: f32) -> Result<(), FrbError> {
    on_tokio(ctrl_op(ctrl::SET_TORQUE, nm)).await?
}

/// v1.2：设置转速设定（rpm；负值允许；`|value| > 20000` → `RANGE_ERR`；运行中 → `LOCKED`）。
pub async fn ctrl_set_speed(rpm: f32) -> Result<(), FrbError> {
    on_tokio(ctrl_op(ctrl::SET_SPEED, rpm)).await?
}

/// v1.2：设置角度设定（°；负值允许；非有限值 → `RANGE_ERR`；运行中 → `LOCKED`）。
pub async fn ctrl_set_angle(deg: f32) -> Result<(), FrbError> {
    on_tokio(ctrl_op(ctrl::SET_ANGLE, deg)).await?
}

/// v1.8：位置扩展命令。
/// op: 1=单圈绝对, 2=多圈绝对, 3=多圈相对, 4=力位混控, 5=力位限幅。
/// values 按 op 依次为 deg / (deg, vel_ff, torque_ff) / (deg, vel_limit, torque_ff, iq_limit)。
/// v1.10 self-tuning control/status.
///
/// `op`: 0=status, 1=start, 2=abort, 3=apply, 4=save, 5=clear.
/// `kind`: 0=encoder, 1=current RL, 2=inertia, 3=cogging, 4=friction.
pub async fn tune_control(op: u8, kind: u8, args: Vec<f32>) -> Result<TuneStatusDto, FrbError> {
    let mut payload = Vec::with_capacity(2 + args.len() * 4);
    payload.push(op);
    payload.push(kind);
    for v in args {
        payload.extend_from_slice(&v.to_le_bytes());
    }
    let b = on_tokio(request(cmd::TUNE_CTRL, payload, RequestKind::Write)).await??;
    // Session::wait_response strips the leading status byte, so the body is
    // kind | flags | failure | progress | elapsed | f[8] | u[4] = 59 bytes.
    if b.len() < 59 {
        return Err(FrbError { code: 0x1FF, message: format!("short TUNE status {}", b.len()) });
    }
    let f32_at = |o: usize| f32::from_le_bytes(b[o..o + 4].try_into().unwrap());
    let u32_at = |o: usize| u32::from_le_bytes(b[o..o + 4].try_into().unwrap());
    Ok(TuneStatusDto {
        kind: b[0],
        flags: b[1],
        failure: b[2],
        progress: f32_at(3),
        elapsed_ms: u32_at(7),
        f0: f32_at(11), f1: f32_at(15), f2: f32_at(19), f3: f32_at(23),
        f4: f32_at(27), f5: f32_at(31), f6: f32_at(35), f7: f32_at(39),
        u0: u32_at(43), u1: u32_at(47), u2: u32_at(51), u3: u32_at(55),
    })
}

pub async fn motion_ex(op: u8, values: Vec<f32>) -> Result<(), FrbError> {
    let mut payload = Vec::with_capacity(1 + values.len() * 4);
    payload.push(op);
    for v in values {
        payload.extend_from_slice(&v.to_le_bytes());
    }
    on_tokio(request(cmd::MOTION_EX, payload, RequestKind::Write)).await??;
    Ok(())
}

/// v1.9: set the next boot active slot (0=A, 1=B). Requires FOC OFF.
pub async fn boot_set_active(slot: u8) -> Result<(), FrbError> {
    on_tokio(request(cmd::BOOT_CTRL, vec![0x01, slot], RequestKind::Write)).await??;
    Ok(())
}

/// v1.9: ask the application to hot-reset into DFU with an explicit target
/// slot. The response may be lost because the device resets immediately.
pub async fn boot_enter_dfu_target(slot: u8) -> Result<(), FrbError> {
    on_tokio(request(cmd::BOOT_CTRL, vec![0x02, slot], RequestKind::Write)).await??;
    Ok(())
}

/// v1.9: hot-reboot the application. The response may be lost.
pub async fn boot_reboot() -> Result<(), FrbError> {
    on_tokio(request(cmd::BOOT_CTRL, vec![0x03], RequestKind::Write)).await??;
    Ok(())
}

/// v1.6: request the application to hot-reset into the DFU bootloader.
/// The device may reset before answering, so callers should treat a timeout
/// after the command as "reset likely happened", not as a hard failure.
pub async fn ctrl_enter_dfu() -> Result<(), FrbError> {
    on_tokio(ctrl_op(ctrl::ENTER_DFU, 0.0)).await?
}

pub async fn fault_get() -> Result<(u32, u32), FrbError> {
    on_tokio(async move {
        let b = request(cmd::FAULT_GET, vec![], RequestKind::Read).await?;
        if b.len() < 8 {
            return Err(FrbError {
                code: 0x1FF,
                message: "short FAULT".into(),
            });
        }
        Ok((
            u32::from_le_bytes(b[0..4].try_into().unwrap()),
            u32::from_le_bytes(b[4..8].try_into().unwrap()),
        ))
    })
    .await?
}

pub async fn fault_clear() -> Result<(), FrbError> {
    on_tokio(async move {
        request(cmd::FAULT_CLEAR, vec![], RequestKind::Write).await?;
        Ok(())
    })
    .await?
}

#[derive(Debug, Clone)]
pub struct StatsDto {
    pub crc_errors: u64,
    pub resyncs: u64,
    pub attempts: u64,
    pub reconnects: u64,
}

pub async fn stats_get() -> Result<StatsDto, FrbError> {
    on_tokio(async move {
        let mut guard = client().lock().await;
        let Some(sess) = guard.as_mut() else {
            return Ok(StatsDto {
                crc_errors: 0,
                resyncs: 0,
                attempts: 0,
                reconnects: RECONNECTS.load(Ordering::SeqCst),
            });
        };
        let s = sess.stats();
        Ok(StatsDto {
            crc_errors: s.crc_errors,
            resyncs: s.resyncs,
            attempts: s.attempts,
            reconnects: RECONNECTS.load(Ordering::SeqCst),
        })
    })
    .await?
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parse_proto_info_body_accepts_valid() {
        let mut body = vec![1u8, 0];
        body.extend_from_slice(&0x0000_0003u32.to_le_bytes());
        body.push(7);
        body.extend_from_slice(b"gui-sim");
        let (major, minor, caps, name) = parse_proto_info_body(&body).unwrap();
        assert_eq!(major, 1);
        assert_eq!(minor, 0);
        assert_eq!(caps, 0x0000_0003);
        assert_eq!(name, "gui-sim");
    }

    #[test]
    fn parse_proto_info_body_accepts_empty_name() {
        let mut body = vec![1u8, 0];
        body.extend_from_slice(&0x0000_0003u32.to_le_bytes());
        body.push(0);
        let (major, minor, caps, name) = parse_proto_info_body(&body).unwrap();
        assert_eq!((major, minor, caps), (1, 0, 0x0000_0003));
        assert!(name.is_empty());
    }

    #[test]
    fn parse_proto_info_body_rejects_truncated_header() {
        let err = parse_proto_info_body(&[1, 0, 3]).unwrap_err();
        assert_eq!(err.code, 0x1FF);
        assert_eq!(err.message, "short PROTO_INFO");
    }

    #[test]
    fn parse_proto_info_body_rejects_name_len_overrun() {
        // 头部合法但 name_len 声称 9 字节、实际仅 3 字节：旧实现会 panic。
        let mut body = vec![1u8, 0];
        body.extend_from_slice(&0x0000_0003u32.to_le_bytes());
        body.push(9);
        body.extend_from_slice(b"gui");
        let err = parse_proto_info_body(&body).unwrap_err();
        assert_eq!(err.code, 0x1FF);
        assert_eq!(err.message, "short PROTO_INFO name");
    }

    /// 驱动页「恢复出厂」名单（与 `motor_drive_zone.dart::configResetNames` 对齐）。
    const DRIVER_PAGE_RESET: &[&str] = &[
        "hardware.inverter.pwm_freq_hz",
        "hardware.inverter.deadtime_ns",
        "hardware.adc.sample_cycle",
        "hardware.adc.trigger_delay_ns",
        "motor.pole_pairs",
        "motor.rs_ohm",
        "motor.ls_h",
        "motor.ke_vs_per_rad",
        "motor.kt_nm_per_a",
        "motor.i_rated_a",
        "motor.rpm_max",
        "hardware.current_sense.shunt_ohm",
        "hardware.current_sense.amp_gain",
        "hardware.current_sense.bias_v",
        "hardware.vbus_sense.divider_high_ohm",
        "hardware.vbus_sense.divider_low_ohm",
        "motor.encoder.resolution_bits",
        "motor.encoder.rotor_ring_teeth",
        "motor.encoder.rotor_pinion_teeth",
        "motor.encoder.output_pinion_teeth",
    ];

    #[test]
    fn pack_reset_payloads_keeps_small_list_in_one_frame() {
        let encoded = vec![encode_name("motor.pole_pairs").unwrap()];
        let packs = pack_reset_payloads(&encoded);
        assert_eq!(packs.len(), 1);
        assert_eq!(packs[0][0], 1);
    }

    #[test]
    fn pack_reset_payloads_splits_driver_page_list_within_limit() {
        let encoded: Vec<Vec<u8>> =
            DRIVER_PAGE_RESET.iter().map(|n| encode_name(n).unwrap()).collect();
        let packs = pack_reset_payloads(&encoded);
        assert!(packs.len() >= 2, "驱动页名单编码后 >512B，须分片：{}", packs.len());
        let mut seen: Vec<String> = Vec::new();
        for p in &packs {
            assert!(p.len() <= gui_core::proto::MAX_PAYLOAD, "分片超限：{}", p.len());
            let count = p[0] as usize;
            let mut pos = 1;
            for _ in 0..count {
                seen.push(gui_core::params::decode_name(p, &mut pos).unwrap());
            }
            assert_eq!(pos, p.len(), "分片应恰好消费完");
        }
        assert_eq!(seen, DRIVER_PAGE_RESET.iter().map(|s| s.to_string()).collect::<Vec<_>>());
    }

    #[test]
    fn pack_reset_payloads_caps_count_at_u8_max() {
        let encoded = vec![encode_name("").unwrap(); 300];
        let packs = pack_reset_payloads(&encoded);
        assert_eq!(packs.len(), 2);
        assert_eq!(packs[0][0], 255);
        assert_eq!(packs[1][0], 45);
        assert!(packs.iter().all(|p| p.len() <= gui_core::proto::MAX_PAYLOAD));
    }
}
