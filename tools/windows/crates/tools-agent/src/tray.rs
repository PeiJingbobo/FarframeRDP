use std::cell::RefCell;
use std::mem::size_of;
use std::ptr;
use std::sync::{Arc, mpsc};
use std::thread;

use windows_sys::Win32::Foundation::{COLORREF, HWND, LPARAM, LRESULT, POINT, RECT, WPARAM};
use windows_sys::Win32::Graphics::Gdi::{
    BeginPaint, BitBlt, CreateCompatibleBitmap, CreateCompatibleDC, CreateFontW, CreatePen,
    CreateRoundRectRgn, CreateSolidBrush, DEFAULT_CHARSET, DeleteDC, DeleteObject, DrawTextW,
    Ellipse, EndPaint, FW_NORMAL, FW_SEMIBOLD, FillRect, GetStockObject, InvalidateRect, LineTo,
    MM_ANISOTROPIC, MM_TEXT, MoveToEx, NULL_BRUSH, OUT_DEFAULT_PRECIS, PAINTSTRUCT, PS_SOLID,
    RoundRect, SRCCOPY, ScreenToClient, SelectObject, SetBkMode, SetMapMode, SetTextColor,
    SetViewportExtEx, SetWindowExtEx, SetWindowRgn, TRANSPARENT, UpdateWindow,
};
use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
use windows_sys::Win32::UI::HiDpi::{
    DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2, GetDpiForSystem, SetProcessDpiAwarenessContext,
};
use windows_sys::Win32::UI::Shell::{
    NIF_ICON, NIF_MESSAGE, NIF_TIP, NIM_ADD, NIM_DELETE, NOTIFYICONDATAW, Shell_NotifyIconW,
};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    AppendMenuW, CW_USEDEFAULT, CreatePopupMenu, CreateWindowExW, DI_NORMAL, DefWindowProcW,
    DestroyIcon, DestroyMenu, DestroyWindow, DispatchMessageW, DrawIconEx, GetClientRect,
    GetCursorPos, GetMessageW, HICON, HTCAPTION, HTCLIENT, IMAGE_ICON, KillTimer, LR_DEFAULTCOLOR,
    LoadImageW, MF_STRING, MSG, PostQuitMessage, RegisterClassW, SW_HIDE, SW_SHOWNORMAL,
    SWP_NOACTIVATE, SWP_NOZORDER, SetForegroundWindow, SetTimer, SetWindowPos, ShowWindow,
    TPM_RIGHTBUTTON, TrackPopupMenu, TranslateMessage, WM_APP, WM_CLOSE, WM_COMMAND, WM_DESTROY,
    WM_DPICHANGED, WM_ERASEBKGND, WM_LBUTTONUP, WM_MOUSEMOVE, WM_NCHITTEST, WM_PAINT, WM_RBUTTONUP,
    WM_TIMER, WNDCLASSW, WS_POPUP,
};

use crate::ui_state::{BASE_DPI, UiSnapshot, UiState, logical_for_dpi, scale_for_dpi};

const WINDOW_WIDTH: i32 = 600;
const WINDOW_HEIGHT: i32 = 400;
const TITLE_BAR_HEIGHT: i32 = 46;
const SIDEBAR_WIDTH: i32 = 176;
const TRAY_ICON_ID: u32 = 1;
const APP_ICON_RESOURCE_ID: usize = 101;
const EXIT_COMMAND_ID: usize = 1001;
const STOP_TIMER_ID: usize = 1;
const TRAY_CALLBACK_MESSAGE: u32 = WM_APP + 1;

const BG_APP: COLORREF = rgb(0xF4, 0xF8, 0xFB);
const BG_SIDEBAR: COLORREF = rgb(0xF8, 0xFA, 0xFC);
const SURFACE: COLORREF = rgb(0xFF, 0xFF, 0xFF);
const SURFACE_SOFT: COLORREF = rgb(0xEE, 0xF6, 0xFF);
const ACCENT: COLORREF = rgb(0x16, 0x77, 0xD2);
const TEXT_PRIMARY: COLORREF = rgb(0x17, 0x20, 0x33);
const TEXT_SECONDARY: COLORREF = rgb(0x5E, 0x6C, 0x80);
const TEXT_MUTED: COLORREF = rgb(0x87, 0x93, 0xA5);
const BORDER: COLORREF = rgb(0xDC, 0xE5, 0xEE);
const SUCCESS: COLORREF = rgb(0x20, 0x94, 0x5B);
const SUCCESS_SURFACE: COLORREF = rgb(0xED, 0xF8, 0xF4);
const WAIT_SURFACE: COLORREF = rgb(0xEE, 0xF3, 0xF7);
const WAIT_DOT: COLORREF = rgb(0x7F, 0x91, 0xA6);
const DANGER_SOFT: COLORREF = rgb(0xFD, 0xEB, 0xEC);
const DANGER: COLORREF = rgb(0xC9, 0x3E, 0x4F);
const WINDOW_OUTLINE: COLORREF = rgb(0x9F, 0xB5, 0xC9);

const DT_LEFT: u32 = 0x0000;
const DT_CENTER: u32 = 0x0001;
const DT_VCENTER: u32 = 0x0004;
const DT_WORDBREAK: u32 = 0x0010;
const DT_SINGLELINE: u32 = 0x0020;
const DT_NOPREFIX: u32 = 0x0800;

#[derive(Clone, Copy, Eq, PartialEq)]
enum Page {
    Home,
    GlobalSettings,
    VirtualTouchpad,
}

#[derive(Clone, Copy, Eq, PartialEq)]
enum HitTarget {
    None,
    Close,
    Home,
    GlobalSettings,
    VirtualTouchpad,
    TouchpadToggle,
    AutoExitToggle,
}

struct UiContext {
    state: Arc<UiState>,
    page: Page,
    hover: HitTarget,
    last_snapshot: UiSnapshot,
    dpi: u32,
    app_icon: HICON,
}

thread_local! {
    static UI_CONTEXT: RefCell<Option<UiContext>> = const { RefCell::new(None) };
}

struct AppIcon(HICON);

impl Drop for AppIcon {
    fn drop(&mut self) {
        if !self.0.is_null() {
            unsafe { DestroyIcon(self.0) };
        }
    }
}

struct TrayIcon {
    data: NOTIFYICONDATAW,
    _icon: AppIcon,
}

impl Drop for TrayIcon {
    fn drop(&mut self) {
        unsafe { Shell_NotifyIconW(NIM_DELETE, &self.data) };
    }
}

pub(crate) struct TrayHandle(Option<thread::JoinHandle<()>>);

impl TrayHandle {
    pub(crate) fn wait(mut self) {
        if let Some(handle) = self.0.take() {
            let _ = handle.join();
        }
    }
}

pub(crate) fn start(state: Arc<UiState>) -> Result<TrayHandle, String> {
    let (sender, receiver) = mpsc::sync_channel(1);
    let handle = thread::Builder::new()
        .name("farframe-tools-tray".to_owned())
        .spawn(move || run(sender, state))
        .map_err(|_| "tray-thread-start-error".to_owned())?;
    let started = receiver
        .recv()
        .map_err(|_| "tray-thread-startup-error".to_owned())?;
    match started {
        Ok(()) => Ok(TrayHandle(Some(handle))),
        Err(error) => {
            let _ = handle.join();
            Err(error)
        }
    }
}

fn run(started: mpsc::SyncSender<Result<(), String>>, state: Arc<UiState>) {
    if unsafe { SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2) } == 0 {
        let _ = started.send(Err("tray-dpi-awareness-error".to_owned()));
        return;
    }
    let dpi = unsafe { GetDpiForSystem() }.max(BASE_DPI);
    let snapshot = state.snapshot();
    UI_CONTEXT.with(|context| {
        *context.borrow_mut() = Some(UiContext {
            state,
            page: Page::Home,
            hover: HitTarget::None,
            last_snapshot: snapshot,
            dpi,
            app_icon: ptr::null_mut(),
        });
    });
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
    unsafe { KillTimer(window, STOP_TIMER_ID) };
    UI_CONTEXT.with(|context| *context.borrow_mut() = None);
}

unsafe fn create_window_and_icon() -> Result<(HWND, TrayIcon), String> {
    let class_name = wide("FarframeToolsAgentTrayWindow");
    let title = wide("Farframe Tools");
    let instance = unsafe { GetModuleHandleW(ptr::null()) };
    if instance.is_null() {
        return Err("tray-module-handle-error".to_owned());
    }
    let dpi = UI_CONTEXT.with(|context| {
        context
            .borrow()
            .as_ref()
            .map(|context| context.dpi)
            .unwrap_or(BASE_DPI)
    });
    let icon_size = scale_for_dpi(32, dpi);
    let icon = AppIcon(unsafe {
        LoadImageW(
            instance,
            APP_ICON_RESOURCE_ID as *const u16,
            IMAGE_ICON,
            icon_size,
            icon_size,
            LR_DEFAULTCOLOR,
        ) as HICON
    });
    if icon.0.is_null() {
        return Err("tray-app-icon-load-error".to_owned());
    }
    UI_CONTEXT.with(|context| {
        if let Some(context) = context.borrow_mut().as_mut() {
            context.app_icon = icon.0;
        }
    });
    let window_class = WNDCLASSW {
        lpfnWndProc: Some(window_procedure),
        hInstance: instance,
        hIcon: icon.0,
        lpszClassName: class_name.as_ptr(),
        ..WNDCLASSW::default()
    };
    if unsafe { RegisterClassW(&window_class) } == 0 {
        return Err("tray-window-class-error".to_owned());
    }
    let window_width = scale_for_dpi(WINDOW_WIDTH, dpi);
    let window_height = scale_for_dpi(WINDOW_HEIGHT, dpi);
    let window = unsafe {
        CreateWindowExW(
            0,
            class_name.as_ptr(),
            title.as_ptr(),
            WS_POPUP,
            CW_USEDEFAULT,
            CW_USEDEFAULT,
            window_width,
            window_height,
            ptr::null_mut(),
            ptr::null_mut(),
            instance,
            ptr::null(),
        )
    };
    if window.is_null() {
        return Err("tray-window-create-error".to_owned());
    }
    if !unsafe { apply_window_region(window, dpi) } {
        unsafe { DestroyWindow(window) };
        return Err("tray-window-region-error".to_owned());
    }
    unsafe { ShowWindow(window, SW_HIDE) };

    let mut data = NOTIFYICONDATAW {
        cbSize: size_of::<NOTIFYICONDATAW>() as u32,
        hWnd: window,
        uID: TRAY_ICON_ID,
        uFlags: NIF_ICON | NIF_MESSAGE | NIF_TIP,
        uCallbackMessage: TRAY_CALLBACK_MESSAGE,
        hIcon: icon.0,
        ..NOTIFYICONDATAW::default()
    };
    copy_wide(&mut data.szTip, "Farframe Tools — 触控板手势服务");
    if unsafe { Shell_NotifyIconW(NIM_ADD, &data) } == 0 {
        unsafe { DestroyWindow(window) };
        return Err("tray-icon-add-error".to_owned());
    }
    if unsafe { SetTimer(window, STOP_TIMER_ID, 250, None) } == 0 {
        let tray_icon = TrayIcon { data, _icon: icon };
        drop(tray_icon);
        unsafe { DestroyWindow(window) };
        return Err("tray-stop-timer-error".to_owned());
    }
    Ok((window, TrayIcon { data, _icon: icon }))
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
        WM_NCHITTEST => {
            let mut point = point_from_lparam(lparam);
            unsafe { ScreenToClient(window, &mut point) };
            let point = logical_point(point, current_dpi());
            if point.y >= 0
                && point.y < TITLE_BAR_HEIGHT
                && !contains(close_rect(), point.x, point.y)
            {
                HTCAPTION as LRESULT
            } else {
                HTCLIENT as LRESULT
            }
        }
        WM_MOUSEMOVE => {
            let point = logical_point(point_from_lparam(lparam), current_dpi());
            let target = hit_test(point.x, point.y);
            let changed = UI_CONTEXT.with(|context| {
                let mut context = context.borrow_mut();
                let Some(context) = context.as_mut() else {
                    return false;
                };
                if context.hover == target {
                    false
                } else {
                    context.hover = target;
                    true
                }
            });
            if changed {
                unsafe { InvalidateRect(window, ptr::null(), 0) };
            }
            0
        }
        WM_LBUTTONUP => {
            let point = logical_point(point_from_lparam(lparam), current_dpi());
            match hit_test(point.x, point.y) {
                HitTarget::Close => unsafe {
                    ShowWindow(window, SW_HIDE);
                },
                HitTarget::Home => select_page(window, Page::Home),
                HitTarget::GlobalSettings => select_page(window, Page::GlobalSettings),
                HitTarget::VirtualTouchpad => select_page(window, Page::VirtualTouchpad),
                HitTarget::TouchpadToggle => {
                    UI_CONTEXT.with(|context| {
                        if let Some(context) = context.borrow().as_ref() {
                            let enabled = context.state.snapshot().touchpad_enabled;
                            context.state.set_touchpad_enabled(!enabled);
                        }
                    });
                    unsafe { InvalidateRect(window, ptr::null(), 0) };
                }
                HitTarget::AutoExitToggle => {
                    UI_CONTEXT.with(|context| {
                        if let Some(context) = context.borrow().as_ref() {
                            let enabled = context.state.snapshot().auto_exit_on_disconnect;
                            match crate::settings::store_auto_exit_on_disconnect(!enabled) {
                                Ok(()) => context.state.set_auto_exit_on_disconnect(!enabled),
                                Err(error) => {
                                    eprintln!("Farframe Tools could not save its settings: {error}")
                                }
                            }
                        }
                    });
                    unsafe { InvalidateRect(window, ptr::null(), 0) };
                }
                HitTarget::None => {}
            }
            0
        }
        WM_PAINT => {
            unsafe { paint(window) };
            0
        }
        WM_DPICHANGED => {
            let dpi = (wparam as u32 & 0xffff).max(BASE_DPI);
            UI_CONTEXT.with(|context| {
                if let Some(context) = context.borrow_mut().as_mut() {
                    context.dpi = dpi;
                }
            });
            let suggested = unsafe { &*(lparam as *const RECT) };
            unsafe {
                SetWindowPos(
                    window,
                    ptr::null_mut(),
                    suggested.left,
                    suggested.top,
                    suggested.right - suggested.left,
                    suggested.bottom - suggested.top,
                    SWP_NOZORDER | SWP_NOACTIVATE,
                );
                apply_window_region(window, dpi);
                InvalidateRect(window, ptr::null(), 0);
            }
            0
        }
        WM_ERASEBKGND => 1,
        WM_CLOSE => {
            unsafe { ShowWindow(window, SW_HIDE) };
            0
        }
        WM_COMMAND if wparam & 0xffff == EXIT_COMMAND_ID => {
            let _ = crate::request_agent_stop();
            unsafe { DestroyWindow(window) };
            0
        }
        WM_TIMER if wparam == STOP_TIMER_ID => {
            if crate::agent_stop_requested() {
                unsafe { DestroyWindow(window) };
                return 0;
            }
            if crate::agent_open_requested() {
                unsafe {
                    ShowWindow(window, SW_SHOWNORMAL);
                    UpdateWindow(window);
                    SetForegroundWindow(window);
                }
            }
            let mut point = POINT::default();
            let dpi = current_dpi();
            let outside = unsafe { GetCursorPos(&mut point) } == 0
                || unsafe { ScreenToClient(window, &mut point) } == 0
                || point.x < 0
                || point.y < 0
                || point.x >= scale_for_dpi(WINDOW_WIDTH, dpi)
                || point.y >= scale_for_dpi(WINDOW_HEIGHT, dpi);
            let changed = UI_CONTEXT.with(|context| {
                let mut context = context.borrow_mut();
                let Some(context) = context.as_mut() else {
                    return false;
                };
                let snapshot = context.state.snapshot();
                let state_changed = snapshot != context.last_snapshot;
                context.last_snapshot = snapshot;
                let hover_changed = outside && context.hover != HitTarget::None;
                if hover_changed {
                    context.hover = HitTarget::None;
                }
                state_changed || hover_changed
            });
            if changed {
                unsafe { InvalidateRect(window, ptr::null(), 0) };
            }
            0
        }
        WM_DESTROY => {
            unsafe { PostQuitMessage(0) };
            0
        }
        _ => unsafe { DefWindowProcW(window, message, wparam, lparam) },
    }
}

fn select_page(window: HWND, page: Page) {
    UI_CONTEXT.with(|context| {
        if let Some(context) = context.borrow_mut().as_mut() {
            context.page = page;
        }
    });
    unsafe { InvalidateRect(window, ptr::null(), 0) };
}

unsafe fn paint(window: HWND) {
    let mut paint = PAINTSTRUCT::default();
    let target = unsafe { BeginPaint(window, &mut paint) };
    if target.is_null() {
        return;
    }
    let mut client = RECT::default();
    unsafe { GetClientRect(window, &mut client) };
    let pixel_width = client.right - client.left;
    let pixel_height = client.bottom - client.top;
    let memory = unsafe { CreateCompatibleDC(target) };
    let bitmap = unsafe { CreateCompatibleBitmap(target, pixel_width, pixel_height) };
    if memory.is_null() || bitmap.is_null() {
        if !memory.is_null() {
            unsafe { DeleteDC(memory) };
        }
        if !bitmap.is_null() {
            unsafe { DeleteObject(bitmap) };
        }
        unsafe { EndPaint(window, &paint) };
        return;
    }
    let old_bitmap = unsafe { SelectObject(memory, bitmap) };
    let (page, hover, snapshot) = UI_CONTEXT.with(|context| {
        let context = context.borrow();
        let context = context
            .as_ref()
            .expect("UI context exists while window is alive");
        (context.page, context.hover, context.state.snapshot())
    });
    unsafe {
        SetMapMode(memory, MM_ANISOTROPIC);
        SetWindowExtEx(memory, WINDOW_WIDTH, WINDOW_HEIGHT, ptr::null_mut());
        SetViewportExtEx(memory, pixel_width, pixel_height, ptr::null_mut());
    }
    draw_window(memory, page, hover, snapshot);
    unsafe {
        SetMapMode(memory, MM_TEXT);
        draw_window_outline(memory, pixel_width, pixel_height, current_dpi());
        BitBlt(
            target,
            0,
            0,
            pixel_width,
            pixel_height,
            memory,
            0,
            0,
            SRCCOPY,
        );
        SelectObject(memory, old_bitmap);
        DeleteObject(bitmap);
        DeleteDC(memory);
        EndPaint(window, &paint);
    }
}

fn draw_window(dc: *mut core::ffi::c_void, page: Page, hover: HitTarget, state: UiSnapshot) {
    fill(dc, rect(0, 0, WINDOW_WIDTH, WINDOW_HEIGHT), BG_APP);
    fill(dc, rect(0, 0, WINDOW_WIDTH, TITLE_BAR_HEIGHT), SURFACE);
    fill(
        dc,
        rect(0, TITLE_BAR_HEIGHT - 1, WINDOW_WIDTH, TITLE_BAR_HEIGHT),
        BORDER,
    );
    fill(
        dc,
        rect(0, TITLE_BAR_HEIGHT, SIDEBAR_WIDTH, WINDOW_HEIGHT),
        BG_SIDEBAR,
    );
    fill(
        dc,
        rect(
            SIDEBAR_WIDTH - 1,
            TITLE_BAR_HEIGHT,
            SIDEBAR_WIDTH,
            WINDOW_HEIGHT,
        ),
        BORDER,
    );
    draw_title_bar(dc, hover);
    draw_sidebar(dc, page, hover, state);
    match page {
        Page::Home => draw_home(dc, state),
        Page::GlobalSettings => draw_global_settings(dc, hover, state),
        Page::VirtualTouchpad => draw_virtual_touchpad(dc, hover, state),
    }
}

fn draw_title_bar(dc: *mut core::ffi::c_void, hover: HitTarget) {
    let app_icon = UI_CONTEXT.with(|context| {
        context
            .borrow()
            .as_ref()
            .map(|context| context.app_icon)
            .unwrap_or(ptr::null_mut())
    });
    if !app_icon.is_null() {
        unsafe { DrawIconEx(dc, 16, 10, app_icon, 26, 26, 0, ptr::null_mut(), DI_NORMAL) };
    }
    text_line(
        dc,
        "Farframe Tools",
        rect(52, 0, 190, TITLE_BAR_HEIGHT),
        14,
        FW_SEMIBOLD,
        TEXT_PRIMARY,
        DT_LEFT,
    );
    text_line(
        dc,
        "拖动窗口",
        rect(250, 0, 350, TITLE_BAR_HEIGHT),
        11,
        FW_NORMAL,
        rgb(0xA8, 0xB2, 0xC0),
        DT_CENTER,
    );
    if hover == HitTarget::Close {
        rounded_box(dc, close_rect(), 7, DANGER_SOFT, DANGER_SOFT);
    }
    text_line(
        dc,
        "×",
        rect(556, 0, 600, TITLE_BAR_HEIGHT),
        20,
        FW_NORMAL,
        if hover == HitTarget::Close {
            DANGER
        } else {
            TEXT_SECONDARY
        },
        DT_CENTER,
    );
}

fn draw_sidebar(dc: *mut core::ffi::c_void, page: Page, hover: HitTarget, state: UiSnapshot) {
    draw_nav_item(
        dc,
        rect(12, 62, 164, 102),
        "⌂",
        "FarframeTools",
        Page::Home,
        page,
        hover,
    );
    draw_nav_item(
        dc,
        rect(12, 108, 164, 148),
        "⚙",
        "全局设置",
        Page::GlobalSettings,
        page,
        hover,
    );
    draw_nav_item(
        dc,
        rect(12, 154, 164, 194),
        "◉",
        "虚拟触控板",
        Page::VirtualTouchpad,
        page,
        hover,
    );

    let connected = state.channel_connected;
    let status_bg = if connected {
        SUCCESS_SURFACE
    } else {
        WAIT_SURFACE
    };
    rounded_box(dc, rect(12, 332, 164, 386), 9, status_bg, status_bg);
    circle(
        dc,
        20,
        344,
        27,
        351,
        if connected { SUCCESS } else { WAIT_DOT },
    );
    text_line(
        dc,
        "Tools Agent 运行中",
        rect(32, 336, 154, 359),
        12,
        FW_SEMIBOLD,
        TEXT_PRIMARY,
        DT_LEFT,
    );
    text_line(
        dc,
        if connected {
            "后台通道已就绪"
        } else {
            "等待 RDP 连接"
        },
        rect(20, 357, 154, 379),
        11,
        FW_NORMAL,
        TEXT_SECONDARY,
        DT_LEFT,
    );
}

fn draw_nav_item(
    dc: *mut core::ffi::c_void,
    bounds: RECT,
    icon: &str,
    label: &str,
    item: Page,
    page: Page,
    hover: HitTarget,
) {
    let target = match item {
        Page::Home => HitTarget::Home,
        Page::GlobalSettings => HitTarget::GlobalSettings,
        Page::VirtualTouchpad => HitTarget::VirtualTouchpad,
    };
    let selected = page == item;
    if selected || hover == target {
        let background = if selected {
            SURFACE_SOFT
        } else {
            rgb(0xF1, 0xF5, 0xF9)
        };
        rounded_box(dc, bounds, 9, background, background);
    }
    let color = if selected { ACCENT } else { TEXT_MUTED };
    text_line(
        dc,
        icon,
        rect(22, bounds.top, 45, bounds.bottom),
        17,
        FW_NORMAL,
        color,
        DT_CENTER,
    );
    text_line(
        dc,
        label,
        rect(52, bounds.top, bounds.right - 4, bounds.bottom),
        14,
        if selected { FW_SEMIBOLD } else { FW_NORMAL },
        if selected {
            TEXT_PRIMARY
        } else {
            TEXT_SECONDARY
        },
        DT_LEFT,
    );
}

fn draw_heading(dc: *mut core::ffi::c_void, title: &str, description: &str) {
    text_line(
        dc,
        title,
        rect(198, 62, 578, 94),
        23,
        FW_SEMIBOLD,
        TEXT_PRIMARY,
        DT_LEFT,
    );
    text_line(
        dc,
        description,
        rect(198, 92, 578, 113),
        13,
        FW_NORMAL,
        TEXT_SECONDARY,
        DT_LEFT,
    );
}

fn draw_home(dc: *mut core::ffi::c_void, state: UiSnapshot) {
    draw_heading(dc, "Farframe Tools", "为 Farframe RDP 提供远程输入增强能力");
    let connected = state.channel_connected;
    rounded_box(
        dc,
        rect(198, 125, 578, 181),
        10,
        if connected {
            rgb(0xEA, 0xF8, 0xF2)
        } else {
            WAIT_SURFACE
        },
        if connected {
            rgb(0xCD, 0xEB, 0xDD)
        } else {
            BORDER
        },
    );
    text_line(
        dc,
        "Farframe RDP 连接状态",
        rect(212, 131, 420, 153),
        12,
        FW_NORMAL,
        TEXT_SECONDARY,
        DT_LEFT,
    );
    text_line(
        dc,
        if connected {
            "Tools 通道通信正常"
        } else {
            "正在等待 Tools 通道"
        },
        rect(212, 151, 430, 174),
        13,
        FW_SEMIBOLD,
        TEXT_PRIMARY,
        DT_LEFT,
    );
    circle(
        dc,
        496,
        148,
        504,
        156,
        if connected { SUCCESS } else { WAIT_DOT },
    );
    text_line(
        dc,
        if connected {
            "已连接"
        } else {
            "等待连接"
        },
        rect(510, 138, 566, 166),
        13,
        FW_NORMAL,
        if connected { SUCCESS } else { TEXT_SECONDARY },
        DT_LEFT,
    );

    draw_info_card(
        dc,
        rect(198, 194, 382, 360),
        "▣",
        "当前版本",
        env!("CARGO_PKG_VERSION"),
        "Farframe Tools 第一版",
        ACCENT,
    );
    draw_info_card(
        dc,
        rect(394, 194, 578, 360),
        "⌁",
        "Tools Agent",
        "运行中",
        "正在等待并维护 Tools 通道",
        SUCCESS,
    );
}

fn draw_info_card(
    dc: *mut core::ffi::c_void,
    bounds: RECT,
    icon: &str,
    title: &str,
    value: &str,
    detail: &str,
    color: COLORREF,
) {
    rounded_box(dc, bounds, 12, SURFACE, BORDER);
    let icon_background = if color == SUCCESS {
        SUCCESS_SURFACE
    } else {
        SURFACE_SOFT
    };
    rounded_box(
        dc,
        rect(
            bounds.left + 16,
            bounds.top + 16,
            bounds.left + 50,
            bounds.top + 50,
        ),
        9,
        icon_background,
        icon_background,
    );
    text_line(
        dc,
        icon,
        rect(
            bounds.left + 16,
            bounds.top + 16,
            bounds.left + 50,
            bounds.top + 50,
        ),
        17,
        FW_SEMIBOLD,
        color,
        DT_CENTER,
    );
    text_line(
        dc,
        title,
        rect(
            bounds.left + 60,
            bounds.top + 16,
            bounds.right - 12,
            bounds.top + 50,
        ),
        14,
        FW_SEMIBOLD,
        TEXT_PRIMARY,
        DT_LEFT,
    );
    text_line(
        dc,
        value,
        rect(
            bounds.left + 16,
            bounds.top + 68,
            bounds.right - 12,
            bounds.top + 96,
        ),
        18,
        FW_SEMIBOLD,
        if color == SUCCESS {
            SUCCESS
        } else {
            TEXT_PRIMARY
        },
        DT_LEFT,
    );
    text_line(
        dc,
        detail,
        rect(
            bounds.left + 16,
            bounds.top + 106,
            bounds.right - 12,
            bounds.bottom - 10,
        ),
        11,
        FW_NORMAL,
        TEXT_SECONDARY,
        DT_LEFT,
    );
}

fn draw_global_settings(dc: *mut core::ffi::c_void, hover: HitTarget, state: UiSnapshot) {
    draw_heading(dc, "全局设置", "管理 Farframe Tools 的通用行为");
    text_line(
        dc,
        "连接生命周期",
        rect(198, 126, 578, 148),
        13,
        FW_SEMIBOLD,
        TEXT_PRIMARY,
        DT_LEFT,
    );
    text_line(
        dc,
        "控制远程会话结束后的客户端行为",
        rect(198, 147, 578, 166),
        11,
        FW_NORMAL,
        TEXT_SECONDARY,
        DT_LEFT,
    );

    rounded_box(dc, rect(198, 178, 578, 306), 12, SURFACE, BORDER);
    rounded_box(dc, rect(214, 223, 252, 261), 10, SURFACE_SOFT, SURFACE_SOFT);
    text_line(
        dc,
        "⇥",
        rect(214, 223, 252, 261),
        19,
        FW_SEMIBOLD,
        ACCENT,
        DT_CENTER,
    );
    text_block(
        dc,
        "当远程 RDP 断开时，自动退出客户端\n程序",
        rect(260, 191, 524, 230),
        14,
        FW_SEMIBOLD,
        TEXT_PRIMARY,
    );
    text_block(
        dc,
        "开启后，远程会话断开将自动结束 Farframe Tools；关闭时程序继续驻留系统托盘。",
        rect(260, 233, 518, 284),
        11,
        FW_NORMAL,
        TEXT_SECONDARY,
    );
    draw_toggle(
        dc,
        rect(522, 230, 566, 254),
        state.auto_exit_on_disconnect,
        hover == HitTarget::AutoExitToggle,
    );
}

fn draw_virtual_touchpad(dc: *mut core::ffi::c_void, hover: HitTarget, state: UiSnapshot) {
    draw_heading(dc, "虚拟触控板", "控制远程会话的虚拟精确式触控板能力");
    let connected = state.channel_connected;
    rounded_box(dc, rect(198, 125, 578, 163), 9, WAIT_SURFACE, WAIT_SURFACE);
    text_line(
        dc,
        "◉",
        rect(210, 125, 232, 163),
        14,
        FW_NORMAL,
        TEXT_SECONDARY,
        DT_CENTER,
    );
    text_line(
        dc,
        "Tools Agent 连接状态",
        rect(236, 125, 382, 163),
        12,
        FW_SEMIBOLD,
        TEXT_PRIMARY,
        DT_LEFT,
    );
    circle(
        dc,
        415,
        141,
        423,
        149,
        if connected { SUCCESS } else { WAIT_DOT },
    );
    text_line(
        dc,
        if connected {
            "Farframe RDP 已连接"
        } else {
            "等待 Farframe RDP 连接"
        },
        rect(430, 125, 568, 163),
        12,
        FW_NORMAL,
        if connected { SUCCESS } else { TEXT_SECONDARY },
        DT_LEFT,
    );

    rounded_box(dc, rect(198, 176, 578, 304), 12, SURFACE, BORDER);
    rounded_box(dc, rect(214, 192, 252, 230), 10, SURFACE_SOFT, SURFACE_SOFT);
    text_line(
        dc,
        "↖",
        rect(214, 192, 252, 230),
        19,
        FW_SEMIBOLD,
        ACCENT,
        DT_CENTER,
    );
    text_line(
        dc,
        "虚拟触控板客户端",
        rect(263, 190, 480, 215),
        14,
        FW_SEMIBOLD,
        TEXT_PRIMARY,
        DT_LEFT,
    );
    circle(
        dc,
        263,
        217,
        269,
        223,
        if state.touchpad_enabled {
            SUCCESS
        } else {
            WAIT_DOT
        },
    );
    let enabled_label = if state.touchpad_enabled {
        if state.touchpad_client_running {
            "功能已启用 · 客户端运行中"
        } else {
            "功能已启用"
        }
    } else {
        "功能已禁用"
    };
    text_line(
        dc,
        enabled_label,
        rect(274, 209, 485, 231),
        11,
        FW_SEMIBOLD,
        if state.touchpad_enabled {
            SUCCESS
        } else {
            TEXT_SECONDARY
        },
        DT_LEFT,
    );
    draw_toggle(
        dc,
        rect(522, 197, 566, 221),
        state.touchpad_enabled,
        hover == HitTarget::TouchpadToggle,
    );
    text_block(
        dc,
        "启用后，Farframe Tools 将允许远程会话使用虚拟精确式触控板。关闭后，远程触控板手势将立即停止。",
        rect(214, 242, 560, 290),
        12,
        FW_NORMAL,
        TEXT_SECONDARY,
    );

    text_line(
        dc,
        "ⓘ",
        rect(198, 316, 220, 340),
        13,
        FW_NORMAL,
        TEXT_MUTED,
        DT_CENTER,
    );
    text_line(
        dc,
        "此设置只影响虚拟触控板客户端，不影响标准鼠标和滚轮输入。",
        rect(222, 316, 578, 340),
        11,
        FW_NORMAL,
        TEXT_MUTED,
        DT_LEFT,
    );
}

fn draw_toggle(dc: *mut core::ffi::c_void, bounds: RECT, enabled: bool, hovered: bool) {
    let track = if enabled {
        if hovered {
            rgb(0x0D, 0x5F, 0xAE)
        } else {
            ACCENT
        }
    } else if hovered {
        rgb(0x96, 0xA3, 0xB4)
    } else {
        rgb(0xAA, 0xB4, 0xC2)
    };
    rounded_box(dc, bounds, 12, track, track);
    let thumb_left = if enabled {
        bounds.right - 21
    } else {
        bounds.left + 3
    };
    circle(
        dc,
        thumb_left,
        bounds.top + 3,
        thumb_left + 18,
        bounds.bottom - 3,
        SURFACE,
    );
}

fn hit_test(x: i32, y: i32) -> HitTarget {
    if contains(close_rect(), x, y) {
        HitTarget::Close
    } else if contains(rect(12, 62, 164, 102), x, y) {
        HitTarget::Home
    } else if contains(rect(12, 108, 164, 148), x, y) {
        HitTarget::GlobalSettings
    } else if contains(rect(12, 154, 164, 194), x, y) {
        HitTarget::VirtualTouchpad
    } else if current_page() == Page::VirtualTouchpad && contains(rect(512, 187, 576, 231), x, y) {
        HitTarget::TouchpadToggle
    } else if current_page() == Page::GlobalSettings && contains(rect(512, 220, 576, 264), x, y) {
        HitTarget::AutoExitToggle
    } else {
        HitTarget::None
    }
}

fn close_rect() -> RECT {
    rect(562, 7, 594, 39)
}

fn current_dpi() -> u32 {
    UI_CONTEXT.with(|context| {
        context
            .borrow()
            .as_ref()
            .map(|context| context.dpi)
            .unwrap_or(BASE_DPI)
    })
}

fn current_page() -> Page {
    UI_CONTEXT.with(|context| {
        context
            .borrow()
            .as_ref()
            .map(|context| context.page)
            .unwrap_or(Page::Home)
    })
}

fn logical_point(point: POINT, dpi: u32) -> POINT {
    POINT {
        x: logical_for_dpi(point.x, dpi),
        y: logical_for_dpi(point.y, dpi),
    }
}

unsafe fn apply_window_region(window: HWND, dpi: u32) -> bool {
    let width = scale_for_dpi(WINDOW_WIDTH, dpi);
    let height = scale_for_dpi(WINDOW_HEIGHT, dpi);
    let diameter = scale_for_dpi(28, dpi);
    let region = unsafe { CreateRoundRectRgn(0, 0, width + 1, height + 1, diameter, diameter) };
    if region.is_null() {
        return false;
    }
    if unsafe { SetWindowRgn(window, region, 1) } == 0 {
        unsafe { DeleteObject(region) };
        return false;
    }
    true
}

fn draw_window_outline(dc: *mut core::ffi::c_void, pixel_width: i32, pixel_height: i32, dpi: u32) {
    let pen = unsafe { CreatePen(PS_SOLID, 1, WINDOW_OUTLINE) };
    let brush = unsafe { GetStockObject(NULL_BRUSH) };
    let old_pen = unsafe { SelectObject(dc, pen) };
    let old_brush = unsafe { SelectObject(dc, brush) };
    let diameter = scale_for_dpi(28, dpi);
    unsafe {
        RoundRect(dc, 0, 0, pixel_width, pixel_height, diameter, diameter);
        SelectObject(dc, old_brush);
        SelectObject(dc, old_pen);
        DeleteObject(pen);
    }
}

fn point_from_lparam(lparam: LPARAM) -> POINT {
    POINT {
        x: (lparam as u32 & 0xffff) as u16 as i16 as i32,
        y: ((lparam as u32 >> 16) & 0xffff) as u16 as i16 as i32,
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

fn rect(left: i32, top: i32, right: i32, bottom: i32) -> RECT {
    RECT {
        left,
        top,
        right,
        bottom,
    }
}

fn contains(bounds: RECT, x: i32, y: i32) -> bool {
    x >= bounds.left && x < bounds.right && y >= bounds.top && y < bounds.bottom
}

const fn rgb(red: u8, green: u8, blue: u8) -> COLORREF {
    red as u32 | ((green as u32) << 8) | ((blue as u32) << 16)
}

fn fill(dc: *mut core::ffi::c_void, bounds: RECT, color: COLORREF) {
    let brush = unsafe { CreateSolidBrush(color) };
    unsafe {
        FillRect(dc, &bounds, brush);
        DeleteObject(brush);
    }
}

fn rounded_box(
    dc: *mut core::ffi::c_void,
    bounds: RECT,
    radius: i32,
    fill_color: COLORREF,
    border_color: COLORREF,
) {
    let brush = unsafe { CreateSolidBrush(fill_color) };
    let pen = unsafe { CreatePen(PS_SOLID, 1, border_color) };
    let old_brush = unsafe { SelectObject(dc, brush) };
    let old_pen = unsafe { SelectObject(dc, pen) };
    unsafe {
        RoundRect(
            dc,
            bounds.left,
            bounds.top,
            bounds.right,
            bounds.bottom,
            radius * 2,
            radius * 2,
        );
        SelectObject(dc, old_pen);
        SelectObject(dc, old_brush);
        DeleteObject(pen);
        DeleteObject(brush);
    }
}

fn circle(
    dc: *mut core::ffi::c_void,
    left: i32,
    top: i32,
    right: i32,
    bottom: i32,
    color: COLORREF,
) {
    let brush = unsafe { CreateSolidBrush(color) };
    let pen = unsafe { CreatePen(PS_SOLID, 1, color) };
    let old_brush = unsafe { SelectObject(dc, brush) };
    let old_pen = unsafe { SelectObject(dc, pen) };
    unsafe {
        Ellipse(dc, left, top, right, bottom);
        SelectObject(dc, old_pen);
        SelectObject(dc, old_brush);
        DeleteObject(pen);
        DeleteObject(brush);
    }
}

fn text_line(
    dc: *mut core::ffi::c_void,
    value: &str,
    mut bounds: RECT,
    size: i32,
    weight: u32,
    color: COLORREF,
    alignment: u32,
) {
    let font_name = wide("Microsoft YaHei UI");
    let font = unsafe {
        CreateFontW(
            -size,
            0,
            0,
            0,
            weight as i32,
            0,
            0,
            0,
            DEFAULT_CHARSET.into(),
            OUT_DEFAULT_PRECIS.into(),
            0,
            5,
            0,
            font_name.as_ptr(),
        )
    };
    let old_font = unsafe { SelectObject(dc, font) };
    let value = value.encode_utf16().collect::<Vec<_>>();
    unsafe {
        SetBkMode(dc, TRANSPARENT as i32);
        SetTextColor(dc, color);
        DrawTextW(
            dc,
            value.as_ptr(),
            value.len() as i32,
            &mut bounds,
            DT_SINGLELINE | DT_VCENTER | DT_NOPREFIX | alignment,
        );
        SelectObject(dc, old_font);
        DeleteObject(font);
    }
}

fn text_block(
    dc: *mut core::ffi::c_void,
    value: &str,
    mut bounds: RECT,
    size: i32,
    weight: u32,
    color: COLORREF,
) {
    let font_name = wide("Microsoft YaHei UI");
    let font = unsafe {
        CreateFontW(
            -size,
            0,
            0,
            0,
            weight as i32,
            0,
            0,
            0,
            DEFAULT_CHARSET.into(),
            OUT_DEFAULT_PRECIS.into(),
            0,
            5,
            0,
            font_name.as_ptr(),
        )
    };
    let old_font = unsafe { SelectObject(dc, font) };
    let value = value.encode_utf16().collect::<Vec<_>>();
    unsafe {
        SetBkMode(dc, TRANSPARENT as i32);
        SetTextColor(dc, color);
        DrawTextW(
            dc,
            value.as_ptr(),
            value.len() as i32,
            &mut bounds,
            DT_WORDBREAK | DT_NOPREFIX,
        );
        SelectObject(dc, old_font);
        DeleteObject(font);
    }
}

#[allow(dead_code)]
fn draw_line(dc: *mut core::ffi::c_void, from: POINT, to: POINT, color: COLORREF) {
    let pen = unsafe { CreatePen(PS_SOLID, 1, color) };
    let old_pen = unsafe { SelectObject(dc, pen) };
    unsafe {
        MoveToEx(dc, from.x, from.y, ptr::null_mut());
        LineTo(dc, to.x, to.y);
        SelectObject(dc, old_pen);
        DeleteObject(pen);
    }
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
