use serde::Serialize;

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct WindowsPermissionsStatus {
    pub microphone_allowed: bool,
    pub hotkey_hook_active: bool,
    pub clipboard_ready: bool,
    pub running_exe_path: String,
    pub speech_pack_note: String,
}

pub fn check_microphone_privacy_allowed(has_input_devices: bool) -> bool {
    #[cfg(windows)]
    {
        use std::ffi::OsStr;
        use std::os::windows::ffi::OsStrExt;
        use windows_sys::Win32::Foundation::ERROR_SUCCESS;
        use windows_sys::Win32::System::Registry::{
            RegCloseKey, RegOpenKeyExW, RegQueryValueExW, HKEY, HKEY_CURRENT_USER, KEY_READ,
        };

        let check_subkey = |subkey: &str| -> Option<bool> {
            let wide_sub: Vec<u16> = OsStr::new(subkey).encode_wide().chain(std::iter::once(0)).collect();
            let wide_val: Vec<u16> = OsStr::new("Value").encode_wide().chain(std::iter::once(0)).collect();
            unsafe {
                let mut hkey: HKEY = std::ptr::null_mut();
                if RegOpenKeyExW(HKEY_CURRENT_USER, wide_sub.as_ptr(), 0, KEY_READ, &mut hkey) != ERROR_SUCCESS {
                    return None;
                }
                let mut buf = [0u16; 64];
                let mut byte_len = (buf.len() * 2) as u32;
                let status = RegQueryValueExW(
                    hkey,
                    wide_val.as_ptr(),
                    std::ptr::null_mut(),
                    std::ptr::null_mut(),
                    buf.as_mut_ptr() as *mut u8,
                    &mut byte_len,
                );
                RegCloseKey(hkey);
                if status == ERROR_SUCCESS {
                    let u16_len = (byte_len as usize / 2).min(buf.len());
                    let raw = String::from_utf16_lossy(&buf[..u16_len]);
                    let trimmed = raw.trim_end_matches('\0').trim();
                    return Some(trimmed.eq_ignore_ascii_case("Allow"));
                }
                None
            }
        };

        let global_ok = check_subkey(
            "SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\CapabilityAccessManager\\ConsentStore\\microphone",
        )
        .unwrap_or(true);
        let desktop_ok = check_subkey(
            "SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\CapabilityAccessManager\\ConsentStore\\microphone\\NonPackaged",
        )
        .unwrap_or(true);
        return global_ok && desktop_ok && has_input_devices;
    }
    #[cfg(not(windows))]
    {
        has_input_devices
    }
}

pub fn open_windows_settings_uri(uri: &str) -> Result<(), String> {
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NO_WINDOW: u32 = 0x08000000;
        let allowed = matches!(
            uri,
            "ms-settings:privacy-microphone" | "ms-settings:speech" | "ms-settings:sound"
        );
        if !allowed {
            return Err("Unsupported Windows settings URI".to_string());
        }
        std::process::Command::new("cmd")
            .args(["/C", "start", "", uri])
            .creation_flags(CREATE_NO_WINDOW)
            .spawn()
            .map_err(|e| e.to_string())?;
    }
    #[cfg(not(windows))]
    {
        let _ = uri;
    }
    Ok(())
}

pub fn reveal_exe_in_explorer() -> Result<(), String> {
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NO_WINDOW: u32 = 0x08000000;
        let exe = std::env::current_exe().map_err(|e| e.to_string())?;
        std::process::Command::new("explorer.exe")
            .arg(format!("/select,{}", exe.display()))
            .creation_flags(CREATE_NO_WINDOW)
            .spawn()
            .map_err(|e| e.to_string())?;
    }
    Ok(())
}

pub fn restart_application() -> Result<(), String> {
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NO_WINDOW: u32 = 0x08000000;
        let exe = std::env::current_exe().map_err(|e| e.to_string())?;
        let script = format!(
            "@echo off\r\ntimeout /t 1 /nobreak >nul\r\nstart \"\" \"{}\"\r\ndel /f /q \"%~f0\" >nul 2>&1\r\n",
            exe.display()
        );
        let script_path = std::env::temp_dir().join(format!("voxly-restart-{}.cmd", std::process::id()));
        std::fs::write(&script_path, script).map_err(|e| e.to_string())?;
        std::process::Command::new("cmd.exe")
            .args(["/C", &script_path.to_string_lossy()])
            .creation_flags(CREATE_NO_WINDOW)
            .spawn()
            .map_err(|e| e.to_string())?;
        std::thread::spawn(|| {
            std::thread::sleep(std::time::Duration::from_millis(250));
            std::process::exit(0);
        });
    }
    Ok(())
}
