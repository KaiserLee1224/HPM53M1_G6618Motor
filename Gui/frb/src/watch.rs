//! 1 kHz 状态采样 + 批量流内部实现。
//!
//! 本模块不参与 frb codegen（`rust_input` 仅声明 `crate::api`），
//! 以便用闭包作为批次出口进行可测试的采样；公开的 frb API 在 `crate::api`
//! 中以 [`crate::api::start_status_watch`] / [`crate::api::stop_status_watch`] 暴露。

use crate::api::{FrbError, StatusBatchDto};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};
use tokio::time::MissedTickBehavior;

const RATE_MIN: u32 = 1;
const RATE_MAX: u32 = 5000;
// 固件每 7 ms 发送一批；STATUS 仍驱动读泵。健康时降低轮询，断流时恢复原频率。
const STREAM_POLL: Duration = Duration::from_millis(4);
const STREAM_TIMEOUT: Duration = Duration::from_millis(25);
const MAX_CONSECUTIVE_FAILURES: u32 = 3;

struct WatchHandle {
    generation: u64,
    task: tokio::task::JoinHandle<()>,
}

/// Windows 上 tokio 定时器受系统计时器粒度（默认约 15.6 ms）约束，
/// 无法达到 1 kHz；一次性把进程计时器精度提升到 1 ms。
#[cfg(windows)]
fn ensure_high_resolution_timer() {
    use std::sync::Once;
    #[link(name = "winmm")]
    extern "system" {
        fn timeBeginPeriod(period: u32) -> u32;
    }
    static ONCE: Once = Once::new();
    ONCE.call_once(|| unsafe {
        let _ = timeBeginPeriod(1);
    });
}

#[cfg(not(windows))]
fn ensure_high_resolution_timer() {}

fn slot() -> &'static Mutex<Option<WatchHandle>> {
    static SLOT: OnceLock<Mutex<Option<WatchHandle>>> = OnceLock::new();
    SLOT.get_or_init(|| Mutex::new(None))
}

static GENERATION: AtomicU64 = AtomicU64::new(0);

fn lock_slot() -> std::sync::MutexGuard<'static, Option<WatchHandle>> {
    slot().lock().unwrap_or_else(|poisoned| poisoned.into_inner())
}

/// 采样频率钳位到 `1..=5000` Hz。
pub fn clamp_rate(rate_hz: u32) -> u32 {
    rate_hz.clamp(RATE_MIN, RATE_MAX)
}

/// 采样任务是否存活（测试与内部使用）。
pub fn is_active() -> bool {
    lock_slot().is_some()
}

/// 启动采样任务；重复调用 = 停旧启新。
///
/// `emit` 返回 `false` 表示下游已关闭，采样任务自行结束。
pub fn start_with<F>(rate_hz: u32, emit: F) -> Result<(), FrbError>
where
    F: Fn(StatusBatchDto) -> bool + Send + 'static,
{
    ensure_high_resolution_timer();
    let rate_hz = clamp_rate(rate_hz);
    let mut guard = lock_slot();
    if let Some(old) = guard.take() {
        old.task.abort();
    }
    let generation = GENERATION.fetch_add(1, Ordering::SeqCst);
    let task = crate::api::runtime().spawn(run_watch(rate_hz, generation, emit));
    *guard = Some(WatchHandle { generation, task });
    Ok(())
}

/// 停止采样任务（幂等）。
pub fn stop() -> Result<(), FrbError> {
    let mut guard = lock_slot();
    if let Some(old) = guard.take() {
        old.task.abort();
    }
    Ok(())
}

/// 仅当当前句柄仍属于 `generation` 时清除（避免旧任务清掉新任务）。
fn clear_if_current(generation: u64) {
    let mut guard = lock_slot();
    if guard.as_ref().map(|h| h.generation) == Some(generation) {
        *guard = None;
    }
}

async fn run_watch<F>(rate_hz: u32, generation: u64, emit: F)
where
    F: Fn(StatusBatchDto) -> bool + Send + 'static,
{
    let period = Duration::from_secs_f64(1.0 / f64::from(rate_hz));
    let mut interval = tokio::time::interval(period);
    interval.set_missed_tick_behavior(MissedTickBehavior::Skip);

    let mut seq: u64 = 0;
    let mut consecutive_failures: u32 = 0;
    let want_stream = rate_hz == 1000;
    let mut subscribed = want_stream && crate::api::subscribe_stream().await.is_ok();
    let mut last_index = None;
    let mut last_batch = None;
    let mut last_state = None;
    let mut last_resub = Instant::now();
    let mut resub_attempts = 0u32;
    let mut polling_stream = false;

    loop {
        interval.tick().await;
        match crate::api::status_sample().await {
            Ok(base) => {
                consecutive_failures = 0;
                let mut samples = if subscribed {
                    crate::api::stream_batch(&base, &mut last_index).await
                } else {
                    Vec::new()
                };
                let now = Instant::now();
                if !samples.is_empty() {
                    last_batch = Some(now);
                    last_resub = now;
                    resub_attempts = 0;
                }
                let healthy = last_batch.is_some_and(|t| now.duration_since(t) < STREAM_TIMEOUT);
                if healthy != polling_stream {
                    polling_stream = healthy;
                    let step = if healthy { STREAM_POLL } else { period };
                    interval = tokio::time::interval_at(tokio::time::Instant::now() + step, step);
                    interval.set_missed_tick_behavior(MissedTickBehavior::Skip);
                }
                let state = (base.motor_running, base.motor_state, base.fault_flags);
                if samples.is_empty() {
                    if healthy && last_state == Some(state) {
                        continue; // 两批之间不重放上批数据；停机、故障变化立即推送
                    }
                    samples.push(base);
                }
                last_state = Some(state);
                let batch = StatusBatchDto { samples, seq };
                seq = seq.wrapping_add(1);
                if !emit(batch) {
                    break;
                }
                if want_stream && !healthy && resub_attempts < 8
                    && last_resub.elapsed() >= Duration::from_millis(500)
                {
                    subscribed = crate::api::subscribe_stream().await.is_ok();
                    if subscribed {
                        last_index = None;
                    }
                    last_resub = Instant::now();
                    resub_attempts += 1;
                }
            }
            Err(_) => {
                consecutive_failures += 1;
                if consecutive_failures >= MAX_CONSECUTIVE_FAILURES {
                    break;
                }
            }
        }
    }

    clear_if_current(generation);
}
