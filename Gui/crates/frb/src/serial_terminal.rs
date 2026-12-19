//! Raw serial terminal transport for the dedicated terminal page.
//!
//! This is deliberately independent from the binary USB-bulk motor session:
//! the G6618 exposes a CDC terminal on a COM port while the WinUSB bulk
//! interface carries the framed control protocol, so both can be open at once.

use crate::frb_generated::StreamSink;
use serialport::SerialPortType;
use std::io::{ErrorKind, Read, Write};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{self, RecvTimeoutError};
use std::sync::{Arc, Mutex};
use std::time::Duration;

#[derive(Debug, Clone)]
pub struct SerialPortDto {
    pub port_name: String,
    pub kind: String,
    pub detail: String,
    pub usb_vid: Option<u16>,
    pub usb_pid: Option<u16>,
    pub serial_number: Option<String>,
}

struct SerialControl {
    tx: mpsc::Sender<Vec<u8>>,
    stop: Arc<AtomicBool>,
}

static SERIAL: Mutex<Option<SerialControl>> = Mutex::new(None);

fn stop_locked() {
    if let Some(ctrl) = SERIAL.lock().unwrap().take() {
        ctrl.stop.store(true, Ordering::Relaxed);
        drop(ctrl.tx);
    }
}

pub fn list_serial_ports() -> Result<Vec<SerialPortDto>, String> {
    let ports = serialport::available_ports().map_err(|e| format!("serial enumerate: {e}"))?;
    let mut out = Vec::new();
    for p in ports {
        let (kind, detail, vid, pid, serial) = match &p.port_type {
            SerialPortType::UsbPort(u) => (
                "USB".to_string(),
                format!(
                    "{} {}",
                    u.manufacturer.as_deref().unwrap_or("USB serial"),
                    u.product.as_deref().unwrap_or("")
                )
                .trim()
                .to_string(),
                Some(u.vid),
                Some(u.pid),
                u.serial_number.clone(),
            ),
            SerialPortType::PciPort => ("PCI".to_string(), "PCI serial port".to_string(), None, None, None),
            SerialPortType::BluetoothPort => ("BT".to_string(), "Bluetooth serial port".to_string(), None, None, None),
            SerialPortType::Unknown => ("TTY".to_string(), "Serial port".to_string(), None, None, None),
        };
        out.push(SerialPortDto {
            port_name: p.port_name,
            kind,
            detail,
            usb_vid: vid,
            usb_pid: pid,
            serial_number: serial,
        });
    }
    out.sort_by(|a, b| a.port_name.cmp(&b.port_name));
    Ok(out)
}

pub fn open_serial(
    port_name: String,
    baud: u32,
    sink: StreamSink<Vec<u8>>,
) -> Result<(), String> {
    stop_locked();
    let mut port = serialport::new(&port_name, baud)
        .timeout(Duration::from_millis(25))
        .open()
        .map_err(|e| format!("open {port_name}: {e}"))?;
    let mut reader = port
        .try_clone()
        .map_err(|e| format!("clone {port_name}: {e}"))?;
    let _ = port.write_data_terminal_ready(true);
    let stop = Arc::new(AtomicBool::new(false));
    let (tx, rx) = mpsc::channel::<Vec<u8>>();
    let read_stop = stop.clone();
    std::thread::spawn(move || {
        let mut buf = [0u8; 4096];
        loop {
            if read_stop.load(Ordering::Relaxed) {
                break;
            }
            match reader.read(&mut buf) {
                Ok(0) => {}
                Ok(n) => {
                    if sink.add(buf[..n].to_vec()).is_err() {
                        break;
                    }
                }
                Err(e) if e.kind() == ErrorKind::TimedOut => {}
                Err(e) if e.kind() == ErrorKind::Interrupted => {}
                Err(_) => break,
            }
        }
    });
    let write_stop = stop.clone();
    std::thread::spawn(move || {
        while !write_stop.load(Ordering::Relaxed) {
            match rx.recv_timeout(Duration::from_millis(50)) {
                Ok(data) => {
                    if port.write_all(&data).is_err() || port.flush().is_err() {
                        break;
                    }
                }
                Err(RecvTimeoutError::Timeout) => {}
                Err(RecvTimeoutError::Disconnected) => break,
            }
        }
    });
    *SERIAL.lock().unwrap() = Some(SerialControl { tx, stop });
    Ok(())
}

pub fn write_serial(data: Vec<u8>) -> Result<(), String> {
    let guard = SERIAL.lock().unwrap();
    let Some(ctrl) = guard.as_ref() else {
        return Err("serial port is not open".to_string());
    };
    ctrl.tx
        .send(data)
        .map_err(|_| "serial writer stopped".to_string())
}

pub fn close_serial() {
    stop_locked();
}

pub fn serial_is_open() -> bool {
    SERIAL.lock().unwrap().is_some()
}
