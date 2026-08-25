use std::mem::size_of;
use std::ptr;

use windows_sys::Win32::System::Registry::{
    HKEY_CURRENT_USER, REG_DWORD, RRF_RT_REG_DWORD, RegGetValueW, RegSetKeyValueW,
};

const ERROR_SUCCESS: u32 = 0;
const ERROR_FILE_NOT_FOUND: u32 = 2;
const SETTINGS_KEY: &str = "Software\\Farframe\\Tools";
const AUTO_EXIT_VALUE: &str = "AutoExitOnRdpDisconnect";

pub(crate) fn load_auto_exit_on_disconnect() -> Result<bool, String> {
    let key = wide(SETTINGS_KEY);
    let value_name = wide(AUTO_EXIT_VALUE);
    let mut value = 0_u32;
    let mut size = size_of::<u32>() as u32;
    let result = unsafe {
        RegGetValueW(
            HKEY_CURRENT_USER,
            key.as_ptr(),
            value_name.as_ptr(),
            RRF_RT_REG_DWORD,
            ptr::null_mut(),
            (&mut value as *mut u32).cast(),
            &mut size,
        )
    };
    match result {
        ERROR_SUCCESS => Ok(value != 0),
        ERROR_FILE_NOT_FOUND => Ok(false),
        error => Err(format!("settings-read-error-{error}")),
    }
}

pub(crate) fn store_auto_exit_on_disconnect(enabled: bool) -> Result<(), String> {
    let key = wide(SETTINGS_KEY);
    let value_name = wide(AUTO_EXIT_VALUE);
    let value = u32::from(enabled);
    let result = unsafe {
        RegSetKeyValueW(
            HKEY_CURRENT_USER,
            key.as_ptr(),
            value_name.as_ptr(),
            REG_DWORD,
            (&value as *const u32).cast(),
            size_of::<u32>() as u32,
        )
    };
    if result == ERROR_SUCCESS {
        Ok(())
    } else {
        Err(format!("settings-write-error-{result}"))
    }
}

fn wide(value: &str) -> Vec<u16> {
    value.encode_utf16().chain(Some(0)).collect()
}
