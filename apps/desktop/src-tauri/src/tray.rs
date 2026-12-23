//! Windows presentation lifecycle. The tray never starts a connection or a listener.
use crate::host::Host;
use std::sync::{
    atomic::{AtomicBool, Ordering},
    Arc,
};
use tauri::{
    menu::{Menu, MenuItem},
    tray::{TrayIconBuilder, TrayIconEvent},
    App, AppHandle, Manager, WindowEvent,
};

const ID: &str = "vega-host";

fn restore(app: &AppHandle) {
    if let Some(w) = app.get_webview_window("main") {
        let _ = w.show();
        let _ = w.unminimize();
        let _ = w.set_focus();
        let _ = w.eval("window.vegaBackground?.(false)");
    }
}

#[cfg(windows)]
fn explain(available: bool) {
    use windows_sys::Win32::UI::WindowsAndMessaging::{
        MessageBoxW, MB_ICONINFORMATION, MB_OK, MB_SETFOREGROUND,
    };
    let text = if available {
        "关闭窗口会收至系统托盘，已开启的共享和记录继续运行。双击 VEGA 图标还原，右键可停止共享或退出。"
    } else {
        "系统托盘不可用，将最小化到任务栏。还原后可在设置中选择「退出 VEGA」。"
    };
    let wide = |s: &str| s.encode_utf16().chain([0]).collect::<Vec<_>>();
    // SAFETY: both UTF-16 buffers are NUL-terminated and live through the synchronous call.
    unsafe {
        MessageBoxW(
            std::ptr::null_mut(),
            wide(text).as_ptr(),
            wide("VEGA · 后台运行").as_ptr(),
            MB_OK | MB_ICONINFORMATION | MB_SETFOREGROUND,
        );
    }
}
#[cfg(not(windows))]
fn explain(_: bool) {}

fn build(app: &App) -> tauri::Result<()> {
    let summary = app.state::<Arc<Host>>().summary();
    let status = MenuItem::new(app, &summary, false, None::<&str>)?;
    let item = |id, title| MenuItem::with_id(app, id, title, true, None::<&str>);
    let restore_item = item("restore", "还原 VEGA")?;
    let stop = item("stop", "停止全部共享并撤销副屏授权")?;
    let quit = item("exit", "退出 VEGA")?;
    let menu = Menu::with_items(app, &[&status, &restore_item, &stop, &quit])?;
    let Some(icon) = app.default_window_icon() else {
        return Ok(());
    };
    let tray = TrayIconBuilder::with_id(ID)
        .icon(icon.clone())
        .tooltip(&summary)
        .menu(&menu)
        .show_menu_on_left_click(false)
        .on_tray_icon_event(|tray, event| {
            if matches!(event, TrayIconEvent::DoubleClick { .. }) {
                restore(tray.app_handle());
            }
        })
        .on_menu_event(|app, event| match event.id.as_ref() {
            "restore" => restore(app),
            "stop" => app.state::<Arc<Host>>().stop_sharing(),
            "exit" => app.exit(0),
            _ => (),
        })
        .build(app)?;
    let task = tauri::async_runtime::spawn(async move {
        let mut last = summary;
        loop {
            tokio::time::sleep(std::time::Duration::from_secs(1)).await;
            let current = tray.app_handle().state::<Arc<Host>>().summary();
            if last != current
                && status.set_text(&current).is_ok()
                && tray.set_tooltip(Some(&current)).is_ok()
            {
                last = current;
            }
        }
    });
    app.manage(task);
    Ok(())
}

pub fn stop(app: &AppHandle) {
    if let Some(task) = app.try_state::<tauri::async_runtime::JoinHandle<()>>() {
        task.abort();
    }
}

pub fn install(app: &App) {
    if !cfg!(windows) {
        return;
    }
    let Some(window) = app.get_webview_window("main") else {
        return;
    };
    let installed = build(app).is_ok();
    let explained = AtomicBool::new(false);
    let w = window.clone();
    window.on_window_event(move |event| match event {
        WindowEvent::CloseRequested { api, .. } => {
            api.prevent_close();
            // Windows may accept creation even when Explorer has no notification area.
            // Test NIM_MODIFY before hiding; never strand a window without a way back.
            let available = installed
                && w.app_handle().tray_by_id(ID).is_some_and(|icon| {
                    icon.set_tooltip(Some(w.state::<Arc<Host>>().summary()))
                        .is_ok()
                });
            if !explained.swap(true, Ordering::Relaxed) || !available {
                explain(available);
            }
            if available && w.hide().is_ok() {
                let _ = w.eval("window.vegaBackground?.(true)");
            } else {
                let _ = w.minimize();
            }
        }
        WindowEvent::Resized(_) => {
            let hidden = w.is_minimized().unwrap_or(false) || !w.is_visible().unwrap_or(true);
            let _ = w.eval(format!("window.vegaBackground?.({hidden})"));
        }
        _ => (),
    });
}
