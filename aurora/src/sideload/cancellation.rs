//! Cooperative cancellation for long-running sideload operations.
//!
//! The GUI requests cancellation by creating a small marker file. The CLI
//! watches that file and calls `request_cancel`; upload and install loops then
//! unwind normally so device-side staging directories can be removed.

use std::sync::atomic::{AtomicBool, Ordering};
use std::time::Duration;

static CANCELLATION_REQUESTED: AtomicBool = AtomicBool::new(false);

pub fn request_cancel() {
    CANCELLATION_REQUESTED.store(true, Ordering::SeqCst);
}

pub fn is_cancelled() -> bool {
    CANCELLATION_REQUESTED.load(Ordering::SeqCst)
}

/// Resolve once cancellation has been requested. The polling interval is short
/// enough for interactive use and avoids requiring a timer implementation in
/// every caller.
pub async fn wait_for_cancel() {
    while !is_cancelled() {
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
}
