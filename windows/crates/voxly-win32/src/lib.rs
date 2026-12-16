pub mod hotkeys;
pub mod hud;
pub mod paster;
pub mod permissions;
pub mod sounds;

pub const SYNTHETIC_EVENT_TAG: usize = 0x564F_584C; // "VOXL"

/// Acquires the Windows single-instance mutex. Returns `false` if another instance is already running
/// (and attempts to bring that existing dashboard window to the foreground).
pub fn acquire_single_instance_or_focus() -> bool {
    #[cfg(windows)]
    {
        use std::ffi::OsStr;
        use std::os::windows::ffi::OsStrExt;
        use windows_sys::Win32::Foundation::{GetLastError, ERROR_ALREADY_EXISTS};
        use windows_sys::Win32::System::Threading::CreateMutexW;
        use windows_sys::Win32::UI::WindowsAndMessaging::{
            FindWindowW, SetForegroundWindow, ShowWindow, SW_RESTORE,
        };

        let mutex_name: Vec<u16> = OsStr::new("Local\\VoxlySingleInstanceMutex")
            .encode_wide()
            .chain(std::iter::once(0))
            .collect();
        unsafe {
            let handle = CreateMutexW(std::ptr::null(), 0, mutex_name.as_ptr());
            if !handle.is_null() && GetLastError() == ERROR_ALREADY_EXISTS {
                let win_title: Vec<u16> = OsStr::new("Voxly — Voice Flow")
                    .encode_wide()
                    .chain(std::iter::once(0))
                    .collect();
                let existing = FindWindowW(std::ptr::null(), win_title.as_ptr());
                if !existing.is_null() {
                    ShowWindow(existing, SW_RESTORE);
                    SetForegroundWindow(existing);
                }
                windows_sys::Win32::Foundation::CloseHandle(handle);
                return false;
            }
            // Keep mutex handle alive for the lifetime of the process.
            let _ = handle;
        }
    }
    true
}
