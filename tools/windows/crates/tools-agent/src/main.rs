#[cfg_attr(not(target_os = "windows"), allow(dead_code))]
mod protocol;

use std::env;
#[cfg(target_os = "windows")]
use std::ffi::{CString, c_char, c_void};
use std::process::ExitCode;
#[cfg(target_os = "windows")]
use std::ptr;
#[cfg(target_os = "windows")]
use std::thread;
#[cfg(target_os = "windows")]
use std::time::Duration;

use protocol::CHANNEL_NAME;
#[cfg(target_os = "windows")]
use protocol::{
    CHANNEL_PDU_BYTES, MAX_CONTACTS, MAX_MESSAGE_BYTES, SUPPORTED_CAPABILITIES,
    decode_channel_chunk, decode_hello_ack, encode_hello,
};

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
    fn GetLastError() -> u32;
}

#[cfg(target_os = "windows")]
struct Channel(*mut c_void);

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
fn serve_once() -> Result<(), String> {
    let channel = Channel::open().map_err(|error| format!("open-error-{error}"))?;
    let hello = encode_hello(parsed_version(), SUPPORTED_CAPABILITIES, MAX_CONTACTS);
    channel
        .write(&hello)
        .map_err(|error| format!("hello-write-error-{error}"))?;
    let response = channel
        .read(5_000)
        .map_err(|error| format!("hello-{error}"))?
        .ok_or_else(|| "hello-timeout".to_owned())?;
    let ack = decode_hello_ack(&response).map_err(str::to_owned)?;
    println!(
        "state=ready protocol=1.0 capabilities={}",
        ack.accepted_capabilities
    );
    loop {
        match channel.read(1_000) {
            Ok(None) => {}
            Ok(Some(_)) => return Err("unexpected-message".to_owned()),
            Err(error) => return Err(format!("channel-closed-{error}")),
        }
    }
}

#[cfg(target_os = "windows")]
fn run_agent() -> ExitCode {
    loop {
        match serve_once() {
            Ok(()) => unreachable!("the channel loop only exits on an error"),
            Err(error) => eprintln!("Farframe Tools channel unavailable: {error}"),
        }
        thread::sleep(Duration::from_secs(1));
    }
}

#[cfg(not(target_os = "windows"))]
fn run_agent() -> ExitCode {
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
        Some("run") => run_agent(),
        _ => {
            eprintln!("usage: farframe-tools-agent.exe [--version|status|run]");
            ExitCode::from(2)
        }
    }
}
