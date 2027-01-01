//! The C boundary transports only control messages. AppKit work is serialized
//! on the Cocoa main thread by the Swift library. No frame buffers cross it.
use serde_json::Value;
use std::ffi::{c_char, c_void, CStr, CString};

type Event = extern "C" fn(i32);

#[link(name = "MorkNative")]
extern "C" {
    fn mork_preflight() -> i32;
    fn mork_start(callback: Event);
    fn mork_control(action: *const c_char, value: *const c_char) -> *mut c_char;
    fn mork_release(ptr: *mut c_char);
    fn mork_anchor(window: *mut c_void, height: i32);
    fn mork_stop() -> i32;
}

pub fn preflight() -> i32 {
    // SAFETY: called exactly once on the AppKit main thread, before Tauri.
    unsafe { mork_preflight() }
}
pub fn start(callback: Event) {
    // SAFETY: callback has static lifetime and contains no captured references.
    unsafe { mork_start(callback) }
}
pub fn stop() -> bool {
    // SAFETY: synchronous exit negotiation, invoked by Tauri's main loop.
    unsafe { mork_stop() == 1 }
}
pub fn anchor(window: &tauri::WebviewWindow, height: i32) -> Result<(), String> {
    let ptr = window.ns_window().map_err(|_| "无法定位菜单面板")?;
    // SAFETY: caller retains the window. Swift uses the pointer only inside this call.
    unsafe { mork_anchor(ptr, height) };
    Ok(())
}
pub fn call(action: &str, value: &str) -> Result<Value, String> {
    let key = CString::new(action).map_err(|_| "无效的指令")?;
    let val = CString::new(value).map_err(|_| "无效的设置值")?;
    // SAFETY: Swift copies both strings before returning; the returned UTF-8
    // buffer is a new allocation, released once even if decoding fails.
    let ptr = unsafe { mork_control(key.as_ptr(), val.as_ptr()) };
    if ptr.is_null() {
        return Err("原生控制模块尚未就绪".into());
    }
    let result: Result<Value, _> =
        unsafe { serde_json::from_slice(CStr::from_ptr(ptr).to_bytes()) };
    unsafe { mork_release(ptr) };
    let snapshot = result.map_err(|_| "无法读取设备状态")?;
    if let Some(reason) = snapshot.get("error").and_then(Value::as_str) {
        return Err(reason.to_owned());
    }
    if !snapshot.is_object() {
        return Err("设备状态格式无效".into());
    }
    Ok(snapshot)
}
