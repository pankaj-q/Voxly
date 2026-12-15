use std::time::Duration;

pub fn frontmost_app_name() -> String {
    #[cfg(windows)]
    {
        use windows_sys::Win32::UI::WindowsAndMessaging::{
            GetForegroundWindow, GetWindowTextLengthW, GetWindowTextW,
        };
        unsafe {
            let hwnd = GetForegroundWindow();
            if hwnd.is_null() {
                return "Active Window".to_string();
            }
            let len = GetWindowTextLengthW(hwnd);
            if len <= 0 {
                return "Active Window".to_string();
            }
            let mut buf = vec![0u16; (len + 1) as usize];
            let copied = GetWindowTextW(hwnd, buf.as_mut_ptr(), buf.len() as i32);
            if copied > 0 {
                let full = String::from_utf16_lossy(&buf[..copied as usize]);
                if let Some(tail) = full.rsplit(" - ").next() {
                    if !tail.trim().is_empty() {
                        return tail.trim().to_string();
                    }
                }
                return full;
            }
            "Active Window".to_string()
        }
    }
    #[cfg(not(windows))]
    {
        "Active Window".to_string()
    }
}

pub fn insert_text_at_cursor(
    text: &str,
    restore_clipboard: bool,
    press_enter_after: bool,
) -> bool {
    #[cfg(windows)]
    {
        win32_paster::paste_text(text, restore_clipboard, press_enter_after)
    }
    #[cfg(not(windows))]
    {
        let _ = (text, restore_clipboard, press_enter_after);
        false
    }
}

#[cfg(windows)]
mod win32_paster {
    use super::*;
    use std::ffi::OsStr;
    use std::os::windows::ffi::OsStrExt;
    use windows_sys::Win32::Foundation::{GlobalFree, HANDLE};
    use windows_sys::Win32::System::DataExchange::{
        CloseClipboard, EmptyClipboard, GetClipboardData, GetClipboardSequenceNumber,
        OpenClipboard, SetClipboardData,
    };
    use windows_sys::Win32::System::Memory::{
        GlobalAlloc, GlobalLock, GlobalUnlock, GMEM_MOVEABLE,
    };
    use windows_sys::Win32::UI::Input::KeyboardAndMouse::{
        GetAsyncKeyState, SendInput, INPUT, INPUT_0, INPUT_KEYBOARD, KEYBDINPUT, KEYEVENTF_KEYUP,
        VK_CONTROL, VK_MENU, VK_RCONTROL, VK_RETURN, VK_RMENU, VK_SHIFT,
    };

    const CF_UNICODETEXT: u32 = 13;

    fn open_clipboard_with_retry() -> bool {
        for _ in 0..8 {
            if unsafe { OpenClipboard(std::ptr::null_mut()) } != 0 {
                return true;
            }
            std::thread::sleep(Duration::from_millis(10));
        }
        false
    }

    fn read_clipboard_unicode() -> Option<String> {
        unsafe {
            if !open_clipboard_with_retry() {
                return None;
            }
            let handle: HANDLE = GetClipboardData(CF_UNICODETEXT);
            let mut result = None;
            if !handle.is_null() {
                let ptr = GlobalLock(handle as _) as *const u16;
                if !ptr.is_null() {
                    let mut len = 0usize;
                    while *ptr.add(len) != 0 {
                        len += 1;
                    }
                    result = Some(String::from_utf16_lossy(std::slice::from_raw_parts(ptr, len)));
                    GlobalUnlock(handle as _);
                }
            }
            CloseClipboard();
            result
        }
    }

    fn write_clipboard_unicode(text: &str) -> bool {
        let wide: Vec<u16> = OsStr::new(text)
            .encode_wide()
            .chain(std::iter::once(0))
            .collect();
        let byte_len = wide.len() * 2;
        unsafe {
            let hmem = GlobalAlloc(GMEM_MOVEABLE, byte_len);
            if hmem.is_null() {
                return false;
            }
            let dst = GlobalLock(hmem) as *mut u16;
            if dst.is_null() {
                GlobalFree(hmem);
                return false;
            }
            std::ptr::copy_nonoverlapping(wide.as_ptr(), dst, wide.len());
            GlobalUnlock(hmem);

            if !open_clipboard_with_retry() {
                GlobalFree(hmem);
                return false;
            }
            EmptyClipboard();
            let set_ptr = SetClipboardData(CF_UNICODETEXT, hmem as _);
            CloseClipboard();
            if set_ptr.is_null() {
                GlobalFree(hmem);
                return false;
            }
            true
        }
    }

    fn release_active_modifiers() {
        let modifiers = [VK_MENU, VK_RMENU, VK_RCONTROL, VK_SHIFT];
        let mut releases = Vec::new();
        for vk in modifiers {
            let down = unsafe { (GetAsyncKeyState(vk as i32) as u16 & 0x8000) != 0 };
            if down {
                releases.push(key_event(vk, true));
            }
        }
        if !releases.is_empty() {
            unsafe {
                SendInput(
                    releases.len() as u32,
                    releases.as_ptr(),
                    std::mem::size_of::<INPUT>() as i32,
                );
            }
            std::thread::sleep(Duration::from_millis(10));
        }
    }

    fn key_event(vk: u16, up: bool) -> INPUT {
        INPUT {
            r#type: INPUT_KEYBOARD,
            Anonymous: INPUT_0 {
                ki: KEYBDINPUT {
                    wVk: vk,
                    wScan: 0,
                    dwFlags: if up { KEYEVENTF_KEYUP } else { 0 },
                    time: 0,
                    dwExtraInfo: crate::SYNTHETIC_EVENT_TAG,
                },
            },
        }
    }

    fn send_ctrl_v() {
        let inputs = [
            key_event(VK_CONTROL, false),
            key_event(0x56, false), // 'V'
            key_event(0x56, true),
            key_event(VK_CONTROL, true),
        ];
        unsafe {
            SendInput(
                inputs.len() as u32,
                inputs.as_ptr(),
                std::mem::size_of::<INPUT>() as i32,
            );
        }
    }

    fn send_return() {
        let inputs = [key_event(VK_RETURN, false), key_event(VK_RETURN, true)];
        unsafe {
            SendInput(
                inputs.len() as u32,
                inputs.as_ptr(),
                std::mem::size_of::<INPUT>() as i32,
            );
        }
    }

    pub fn paste_text(text: &str, restore_clipboard: bool, press_enter_after: bool) -> bool {
        let previous = if restore_clipboard {
            read_clipboard_unicode()
        } else {
            None
        };

        std::thread::sleep(Duration::from_millis(15));
        if !write_clipboard_unicode(text) {
            return false;
        }
        let written_seq = unsafe { GetClipboardSequenceNumber() };

        std::thread::sleep(Duration::from_millis(25));
        release_active_modifiers();
        send_ctrl_v();

        if press_enter_after {
            std::thread::sleep(Duration::from_millis(75));
            send_return();
        }

        if let Some(prev_text) = previous {
            std::thread::spawn(move || {
                std::thread::sleep(Duration::from_millis(800));
                let cur_seq = unsafe { GetClipboardSequenceNumber() };
                if cur_seq == written_seq {
                    let _ = write_clipboard_unicode(&prev_text);
                }
            });
        }
        true
    }
}
