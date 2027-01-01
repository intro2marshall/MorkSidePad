use crate::native;
use serde_json::Value;
use std::sync::{
    atomic::{AtomicBool, AtomicI32, Ordering},
    OnceLock,
};
use tauri::{AppHandle, Emitter, Manager, RunEvent, WindowEvent};

static SHELL: OnceLock<AppHandle> = OnceLock::new();
static EXIT_READY: AtomicBool = AtomicBool::new(false);
static HEIGHT: AtomicI32 = AtomicI32::new(336);
const PAGES: &[&str] = &[
    "overview",
    "display",
    "touch",
    "gestures",
    "flick",
    "audio",
    "connection",
];

fn view(app: &AppHandle, label: &str) -> Result<tauri::WebviewWindow, String> {
    app.get_webview_window(label)
        .ok_or_else(|| "找不到设置窗口".into())
}
fn show_main(app: &AppHandle, page: Option<&str>) -> Result<(), String> {
    if let Some(page) = page {
        if !PAGES.contains(&page) {
            return Err("未知的设置页".into());
        }
    }
    let main = view(app, "main")?;
    let _ = view(app, "quick")?.hide();
    let _ = main.unminimize();
    app.set_activation_policy(tauri::ActivationPolicy::Regular)
        .map_err(|_| "无法激活应用")?;
    main.show()
        .and_then(|_| main.set_focus())
        .map_err(|_| "无法显示主窗口")?;
    if let Some(page) = page {
        main.emit("navigate", page)
            .map_err(|_| "未能跳转到设置页")?;
    }
    Ok(())
}
fn quick(app: &AppHandle, toggle: bool) -> Result<(), String> {
    let panel = view(app, "quick")?;
    if toggle && panel.is_visible().unwrap_or(false) {
        return panel.hide().map_err(|_| "无法关闭菜单面板".into());
    }
    native::anchor(&panel, HEIGHT.load(Ordering::Relaxed))?;
    panel
        .show()
        .and_then(|_| panel.set_focus())
        .map_err(|_| "无法打开菜单面板".into())
}

// Native status-bar clicks, secondary-launch notifications and asynchronous
// teardown are the only events emitted by the native coordinator.
extern "C" fn native_event(kind: i32) {
    if let Some(app) = SHELL.get() {
        match kind {
            1 => {
                let _ = show_main(app, None);
            }
            2 => {
                let _ = quick(app, true);
            }
            3 => app.exit(0),
            4 => {
                EXIT_READY.store(true, Ordering::Release);
                app.exit(0);
            }
            5 => {
                let _ = show_main(app, Some("overview"));
            }
            _ => {}
        }
    }
}

#[tauri::command]
fn snapshot(window: tauri::WebviewWindow) -> Result<Value, String> {
    visible_state(&window, native::call("snapshot", "")?)
}

fn visible_state(window: &tauri::WebviewWindow, mut state: Value) -> Result<Value, String> {
    if window.label() != "main" {
        if let Some(obj) = state.as_object_mut() {
            for key in ["pairCode", "pairDevices", "wifiComputerID", "pairDetail"] {
                obj.remove(key);
            }
        }
    }
    Ok(state)
}

fn supported(state: &Value, action: &str, value: &str) -> bool {
    let key = match action {
        "hz" => "rates",
        "scale" => "choices",
        _ => return false,
    };
    state.get("phase").and_then(Value::as_str) == Some("ready")
        && state["busy"] != true
        && state["mirrored"] != true
        && state[key].as_array().is_some_and(|items| {
            items.iter().any(|item| {
                item.as_str() == Some(value)
                    || item.as_i64().is_some_and(|n| n.to_string() == value)
            })
        })
}

#[tauri::command]
fn perform(window: tauri::WebviewWindow, action: String, value: String) -> Result<Value, String> {
    if action.len() > 48
        || !action.bytes().all(|c| c.is_ascii_alphabetic())
        || value.len() > 256
        || value.chars().any(char::is_control)
    {
        return Err("无效的设置参数".into());
    }
    let app = window.app_handle();
    match action.as_str() {
        "quickHeight" if window.label() == "quick" => {
            let height = match value.as_str() {
                "336" => 336,
                "514" => 514,
                _ => return Err("面板高度无效".into()),
            };
            HEIGHT.store(height, Ordering::Relaxed);
            native::anchor(&window, height)?;
        }
        "showQuick" => quick(app, false)?,
        "hideQuick" => view(app, "quick")?.hide().map_err(|_| "无法关闭菜单面板")?,
        "navigate" => show_main(app, Some(&value))?,
        "quit" => {
            let current = snapshot(window.clone())?;
            app.exit(0);
            return Ok(current);
        }
        "hz" | "scale" => {
            if !supported(&native::call("snapshot", "")?, &action, &value) {
                return Err("当前平板或连接不支持这个显示模式".into());
            }
            return visible_state(&window, native::call(&action, &value)?);
        }
        "pairStart" | "pairSelect" | "pairConfirm" | "pairCancel" => {
            if window.label() != "main" || !window.is_visible().unwrap_or(false) {
                return Err("请在主窗口确认配对".into());
            }
            return native::call(&action, &value);
        }
        "windowHidden" | "userOpened" | "snapshot" => return Err("无效的设置指令".into()),
        _ => return visible_state(&window, native::call(&action, &value)?),
    }
    snapshot(window)
}

pub fn run() {
    let launch = native::preflight();
    if launch < 0 {
        std::process::exit(-launch)
    }
    if launch == 0 {
        return;
    }
    let mut builder = tauri::Builder::default();
    if launch == 2 {
        builder = builder.setup(|app| {
            app.set_activation_policy(tauri::ActivationPolicy::Accessory);
            Ok(())
        });
    }
    let app = builder
        .invoke_handler(tauri::generate_handler![snapshot, perform])
        .on_window_event(|window, event| match event {
            WindowEvent::CloseRequested { api, .. } => {
                api.prevent_close();
                let _ = window.hide();
                if window.label() == "main" {
                    let _ = native::call("windowHidden", "");
                }
            }
            WindowEvent::Focused(false) if window.label() == "quick" => {
                let _ = window.hide();
            }
            _ => {}
        })
        .build(tauri::generate_context!())
        .expect("MorkSidePad 无法创建控制窗口");
    let _ = SHELL.set(app.handle().clone());
    app.run(|handle, event| match event {
        RunEvent::Ready => native::start(native_event),
        RunEvent::Reopen { .. } => {
            let _ = native::call("userOpened", "");
            let _ = show_main(handle, None);
        }
        RunEvent::ExitRequested { api, .. }
            if !EXIT_READY.load(Ordering::Acquire) && !native::stop() =>
        {
            api.prevent_exit();
        }
        _ => {}
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    #[test]
    fn reject_unknown_or_stale_modes() {
        let mut state = json!({"phase":"ready","rates":[60,90],"choices":[-1,100,150],"mirrored":false,"busy":false});
        assert!(supported(&state, "hz", "90"));
        assert!(supported(&state, "scale", "-1"));
        assert!(!supported(&state, "hz", "144"));
        assert!(!supported(&state, "hz", "90.0"));
        assert!(!supported(&state, "physical", "2880 × 1800"));
        state["mirrored"] = json!(true);
        assert!(!supported(&state, "scale", "100"));
        state["mirrored"] = json!(false);
        state["phase"] = json!("offline");
        assert!(!supported(&state, "hz", "60"));
    }
}
