//! Manual hardware diagnostic for the actual 1 kHz watch path.
use gui_frb::{api, watch};

#[tokio::test]
#[ignore]
async fn hardware_watch_probe() {
    api::connect("usb".to_string()).await.unwrap();
    let (tx, rx) = std::sync::mpsc::channel();
    watch::start_with(1000, move |batch| tx.send(batch).is_ok()).unwrap();
    std::thread::sleep(std::time::Duration::from_millis(800));
    watch::stop().unwrap();
    let mut last = None;
    while let Ok(b) = rx.try_recv() {
        last = Some(b);
    }
    let s = last.expect("no batch").samples.last().cloned().expect("empty batch");
    println!("ntc0={:.2} ntc1={:?} iq={:?} pos={:?}", s.ntc_temp, s.ntc1_temp, s.i_q, s.pos_rad);
    assert!(s.ntc1_temp.is_some(), "watch did not enrich ntc1");
    api::disconnect().await.unwrap();
}
