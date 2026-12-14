//! 拖入文件的磁盘路径接入悬浮窗、主窗口和详情窗口。
//!
//! HTML5 Drop 的 `File` 对象没有磁盘路径；这里在对应窗口的 WebView 上监听页面发来的
//! `chrome.webview.postMessageWithAdditionalObjects("asterjot:drop-files:<id>", files)`（原理见
//! `asterjot_platform_windows::webview_files`），拿到路径后用 Tauri 事件 [`EVENT`] 发回页面。仅 Windows。

use serde::Serialize;
use std::sync::Mutex;
use std::time::{Duration, Instant};

/// 只允许发起拖放的窗口关联这一批真实文件，防止附件预览被用来读取任意路径。
struct PendingDrop {
    /// 接收拖放的 WebView 窗口标识。
    label: String,
    /// 宿主按拖入顺序解析出的本地路径。
    paths: Vec<String>,
    /// 用于判断本批拖放是否已过期的单调时间。
    received: Instant,
}

/// 等待主窗口或详情窗口确认关联的最近 32 批拖放。
static PENDING: Mutex<Vec<PendingDrop>> = Mutex::new(Vec::new());

#[test]
fn only_the_originating_window_can_consume_the_exact_drop_once() {
    let paths = vec!["D:/a.png".to_owned(), "D:/b.txt".to_owned()];
    PENDING
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner)
        .push(PendingDrop {
            label: "detail-a".to_owned(),
            paths: paths.clone(),
            received: Instant::now(),
        });
    assert!(!take_drop("main", &paths));
    assert!(!take_drop("detail-a", &paths[..1]));
    assert!(take_drop("detail-a", &paths));
    assert!(!take_drop("detail-a", &paths));
}

/// 仅可消费一次，超时后需重新拖入。
pub fn take_drop(label: &str, paths: &[String]) -> bool {
    let mut drops = PENDING
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    drops.retain(|drop| drop.received.elapsed() < Duration::from_secs(30));
    if let Some(index) = drops
        .iter()
        .position(|drop| drop.label == label && drop.paths == paths)
    {
        drops.swap_remove(index);
        return true;
    }
    false
}

/// 把路径发回页面的事件名。
pub const EVENT: &str = "asterjot-drop-paths";

/// 发回页面的事件内容。
#[derive(Debug, Clone, Serialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct DropPaths {
    /// 页面给的关联 ID（让页面把路径与那次拖放对上）。
    pub id: String,
    /// 磁盘路径（与拖入的 `File` 顺序一致）。
    pub paths: Vec<String>,
}

/// 其他平台没有 WebView2 文件路径桥。
#[cfg(not(target_os = "windows"))]
pub fn install<R: tauri::Runtime>(_window: &tauri::WebviewWindow<R>) {}

/// 在窗口的 WebView 上安装监听，失败只记日志。
#[cfg(target_os = "windows")]
pub fn install<R: tauri::Runtime>(window: &tauri::WebviewWindow<R>) {
    use tauri::{Emitter, Manager};

    let app = window.app_handle().clone();
    let label = window.label().to_owned();
    let result = window.with_webview(move |webview| {
        let callback: asterjot_platform_windows::webview_files::DropCallback =
            std::sync::Arc::new(move |id, paths| {
                tracing::info!(
                    event = "native_drop_paths",
                    count = paths.len(),
                    "收到拖入文件的磁盘路径"
                );
                if label != crate::windows::FLOATING_WINDOW_LABEL {
                    let mut drops = PENDING.lock().unwrap_or_else(std::sync::PoisonError::into_inner);
                    if drops.len() >= 32 {
                        drops.remove(0);
                    }
                    drops.push(PendingDrop { label: label.clone(), paths: paths.clone(), received: Instant::now() });
                }
                if let Err(error) = app.emit_to(label.as_str(), EVENT, DropPaths { id, paths }) {
                    tracing::warn!(event = "native_drop_emit_failed", %error, "发送拖入路径事件失败");
                }
            });
        if let Err(error) =
            asterjot_platform_windows::webview_files::watch_file_drops(&webview.controller(), callback)
        {
            tracing::warn!(event = "native_drop_install_failed", %error, "无法安装拖入文件路径处理器");
        }
    });
    if let Err(error) = result {
        tracing::warn!(event = "native_drop_unavailable", %error, "无法安装拖入文件路径处理器");
    }
}
