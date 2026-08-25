#![cfg_attr(target_os = "windows", windows_subsystem = "windows")]

#[cfg_attr(not(target_os = "windows"), allow(dead_code))]
mod protocol;
#[cfg(target_os = "windows")]
mod reconnect_task;
#[cfg(target_os = "windows")]
mod settings;
#[cfg(target_os = "windows")]
mod tray;
mod ui_state;

use std::env;
#[cfg(target_os = "windows")]
use std::ffi::{CString, c_char, c_void};
#[cfg(target_os = "windows")]
use std::io::Write;
#[cfg(target_os = "windows")]
use std::path::PathBuf;
use std::process::ExitCode;
#[cfg(target_os = "windows")]
use std::process::{Child, ChildStdin, Command, Stdio};
#[cfg(target_os = "windows")]
use std::ptr;
#[cfg(target_os = "windows")]
use std::sync::Arc;
#[cfg(target_os = "windows")]
use std::thread;
#[cfg(target_os = "windows")]
use std::time::Duration;

use protocol::CHANNEL_NAME;
#[cfg(target_os = "windows")]
use protocol::{
    CAPABILITY_TOUCH_INJECTION, CHANNEL_PDU_BYTES, MAX_CONTACTS, MAX_MESSAGE_BYTES,
    SUPPORTED_CAPABILITIES, decode_channel_chunk, decode_hello_ack, decode_touch_frame,
    encode_hello,
};
#[cfg(target_os = "windows")]
use ui_state::{UiState, should_exit_after_rdp_disconnect};

const PRODUCT_NAME: &str = "Farframe Tools Agent";
#[cfg(target_os = "windows")]
const WTS_CURRENT_SESSION: u32 = u32::MAX;
#[cfg(target_os = "windows")]
const WTS_CHANNEL_OPTION_DYNAMIC: u32 = 0x0000_0001;
#[cfg(target_os = "windows")]
const WTS_CHANNEL_OPTION_DYNAMIC_PRI_HIGH: u32 = 0x0000_0004;
#[cfg(target_os = "windows")]
const ERROR_TIMEOUT: u32 = 1460;
#[cfg(target_os = "windows")]
const ERROR_IO_INCOMPLETE: u32 = 996;
#[cfg(target_os = "windows")]
const ERROR_ALREADY_EXISTS: u32 = 183;
#[cfg(target_os = "windows")]
const EVENT_MODIFY_STATE: u32 = 0x0002;
#[cfg(target_os = "windows")]
const SYNCHRONIZE: u32 = 0x0010_0000;
#[cfg(target_os = "windows")]
const WAIT_OBJECT_0: u32 = 0;
#[cfg(target_os = "windows")]
const STOP_EVENT_NAME: &str = "Local\\FarframeToolsAgentStop-v1";
#[cfg(target_os = "windows")]
const OPEN_EVENT_NAME: &str = "Local\\FarframeToolsAgentOpen-v1";

#[cfg(target_os = "windows")]
#[link(name = "Wtsapi32")]
unsafe extern "system" {
    fn WTSVirtualChannelOpenEx(session_id: u32, name: *mut c_char, flags: u32) -> *mut c_void;
    fn WTSVirtualChannelWrite(
        channel: *mut c_void,
        buffer: *const c_char,
        length: u32,
        written: *mut u32,
    ) -> i32;
    fn WTSVirtualChannelRead(
        channel: *mut c_void,
        timeout: u32,
        buffer: *mut c_char,
        length: u32,
        read: *mut u32,
    ) -> i32;
    fn WTSVirtualChannelClose(channel: *mut c_void) -> i32;
}

#[cfg(target_os = "windows")]
#[link(name = "Kernel32")]
unsafe extern "system" {
    fn CloseHandle(handle: *mut c_void) -> i32;
    fn CreateEventW(
        event_attributes: *const c_void,
        manual_reset: i32,
        initial_state: i32,
        name: *const u16,
    ) -> *mut c_void;
    fn GetLastError() -> u32;
    fn OpenEventW(desired_access: u32, inherit_handle: i32, name: *const u16) -> *mut c_void;
    fn SetEvent(event: *mut c_void) -> i32;
    fn WaitForSingleObject(handle: *mut c_void, milliseconds: u32) -> u32;
}

#[cfg(target_os = "windows")]
struct Channel(*mut c_void);

#[cfg(target_os = "windows")]
struct StopEvent(*mut c_void);

#[cfg(target_os = "windows")]
struct OpenEvent(*mut c_void);

#[cfg(target_os = "windows")]
impl OpenEvent {
    fn name() -> Vec<u16> {
        OPEN_EVENT_NAME.encode_utf16().chain(Some(0)).collect()
    }

    fn create() -> Result<Self, String> {
        let name = Self::name();
        let handle = unsafe { CreateEventW(ptr::null(), 0, 0, name.as_ptr()) };
        if handle.is_null() {
            Err(format!("open-event-create-error-{}", unsafe {
                GetLastError()
            }))
        } else {
            Ok(Self(handle))
        }
    }

    fn request_existing() -> Result<bool, String> {
        let name = Self::name();
        let handle = unsafe { OpenEventW(EVENT_MODIFY_STATE, 0, name.as_ptr()) };
        if handle.is_null() {
            return Ok(false);
        }
        if unsafe { SetEvent(handle) } == 0 {
            let error = unsafe { GetLastError() };
            unsafe { CloseHandle(handle) };
            return Err(format!("open-event-signal-error-{error}"));
        }
        unsafe { CloseHandle(handle) };
        Ok(true)
    }

    fn signal(&self) -> Result<(), String> {
        if unsafe { SetEvent(self.0) } == 0 {
            Err(format!("open-event-signal-error-{}", unsafe {
                GetLastError()
            }))
        } else {
            Ok(())
        }
    }

    fn existing_is_signaled() -> bool {
        let name = Self::name();
        let handle = unsafe { OpenEventW(SYNCHRONIZE, 0, name.as_ptr()) };
        if handle.is_null() {
            return false;
        }
        let signaled = (unsafe { WaitForSingleObject(handle, 0) }) == WAIT_OBJECT_0;
        unsafe { CloseHandle(handle) };
        signaled
    }
}

#[cfg(target_os = "windows")]
impl Drop for OpenEvent {
    fn drop(&mut self) {
        if !self.0.is_null() {
            unsafe { CloseHandle(self.0) };
            self.0 = ptr::null_mut();
        }
    }
}

#[cfg(target_os = "windows")]
impl StopEvent {
    fn name() -> Vec<u16> {
        STOP_EVENT_NAME.encode_utf16().chain(Some(0)).collect()
    }

    fn create() -> Result<Self, String> {
        let name = Self::name();
        let handle = unsafe { CreateEventW(ptr::null(), 1, 0, name.as_ptr()) };
        if handle.is_null() {
            return Err(format!("stop-event-create-error-{}", unsafe {
                GetLastError()
            }));
        }
        if unsafe { GetLastError() } == ERROR_ALREADY_EXISTS {
            unsafe { CloseHandle(handle) };
            return Err("agent-already-running".to_owned());
        }
        Ok(Self(handle))
    }

    fn request_existing() -> Result<(), String> {
        let name = Self::name();
        let handle = unsafe { OpenEventW(EVENT_MODIFY_STATE, 0, name.as_ptr()) };
        if handle.is_null() {
            return Ok(());
        }
        if unsafe { SetEvent(handle) } == 0 {
            let error = unsafe { GetLastError() };
            unsafe { CloseHandle(handle) };
            return Err(format!("stop-event-signal-error-{error}"));
        }
        unsafe { CloseHandle(handle) };
        Ok(())
    }

    fn signal_existing() -> Result<(), String> {
        Self::request_existing()?;
        let name = Self::name();
        for _ in 0..140 {
            let existing = unsafe { OpenEventW(SYNCHRONIZE, 0, name.as_ptr()) };
            if existing.is_null() {
                return Ok(());
            }
            unsafe { CloseHandle(existing) };
            thread::sleep(Duration::from_millis(50));
        }
        Err("agent-stop-timeout".to_owned())
    }

    fn is_signaled(&self) -> bool {
        (unsafe { WaitForSingleObject(self.0, 0) }) == WAIT_OBJECT_0
    }

    fn signal(&self) -> Result<(), String> {
        if unsafe { SetEvent(self.0) } == 0 {
            Err(format!("stop-event-signal-error-{}", unsafe {
                GetLastError()
            }))
        } else {
            Ok(())
        }
    }

    fn existing_is_signaled() -> bool {
        let name = Self::name();
        let handle = unsafe { OpenEventW(SYNCHRONIZE, 0, name.as_ptr()) };
        if handle.is_null() {
            return true;
        }
        let signaled = (unsafe { WaitForSingleObject(handle, 0) }) == WAIT_OBJECT_0;
        unsafe { CloseHandle(handle) };
        signaled
    }
}

#[cfg(target_os = "windows")]
fn request_agent_stop() -> Result<(), String> {
    StopEvent::request_existing()
}

#[cfg(target_os = "windows")]
fn agent_stop_requested() -> bool {
    StopEvent::existing_is_signaled()
}

#[cfg(target_os = "windows")]
fn agent_open_requested() -> bool {
    OpenEvent::existing_is_signaled()
}

#[cfg(target_os = "windows")]
impl Drop for StopEvent {
    fn drop(&mut self) {
        if !self.0.is_null() {
            unsafe { CloseHandle(self.0) };
            self.0 = ptr::null_mut();
        }
    }
}

#[cfg(target_os = "windows")]
struct TouchpadClient {
    child: Child,
    input: Option<ChildStdin>,
}

#[cfg(target_os = "windows")]
impl TouchpadClient {
    fn launch() -> Result<Self, String> {
        let executable = env::current_exe().map_err(|_| "client-path-unavailable")?;
        let directory = executable.parent().ok_or("client-directory-unavailable")?;
        let path: PathBuf = directory.join("farframe-tools-touchpad-client.exe");
        let mut child = Command::new(path)
            .stdin(Stdio::piped())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .map_err(|error| {
                format!("client-launch-error-{}", error.raw_os_error().unwrap_or(0))
            })?;
        let input = child.stdin.take().ok_or("client-stdin-unavailable")?;
        Ok(Self {
            child,
            input: Some(input),
        })
    }

    fn send(&mut self, message: &[u8]) -> Result<(), String> {
        let _ = decode_touch_frame(message).map_err(str::to_owned)?;
        if let Some(status) = self.child.try_wait().map_err(|_| "client-status-error")? {
            return Err(format!("client-exited-{}", status.code().unwrap_or(-1)));
        }
        let length = u32::try_from(message.len()).map_err(|_| "client-message-too-large")?;
        let input = self.input.as_mut().ok_or("client-stdin-closed")?;
        input
            .write_all(&length.to_le_bytes())
            .map_err(|_| "client-write-error")?;
        input.write_all(message).map_err(|_| "client-write-error")?;
        input.flush().map_err(|_| "client-write-error".to_owned())
    }
}

#[cfg(target_os = "windows")]
impl Drop for TouchpadClient {
    fn drop(&mut self) {
        self.input.take();
        for _ in 0..50 {
            if self.child.try_wait().ok().flatten().is_some() {
                return;
            }
            thread::sleep(Duration::from_millis(10));
        }
        if self.child.try_wait().ok().flatten().is_none() {
            // The stdin EOF path normally releases contacts and destroys the
            // synthetic device. Forced termination is only the bounded fallback.
            let _ = self.child.kill();
        }
        let _ = self.child.wait();
    }
}

#[cfg(target_os = "windows")]
impl Channel {
    fn open() -> Result<Self, u32> {
        let name = CString::new(CHANNEL_NAME).expect("static channel name contains no NUL");
        let handle = unsafe {
            WTSVirtualChannelOpenEx(
                WTS_CURRENT_SESSION,
                name.as_ptr().cast_mut(),
                WTS_CHANNEL_OPTION_DYNAMIC | WTS_CHANNEL_OPTION_DYNAMIC_PRI_HIGH,
            )
        };
        if handle.is_null() {
            return Err(unsafe { GetLastError() });
        }
        Ok(Self(handle))
    }

    fn write(&self, bytes: &[u8]) -> Result<(), u32> {
        let length = u32::try_from(bytes.len()).map_err(|_| 87_u32)?;
        let mut written = 0_u32;
        let succeeded =
            unsafe { WTSVirtualChannelWrite(self.0, bytes.as_ptr().cast(), length, &mut written) };
        if succeeded == 0 {
            return Err(unsafe { GetLastError() });
        }
        if written != length {
            return Err(29);
        }
        Ok(())
    }

    fn read_chunk(&self, timeout_ms: u32) -> Result<Option<Vec<u8>>, u32> {
        let mut buffer = [0_u8; CHANNEL_PDU_BYTES];
        let mut read = 0_u32;
        let succeeded = unsafe {
            WTSVirtualChannelRead(
                self.0,
                timeout_ms,
                buffer.as_mut_ptr().cast(),
                buffer.len() as u32,
                &mut read,
            )
        };
        if succeeded == 0 {
            let error = unsafe { GetLastError() };
            return if error == ERROR_TIMEOUT || error == ERROR_IO_INCOMPLETE {
                Ok(None)
            } else {
                Err(error)
            };
        }
        if read == 0 {
            return Err(109);
        }
        if read > buffer.len() as u32 {
            return Err(234);
        }
        let length = usize::try_from(read).map_err(|_| 87_u32)?;
        Ok(Some(buffer[..length].to_vec()))
    }

    fn read(&self, timeout_ms: u32) -> Result<Option<Vec<u8>>, String> {
        let Some(first_bytes) = self
            .read_chunk(timeout_ms)
            .map_err(|error| format!("read-error-{error}"))?
        else {
            return Ok(None);
        };
        let first_chunk = decode_channel_chunk(&first_bytes).map_err(str::to_owned)?;
        if !first_chunk.first {
            return Err("channel-message-missing-first".to_owned());
        }
        let mut message = first_chunk.payload.to_vec();
        if message.len() > MAX_MESSAGE_BYTES {
            return Err("channel-message-too-large".to_owned());
        }
        if first_chunk.last {
            return Ok(Some(message));
        }

        loop {
            let bytes = self
                .read_chunk(timeout_ms)
                .map_err(|error| format!("read-error-{error}"))?
                .ok_or_else(|| "channel-message-timeout".to_owned())?;
            let chunk = decode_channel_chunk(&bytes).map_err(str::to_owned)?;
            if chunk.first {
                return Err("channel-message-repeated-first".to_owned());
            }
            if message.len().saturating_add(chunk.payload.len()) > MAX_MESSAGE_BYTES {
                return Err("channel-message-too-large".to_owned());
            }
            message.extend_from_slice(chunk.payload);
            if chunk.last {
                return Ok(Some(message));
            }
        }
    }
}

#[cfg(target_os = "windows")]
impl Drop for Channel {
    fn drop(&mut self) {
        if !self.0.is_null() {
            unsafe {
                WTSVirtualChannelClose(self.0);
            }
            self.0 = ptr::null_mut();
        }
    }
}

#[cfg(target_os = "windows")]
fn parsed_version() -> (u16, u16, u16) {
    let mut parts = env!("CARGO_PKG_VERSION").split('.');
    (
        parts
            .next()
            .and_then(|value| value.parse().ok())
            .unwrap_or(0),
        parts
            .next()
            .and_then(|value| value.parse().ok())
            .unwrap_or(0),
        parts
            .next()
            .and_then(|value| value.parse().ok())
            .unwrap_or(0),
    )
}

#[cfg(target_os = "windows")]
struct SessionUiGuard(Arc<UiState>);

#[cfg(target_os = "windows")]
impl Drop for SessionUiGuard {
    fn drop(&mut self) {
        self.0.set_touchpad_client_running(false);
        self.0.set_channel_connected(false);
    }
}

#[cfg(target_os = "windows")]
enum ServeOnceResult {
    StopRequested,
    ChannelDisconnected(String),
    Failed(String),
}

#[cfg(target_os = "windows")]
fn serve_once(stop_event: &StopEvent, ui_state: &Arc<UiState>) -> ServeOnceResult {
    ui_state.set_channel_connected(false);
    ui_state.set_touchpad_client_running(false);
    let channel = match Channel::open() {
        Ok(channel) => channel,
        Err(error) => return ServeOnceResult::Failed(format!("open-error-{error}")),
    };
    let hello = encode_hello(parsed_version(), SUPPORTED_CAPABILITIES, MAX_CONTACTS);
    if let Err(error) = channel.write(&hello) {
        return ServeOnceResult::Failed(format!("hello-write-error-{error}"));
    }
    let response = match channel.read(5_000) {
        Ok(Some(response)) => response,
        Ok(None) => return ServeOnceResult::Failed("hello-timeout".to_owned()),
        Err(error) => return ServeOnceResult::Failed(format!("hello-{error}")),
    };
    let ack = match decode_hello_ack(&response) {
        Ok(ack) => ack,
        Err(error) => return ServeOnceResult::Failed(error.to_owned()),
    };
    println!(
        "state=ready protocol=1.0 capabilities={}",
        ack.accepted_capabilities
    );
    if ack.accepted_capabilities & CAPABILITY_TOUCH_INJECTION == 0 {
        return ServeOnceResult::Failed("touch-injection-capability-rejected".to_owned());
    }
    ui_state.set_channel_connected(true);
    let _ui_guard = SessionUiGuard(Arc::clone(ui_state));
    let mut touchpad: Option<TouchpadClient> = None;
    loop {
        if stop_event.is_signaled() {
            return ServeOnceResult::StopRequested;
        }
        let enabled = ui_state.snapshot().touchpad_enabled;
        if enabled && touchpad.is_none() {
            touchpad = match TouchpadClient::launch() {
                Ok(client) => Some(client),
                Err(error) => return ServeOnceResult::Failed(error),
            };
            ui_state.set_touchpad_client_running(true);
        } else if !enabled && touchpad.is_some() {
            touchpad.take();
            ui_state.set_touchpad_client_running(false);
        }
        match channel.read(250) {
            Ok(None) => {}
            Ok(Some(message)) => {
                if let Some(client) = touchpad.as_mut() {
                    if let Err(error) = client.send(&message) {
                        return ServeOnceResult::Failed(error);
                    }
                }
            }
            Err(error) => {
                return ServeOnceResult::ChannelDisconnected(format!("channel-closed-{error}"));
            }
        }
    }
}

#[cfg(target_os = "windows")]
fn run_agent(
    already_running_is_success: bool,
    ensure_reconnect_task: bool,
    show_on_start: bool,
) -> ExitCode {
    let stop_event = match StopEvent::create() {
        Ok(event) => event,
        Err(error) if already_running_is_success && error == "agent-already-running" => {
            return ExitCode::SUCCESS;
        }
        Err(error) => {
            eprintln!("Farframe Tools could not start: {error}");
            return ExitCode::from(1);
        }
    };
    let _open_event = match OpenEvent::create() {
        Ok(event) => event,
        Err(error) => {
            eprintln!("Farframe Tools could not create its activation event: {error}");
            return ExitCode::from(1);
        }
    };
    if show_on_start {
        if let Err(error) = _open_event.signal() {
            eprintln!("Farframe Tools could not request its initial window: {error}");
            return ExitCode::from(1);
        }
    }
    if ensure_reconnect_task {
        if let Err(error) = reconnect_task::register() {
            eprintln!("Farframe Tools could not register its reconnect task: {error}");
        }
    }
    let ui_state = Arc::new(UiState::new());
    match settings::load_auto_exit_on_disconnect() {
        Ok(enabled) => ui_state.set_auto_exit_on_disconnect(enabled),
        Err(error) => eprintln!("Farframe Tools could not read its settings: {error}"),
    }
    let tray = match tray::start(Arc::clone(&ui_state)) {
        Ok(tray) => tray,
        Err(error) => {
            eprintln!("Farframe Tools could not start its tray icon: {error}");
            return ExitCode::from(1);
        }
    };
    loop {
        match serve_once(&stop_event, &ui_state) {
            ServeOnceResult::StopRequested => {
                tray.wait();
                return ExitCode::SUCCESS;
            }
            ServeOnceResult::ChannelDisconnected(error)
                if should_exit_after_rdp_disconnect(
                    ui_state.snapshot().auto_exit_on_disconnect,
                    true,
                ) =>
            {
                eprintln!("Farframe Tools is exiting after RDP disconnect: {error}");
                if let Err(stop_error) = stop_event.signal() {
                    eprintln!("Farframe Tools could not stop its tray icon: {stop_error}");
                    return ExitCode::from(1);
                }
                tray.wait();
                return ExitCode::SUCCESS;
            }
            ServeOnceResult::ChannelDisconnected(error) | ServeOnceResult::Failed(error) => {
                eprintln!("Farframe Tools channel unavailable: {error}");
            }
        }
        for _ in 0..10 {
            if stop_event.is_signaled() {
                tray.wait();
                return ExitCode::SUCCESS;
            }
            thread::sleep(Duration::from_millis(100));
        }
    }
}

#[cfg(target_os = "windows")]
fn open_agent() -> ExitCode {
    match OpenEvent::request_existing() {
        Ok(true) => ExitCode::SUCCESS,
        Ok(false) => run_agent(false, true, true),
        Err(error) => {
            eprintln!("Farframe Tools could not activate its existing window: {error}");
            ExitCode::from(1)
        }
    }
}

#[cfg(not(target_os = "windows"))]
fn run_agent(
    _already_running_is_success: bool,
    _ensure_reconnect_task: bool,
    _show_on_start: bool,
) -> ExitCode {
    eprintln!("Farframe Tools Agent can only run on Windows");
    ExitCode::from(1)
}

fn main() -> ExitCode {
    let mut arguments = env::args().skip(1);
    match arguments.next().as_deref() {
        Some("--version" | "version") => {
            println!("{PRODUCT_NAME} {}", env!("CARGO_PKG_VERSION"));
            ExitCode::SUCCESS
        }
        Some("status") => {
            println!(
                "product={PRODUCT_NAME}\nversion={}\nchannel={}",
                env!("CARGO_PKG_VERSION"),
                CHANNEL_NAME
            );
            ExitCode::SUCCESS
        }
        Some("run") => run_agent(false, true, false),
        #[cfg(target_os = "windows")]
        Some("open") => open_agent(),
        #[cfg(target_os = "windows")]
        Some("ensure-running") => run_agent(true, false, false),
        #[cfg(target_os = "windows")]
        None => open_agent(),
        #[cfg(target_os = "windows")]
        Some("register-reconnect-task") => match reconnect_task::register() {
            Ok(()) => ExitCode::SUCCESS,
            Err(error) => {
                eprintln!("Farframe Tools could not register its reconnect task: {error}");
                ExitCode::from(1)
            }
        },
        #[cfg(target_os = "windows")]
        Some("unregister-reconnect-task") => match reconnect_task::unregister() {
            Ok(()) => ExitCode::SUCCESS,
            Err(error) => {
                eprintln!("Farframe Tools could not unregister its reconnect task: {error}");
                ExitCode::from(1)
            }
        },
        #[cfg(target_os = "windows")]
        Some("stop") => match StopEvent::signal_existing() {
            Ok(()) => ExitCode::SUCCESS,
            Err(error) => {
                eprintln!("Farframe Tools could not stop: {error}");
                ExitCode::from(1)
            }
        },
        _ => {
            eprintln!(
                "usage: farframe-tools-agent.exe [--version|status|run|open|ensure-running|stop|register-reconnect-task|unregister-reconnect-task]"
            );
            ExitCode::from(2)
        }
    }
}
