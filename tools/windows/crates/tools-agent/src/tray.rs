use std::mem::size_of;
use std::ptr;
use std::sync::mpsc;
use std::thread;

use windows_sys::Win32::Foundation::{HWND, LPARAM, LRESULT, POINT, WPARAM};
use windows_sys::Win32::Graphics::Gdi::UpdateWindow;
use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
use windows_sys::Win32::UI::Shell::{
    NIF_ICON, NIF_MESSAGE, NIF_TIP, NIM_ADD, NIM_DELETE, NOTIFYICONDATAW, Shell_NotifyIconW,
};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    AppendMenuW, CW_USEDEFAULT, CreatePopupMenu, CreateWindowExW, DefWindowProcW, DestroyMenu,
    DestroyWindow, DispatchMessageW, GetCursorPos, GetMessageW, IDI_APPLICATION, KillTimer,
    LoadIconW, MF_STRING, MSG, PostQuitMessage, RegisterClassW, SW_HIDE, SW_SHOWNORMAL,
    SetForegroundWindow, SetTimer, ShowWindow, TPM_RIGHTBUTTON, TrackPopupMenu, TranslateMessage,
    WM_APP, WM_CLOSE, WM_COMMAND, WM_DESTROY, WM_LBUTTONUP, WM_RBUTTONUP, WM_TIMER, WNDCLASSW,
    WS_CAPTION, WS_CHILD, WS_MINIMIZEBOX, WS_OVERLAPPED, WS_SYSMENU, WS_VISIBLE,
};

const TRAY_ICON_ID: u32 = 1;
const EXIT_COMMAND_ID: usize = 1001;
const STOP_TIMER_ID: usize = 1;
const TRAY_CALLBACK_MESSAGE: u32 = WM_APP + 1;

struct TrayIcon(NOTIFYICONDATAW);

impl Drop for TrayIcon {
    fn drop(&mut self) {
        unsafe {
            Shell_NotifyIconW(NIM_DELETE, &self.0);
        }
    }
}

pub(crate) fn start() -> Result<(), String> {
    let (sender, receiver) = mpsc::sync_channel(1);
    thread::Builder::new()
        .name("farframe-tools-tray".to_owned())
        .spawn(move || run(sender))
        .map_err(|_| "tray-thread-start-error".to_owned())?;
    receiver
        .recv()
        .map_err(|_| "tray-thread-startup-error".to_owned())?
}

fn run(started: mpsc::SyncSender<Result<(), String>>) {
    let (window, _icon) = match unsafe { create_window_and_icon() } {
        Ok(value) => value,
        Err(error) => {
            let _ = started.send(Err(error));
            return;
        }
    };
    let _ = started.send(Ok(()));

    let mut message = MSG::default();
    loop {
        let status = unsafe { GetMessageW(&mut message, ptr::null_mut(), 0, 0) };
        if status <= 0 {
            break;
        }
        unsafe {
            TranslateMessage(&message);
            DispatchMessageW(&message);
        }
    }
    unsafe {
        KillTimer(window, STOP_TIMER_ID);
    }
}

unsafe fn create_window_and_icon() -> Result<(HWND, TrayIcon), String> {
    let class_name = wide("FarframeToolsAgentTrayWindow");
    let title = wide("Farframe Tools");
    let instance = unsafe { GetModuleHandleW(ptr::null()) };
    if instance.is_null() {
        return Err("tray-module-handle-error".to_owned());
    }
    let window_class = WNDCLASSW {
        lpfnWndProc: Some(window_procedure),
        hInstance: instance,
        hIcon: unsafe { LoadIconW(ptr::null_mut(), IDI_APPLICATION) },
        lpszClassName: class_name.as_ptr(),
        ..WNDCLASSW::default()
    };
    if unsafe { RegisterClassW(&window_class) } == 0 {
        return Err("tray-window-class-error".to_owned());
    }
    let window = unsafe {
        CreateWindowExW(
            0,
            class_name.as_ptr(),
            title.as_ptr(),
            WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX,
            CW_USEDEFAULT,
            CW_USEDEFAULT,
            420,
            190,
            ptr::null_mut(),
            ptr::null_mut(),
            instance,
            ptr::null(),
        )
    };
    if window.is_null() {
        return Err("tray-window-create-error".to_owned());
    }
    unsafe { ShowWindow(window, SW_HIDE) };

    let static_class = wide("STATIC");
    let heading = wide("Farframe Tools 正在运行");
    let details =
        wide("触控板手势服务会在 Farframe RDP 连接后自动就绪。\n关闭此窗口不会退出服务。");
    let heading_window = unsafe {
        CreateWindowExW(
            0,
            static_class.as_ptr(),
            heading.as_ptr(),
            WS_CHILD | WS_VISIBLE,
            24,
            24,
            360,
            28,
            window,
            ptr::null_mut(),
            instance,
            ptr::null(),
        )
    };
    let details_window = unsafe {
        CreateWindowExW(
            0,
            static_class.as_ptr(),
            details.as_ptr(),
            WS_CHILD | WS_VISIBLE,
            24,
            62,
            360,
            54,
            window,
            ptr::null_mut(),
            instance,
            ptr::null(),
        )
    };
    if heading_window.is_null() || details_window.is_null() {
        unsafe { DestroyWindow(window) };
        return Err("tray-content-create-error".to_owned());
    }

    let mut data = NOTIFYICONDATAW {
        cbSize: size_of::<NOTIFYICONDATAW>() as u32,
        hWnd: window,
        uID: TRAY_ICON_ID,
        uFlags: NIF_ICON | NIF_MESSAGE | NIF_TIP,
        uCallbackMessage: TRAY_CALLBACK_MESSAGE,
        hIcon: unsafe { LoadIconW(ptr::null_mut(), IDI_APPLICATION) },
        ..NOTIFYICONDATAW::default()
    };
    copy_wide(&mut data.szTip, "Farframe Tools — 触控板手势服务");
    if unsafe { Shell_NotifyIconW(NIM_ADD, &data) } == 0 {
        unsafe { DestroyWindow(window) };
        return Err("tray-icon-add-error".to_owned());
    }
    if unsafe { SetTimer(window, STOP_TIMER_ID, 250, None) } == 0 {
        let icon = TrayIcon(data);
        drop(icon);
        unsafe { DestroyWindow(window) };
        return Err("tray-stop-timer-error".to_owned());
    }
    Ok((window, TrayIcon(data)))
}

unsafe extern "system" fn window_procedure(
    window: HWND,
    message: u32,
    wparam: WPARAM,
    lparam: LPARAM,
) -> LRESULT {
    match message {
        TRAY_CALLBACK_MESSAGE if lparam as u32 == WM_LBUTTONUP => {
            unsafe {
                ShowWindow(window, SW_SHOWNORMAL);
                UpdateWindow(window);
                SetForegroundWindow(window);
            }
            0
        }
        TRAY_CALLBACK_MESSAGE if lparam as u32 == WM_RBUTTONUP => {
            unsafe { show_menu(window) };
            0
        }
        WM_CLOSE => {
            unsafe { ShowWindow(window, SW_HIDE) };
            0
        }
        WM_COMMAND if wparam & 0xffff == EXIT_COMMAND_ID => {
            let _ = crate::request_agent_stop();
            unsafe { DestroyWindow(window) };
            0
        }
        WM_TIMER if wparam == STOP_TIMER_ID && crate::agent_stop_requested() => {
            unsafe { DestroyWindow(window) };
            0
        }
        WM_DESTROY => {
            unsafe { PostQuitMessage(0) };
            0
        }
        _ => unsafe { DefWindowProcW(window, message, wparam, lparam) },
    }
}

unsafe fn show_menu(window: HWND) {
    let menu = unsafe { CreatePopupMenu() };
    if menu.is_null() {
        return;
    }
    let exit_title = wide("退出 Farframe Tools");
    if unsafe { AppendMenuW(menu, MF_STRING, EXIT_COMMAND_ID, exit_title.as_ptr()) } != 0 {
        let mut point = POINT::default();
        if unsafe { GetCursorPos(&mut point) } != 0 {
            unsafe {
                SetForegroundWindow(window);
                TrackPopupMenu(
                    menu,
                    TPM_RIGHTBUTTON,
                    point.x,
                    point.y,
                    0,
                    window,
                    ptr::null(),
                );
            }
        }
    }
    unsafe { DestroyMenu(menu) };
}

fn wide(value: &str) -> Vec<u16> {
    value.encode_utf16().chain(Some(0)).collect()
}

fn copy_wide<const N: usize>(destination: &mut [u16; N], value: &str) {
    for (slot, code_unit) in destination
        .iter_mut()
        .zip(value.encode_utf16().chain(Some(0)))
    {
        *slot = code_unit;
    }
}
