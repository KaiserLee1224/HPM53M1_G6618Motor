//! WinUSB bulk transport for the G6618 vendor interface.
//!
//! The device exposes interface 0 as WinUSB bulk OUT `0x02` / IN `0x82`.
//! A reader thread owns the IN endpoint and forwards received byte chunks to
//! the async transport; a writer thread owns the OUT endpoint. Keeping the two
//! endpoint directions on separate OS threads is what lets the session perform
//! request/response transactions while the device may also emit telemetry.

use std::collections::VecDeque;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::Duration;

use gui_core::transport::{Transport, TransportError};
use nusb::transfer::{Bulk, Buffer, In, Out};
use nusb::{list_devices, MaybeFuture};

const VID: u16 = 0x34B7;
const PID: u16 = 0x6618;
const INTERFACE: u8 = 0;
const EP_OUT: u8 = 0x02;
const EP_IN: u8 = 0x82;
const READ_TIMEOUT: Duration = Duration::from_millis(250);
const WRITE_TIMEOUT: Duration = Duration::from_secs(1);

enum WriteCmd {
    Write(Vec<u8>, tokio::sync::oneshot::Sender<Result<(), String>>),
    Close,
}

pub struct UsbDeviceSummary {
    pub serial: String,
    pub product: String,
    pub manufacturer: String,
}

pub struct UsbTransport {
    write_tx: std::sync::mpsc::Sender<WriteCmd>,
    read_rx: tokio::sync::mpsc::UnboundedReceiver<Vec<u8>>,
    pending: VecDeque<u8>,
    stop: Arc<AtomicBool>,
    in_join: Option<std::thread::JoinHandle<()>>,
    out_join: Option<std::thread::JoinHandle<()>>,
}

impl UsbTransport {
    pub fn open(serial: Option<&str>) -> Result<Self, String> {
        let info = list_devices()
            .wait()
            .map_err(|e| format!("USB enumerate: {e}"))?
            .find(|d| {
                d.vendor_id() == VID
                    && d.product_id() == PID
                    && serial.is_none_or(|want| d.serial_number() == Some(want))
            })
            .ok_or_else(|| match serial {
                Some(s) => format!("USB device {VID:04X}:{PID:04X} serial {s} not found"),
                None => format!("USB device {VID:04X}:{PID:04X} not found"),
            })?;
        let device = info.open().wait().map_err(|e| format!("USB open: {e}"))?;
        let interface = device
            .claim_interface(INTERFACE)
            .wait()
            .map_err(|e| format!("USB claim interface 0: {e}"))?;

        let stop = Arc::new(AtomicBool::new(false));
        let (read_tx, read_rx) = tokio::sync::mpsc::unbounded_channel::<Vec<u8>>();
        let (write_tx, write_rx) = std::sync::mpsc::channel::<WriteCmd>();

        // IN reader thread: continuously drain bulk IN. A 250 ms timeout keeps
        // the thread responsive to shutdown when no telemetry is flowing.
        let in_interface = interface.clone();
        let read_stop = Arc::clone(&stop);
        let in_join = std::thread::Builder::new()
            .name("g6618-usb-in".into())
            .spawn(move || {
                let Ok(mut ep) = in_interface.endpoint::<Bulk, In>(EP_IN) else {
                    return;
                };
                while !read_stop.load(Ordering::Relaxed) {
                    let completion = ep.transfer_blocking(Buffer::new(1024), READ_TIMEOUT);
                    match completion.status {
                        Ok(()) => {
                            let n = completion.actual_len;
                            if n > 0 && read_tx.send(completion.buffer[..n].to_vec()).is_err() {
                                break;
                            }
                        }
                        Err(_) => {
                            if read_stop.load(Ordering::Relaxed) {
                                break;
                            }
                        }
                    }
                }
            })
            .map_err(|e| format!("spawn USB IN reader: {e}"))?;

        // OUT writer thread: request frames are serialized here.
        let out_interface = interface.clone();
        let out_join = std::thread::Builder::new()
            .name("g6618-usb-out".into())
            .spawn(move || {
                let Ok(mut ep) = out_interface.endpoint::<Bulk, Out>(EP_OUT) else {
                    return;
                };
                while let Ok(cmd) = write_rx.recv() {
                    match cmd {
                        WriteCmd::Write(bytes, ack) => {
                            let completion =
                                ep.transfer_blocking(Buffer::from(bytes), WRITE_TIMEOUT);
                            let result = completion
                                .status
                                .map_err(|e| format!("USB OUT transfer: {e}"));
                            let _ = ack.send(result);
                        }
                        WriteCmd::Close => break,
                    }
                }
            })
            .map_err(|e| format!("spawn USB OUT writer: {e}"))?;

        Ok(Self {
            write_tx,
            read_rx,
            pending: VecDeque::new(),
            stop,
            in_join: Some(in_join),
            out_join: Some(out_join),
        })
    }
}

impl Transport for UsbTransport {
    async fn write_all(&mut self, buf: &[u8]) -> Result<(), TransportError> {
        let (ack_tx, ack_rx) = tokio::sync::oneshot::channel();
        self.write_tx
            .send(WriteCmd::Write(buf.to_vec(), ack_tx))
            .map_err(|_| TransportError::Closed)?;
        match ack_rx.await {
            Ok(Ok(())) => Ok(()),
            Ok(Err(message)) => Err(TransportError::Io(std::io::Error::new(
                std::io::ErrorKind::Other,
                message,
            ))),
            Err(_) => Err(TransportError::Closed),
        }
    }

    async fn read_some(&mut self, buf: &mut [u8]) -> Result<usize, TransportError> {
        if buf.is_empty() {
            return Ok(0);
        }
        while self.pending.is_empty() {
            match self.read_rx.recv().await {
                Some(chunk) => self.pending.extend(chunk),
                None => return Err(TransportError::Closed),
            }
        }
        let n = buf.len().min(self.pending.len());
        for slot in &mut buf[..n] {
            *slot = self.pending.pop_front().unwrap_or(0);
        }
        Ok(n)
    }
}

pub fn list_usb_devices() -> Result<Vec<UsbDeviceSummary>, String> {
    let mut out = Vec::new();
    for info in list_devices().wait().map_err(|e| format!("USB enumerate: {e}"))? {
        if info.vendor_id() != VID || info.product_id() != PID {
            continue;
        }
        let serial = info.serial_number().unwrap_or("").to_string();
        let product = info.product_string().unwrap_or("G6618 Motor Drive").to_string();
        let manufacturer = info
            .get_manufacturer_string()
            .wait()
            .ok()
            .flatten()
            .unwrap_or_else(|| "Alliance HardwareGroup".to_string());
        out.push(UsbDeviceSummary { serial, product, manufacturer });
    }
    Ok(out)
}

impl Drop for UsbTransport {
    fn drop(&mut self) {
        // The interface clones live on the two OS threads. Joining them here
        // is what makes a manual disconnect immediately reconnectable: returning
        // from Drop with a detached reader still holding WinUSB causes the next
        // open to fail with claim-interface error 5 until the GUI restarts.
        self.stop.store(true, Ordering::Relaxed);
        let _ = self.write_tx.send(WriteCmd::Close);
        if let Some(handle) = self.out_join.take() {
            let _ = handle.join();
        }
        if let Some(handle) = self.in_join.take() {
            let _ = handle.join();
        }
    }
}
