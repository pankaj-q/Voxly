use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{mpsc, Arc, Mutex};
use std::time::{Duration, Instant};
use voxly_core::models::{HotkeyPreset, RecordingTriggerMode};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum HotkeyAction {
    StartRecording { hands_free: bool },
    PromoteToHandsFree,
    FinishRecording,
    CancelRecording,
}

#[derive(Clone)]
struct HookConfig {
    preset: HotkeyPreset,
    mode: RecordingTriggerMode,
}

pub struct HotkeyManager {
    config: Arc<Mutex<HookConfig>>,
    hook_active: Arc<AtomicBool>,
    #[cfg(windows)]
    thread_id: Arc<Mutex<Option<u32>>>,
}

impl HotkeyManager {
    pub fn start<F>(initial_preset: HotkeyPreset, initial_mode: RecordingTriggerMode, on_action: F) -> Self
    where
        F: Fn(HotkeyAction) + Send + Sync + 'static,
    {
        let config = Arc::new(Mutex::new(HookConfig {
            preset: initial_preset,
            mode: initial_mode,
        }));
        let cfg_clone = Arc::clone(&config);
        let hook_active = Arc::new(AtomicBool::new(false));
        let active_clone = Arc::clone(&hook_active);
        let callback: Arc<dyn Fn(HotkeyAction) + Send + Sync> = Arc::new(on_action);

        #[cfg(windows)]
        let thread_id = Arc::new(Mutex::new(None));
        #[cfg(windows)]
        let tid_clone = Arc::clone(&thread_id);

        #[cfg(windows)]
        std::thread::spawn(move || {
            win32_impl::run_hook_loop(cfg_clone, callback, tid_clone, active_clone);
        });

        #[cfg(not(windows))]
        let _ = (cfg_clone, callback, active_clone);

        Self {
            config,
            hook_active,
            #[cfg(windows)]
            thread_id,
        }
    }

    pub fn is_active(&self) -> bool {
        self.hook_active.load(Ordering::Acquire)
    }

    pub fn reconfigure(&self, preset: HotkeyPreset, mode: RecordingTriggerMode) {
        if let Ok(mut guard) = self.config.lock() {
            guard.preset = preset;
            guard.mode = mode;
        }
    }

    pub fn reset_to_idle(&self) {
        #[cfg(windows)]
        win32_impl::reset_state();
    }

    pub fn stop(&self) {
        #[cfg(windows)]
        if let Ok(guard) = self.thread_id.lock() {
            if let Some(tid) = *guard {
                unsafe {
                    windows_sys::Win32::UI::WindowsAndMessaging::PostThreadMessageW(
                        tid,
                        windows_sys::Win32::UI::WindowsAndMessaging::WM_QUIT,
                        0,
                        0,
                    );
                }
            }
        }
    }
}

#[allow(dead_code)]
struct StateMachine {
    is_pressed: bool,
    is_active: bool,
    is_hands_free: bool,
    press_started_at: Option<Instant>,
    last_tap_finished_at: Option<Instant>,
}

impl StateMachine {
    fn new() -> Self {
        Self {
            is_pressed: false,
            is_active: false,
            is_hands_free: false,
            press_started_at: None,
            last_tap_finished_at: None,
        }
    }

    fn reset(&mut self) {
        self.is_pressed = false;
        self.is_active = false;
        self.is_hands_free = false;
        self.press_started_at = None;
        self.last_tap_finished_at = None;
    }

    fn on_hotkey_down(&mut self, mode: RecordingTriggerMode) -> Option<HotkeyAction> {
        if self.is_pressed {
            return None;
        }
        self.is_pressed = true;
        let now = Instant::now();
        self.press_started_at = Some(now);

        match mode {
            RecordingTriggerMode::HoldOnly => {
                if !self.is_active {
                    self.is_active = true;
                    self.is_hands_free = false;
                    return Some(HotkeyAction::StartRecording { hands_free: false });
                }
            }
            RecordingTriggerMode::ToggleTap => {
                if self.is_active {
                    self.is_active = false;
                    self.is_hands_free = false;
                    return Some(HotkeyAction::FinishRecording);
                } else {
                    self.is_active = true;
                    self.is_hands_free = true;
                    return Some(HotkeyAction::StartRecording { hands_free: true });
                }
            }
            RecordingTriggerMode::HoldAndDoubleTap => {
                if self.is_active && self.is_hands_free {
                    self.is_active = false;
                    self.is_hands_free = false;
                    return Some(HotkeyAction::FinishRecording);
                }
                let is_double_tap = self
                    .last_tap_finished_at
                    .map(|t| now.duration_since(t) <= Duration::from_millis(380))
                    .unwrap_or(false);
                if is_double_tap {
                    self.last_tap_finished_at = None;
                    if self.is_active {
                        self.is_hands_free = true;
                        return Some(HotkeyAction::PromoteToHandsFree);
                    } else {
                        self.is_active = true;
                        self.is_hands_free = true;
                        return Some(HotkeyAction::StartRecording { hands_free: true });
                    }
                }
                if !self.is_active {
                    self.is_active = true;
                    self.is_hands_free = false;
                    return Some(HotkeyAction::StartRecording { hands_free: false });
                }
            }
        }
        None
    }

    fn on_hotkey_up(&mut self, mode: RecordingTriggerMode) -> Option<HotkeyAction> {
        if !self.is_pressed {
            return None;
        }
        self.is_pressed = false;
        let now = Instant::now();
        let held_dur = self
            .press_started_at
            .map(|t| now.duration_since(t))
            .unwrap_or_default();
        self.press_started_at = None;

        match mode {
            RecordingTriggerMode::HoldOnly => {
                if self.is_active {
                    self.is_active = false;
                    return Some(HotkeyAction::FinishRecording);
                }
            }
            RecordingTriggerMode::ToggleTap => {}
            RecordingTriggerMode::HoldAndDoubleTap => {
                if self.is_active && !self.is_hands_free {
                    if held_dur < Duration::from_millis(320) {
                        self.last_tap_finished_at = Some(now);
                    }
                    self.is_active = false;
                    return Some(HotkeyAction::FinishRecording);
                }
            }
        }
        None
    }

    fn on_escape(&mut self) -> Option<HotkeyAction> {
        if self.is_active || self.is_pressed {
            self.reset();
            return Some(HotkeyAction::CancelRecording);
        }
        None
    }
}

#[cfg(windows)]
mod win32_impl {
    use super::*;
    use std::sync::OnceLock;
    use windows_sys::Win32::Foundation::{LPARAM, LRESULT, WPARAM};
    use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
    use windows_sys::Win32::System::Threading::GetCurrentThreadId;
    use windows_sys::Win32::UI::Input::KeyboardAndMouse::{
        GetAsyncKeyState, VK_CONTROL, VK_ESCAPE, VK_F8, VK_F9, VK_LCONTROL, VK_LMENU, VK_MENU,
        VK_RCONTROL, VK_RMENU, VK_SPACE,
    };
    use windows_sys::Win32::UI::WindowsAndMessaging::{
        CallNextHookEx, DispatchMessageW, GetMessageW, KBDLLHOOKSTRUCT, MSG, SetWindowsHookExW,
        TranslateMessage, UnhookWindowsHookEx, WH_KEYBOARD_LL, WM_KEYDOWN, WM_KEYUP,
        WM_SYSKEYDOWN, WM_SYSKEYUP,
    };

    struct HookContext {
        config: Arc<Mutex<HookConfig>>,
        state: Mutex<StateMachine>,
        tx: mpsc::Sender<HotkeyAction>,
    }

    static HOOK_CTX: OnceLock<Mutex<Option<Arc<HookContext>>>> = OnceLock::new();

    pub fn reset_state() {
        if let Some(cell) = HOOK_CTX.get() {
            if let Ok(guard) = cell.lock() {
                if let Some(ctx) = guard.as_ref() {
                    if let Ok(mut sm) = ctx.state.lock() {
                        sm.reset();
                    }
                }
            }
        }
    }

    fn preset_primary_vk(preset: HotkeyPreset) -> i32 {
        match preset {
            HotkeyPreset::RightAlt => VK_RMENU as i32,
            HotkeyPreset::RightCtrl => VK_RCONTROL as i32,
            HotkeyPreset::F9 => VK_F9 as i32,
            HotkeyPreset::F8 => VK_F8 as i32,
            HotkeyPreset::CtrlSpace | HotkeyPreset::AltSpace => VK_SPACE as i32,
        }
    }

    fn matches_preset_key(vk: u16, flags: u32, preset: HotkeyPreset) -> bool {
        let is_extended = (flags & 0x01) != 0;
        match preset {
            HotkeyPreset::RightAlt => vk == VK_RMENU || (vk == VK_MENU && is_extended),
            HotkeyPreset::RightCtrl => vk == VK_RCONTROL || (vk == VK_CONTROL && is_extended),
            HotkeyPreset::F9 => vk == VK_F9,
            HotkeyPreset::F8 => vk == VK_F8,
            HotkeyPreset::CtrlSpace | HotkeyPreset::AltSpace => vk == VK_SPACE,
        }
    }

    fn modifiers_match(preset: HotkeyPreset) -> bool {
        unsafe {
            match preset {
                HotkeyPreset::CtrlSpace => {
                    (GetAsyncKeyState(VK_CONTROL as i32) as u16 & 0x8000) != 0
                        || (GetAsyncKeyState(VK_LCONTROL as i32) as u16 & 0x8000) != 0
                        || (GetAsyncKeyState(VK_RCONTROL as i32) as u16 & 0x8000) != 0
                }
                HotkeyPreset::AltSpace => {
                    (GetAsyncKeyState(VK_MENU as i32) as u16 & 0x8000) != 0
                        || (GetAsyncKeyState(VK_LMENU as i32) as u16 & 0x8000) != 0
                        || (GetAsyncKeyState(VK_RMENU as i32) as u16 & 0x8000) != 0
                }
                _ => true,
            }
        }
    }

    unsafe extern "system" fn ll_keyboard_proc(
        code: i32,
        wparam: WPARAM,
        lparam: LPARAM,
    ) -> LRESULT {
        if code >= 0 && lparam != 0 {
            let kb = &*(lparam as *const KBDLLHOOKSTRUCT);
            if kb.dwExtraInfo != crate::SYNTHETIC_EVENT_TAG {
                if let Some(cell) = HOOK_CTX.get() {
                    if let Ok(guard) = cell.lock() {
                        if let Some(ctx) = guard.as_ref() {
                            let cfg = ctx
                                .config
                                .lock()
                                .map(|c| c.clone())
                                .unwrap_or(HookConfig {
                                    preset: HotkeyPreset::CtrlSpace,
                                    mode: RecordingTriggerMode::HoldAndDoubleTap,
                                });

                            let msg = wparam as u32;
                            let is_down = msg == WM_KEYDOWN || msg == WM_SYSKEYDOWN;
                            let is_up = msg == WM_KEYUP || msg == WM_SYSKEYUP;
                            let vk = kb.vkCode as u16;

                            if is_down && vk == VK_ESCAPE {
                                if let Ok(mut sm) = ctx.state.lock() {
                                    if let Some(action) = sm.on_escape() {
                                        let _ = ctx.tx.send(action);
                                        return 1;
                                    }
                                }
                            } else if matches_preset_key(vk, kb.flags, cfg.preset) {
                                if is_down && modifiers_match(cfg.preset) {
                                    if let Ok(mut sm) = ctx.state.lock() {
                                        if let Some(action) = sm.on_hotkey_down(cfg.mode) {
                                            let _ = ctx.tx.send(action);
                                        }
                                    }
                                    // Swallow Space/RightAlt/F8/F9 press so menu bars or spaces aren't typed
                                    if matches!(
                                        cfg.preset,
                                        HotkeyPreset::CtrlSpace
                                            | HotkeyPreset::AltSpace
                                            | HotkeyPreset::RightAlt
                                            | HotkeyPreset::F8
                                            | HotkeyPreset::F9
                                    ) {
                                        return 1;
                                    }
                                } else if is_up {
                                    let mut swallowed = false;
                                    if let Ok(mut sm) = ctx.state.lock() {
                                        if let Some(action) = sm.on_hotkey_up(cfg.mode) {
                                            let _ = ctx.tx.send(action);
                                            swallowed = true;
                                        }
                                    }
                                    if swallowed && cfg.preset == HotkeyPreset::RightAlt {
                                        return 1;
                                    }
                                }
                            } else {
                                // Recover gracefully if Windows swallowed WM_KEYUP across an elevated/UAC window
                                let primary_down = (GetAsyncKeyState(preset_primary_vk(cfg.preset)) as u16 & 0x8000) != 0;
                                if !primary_down {
                                    if let Ok(mut sm) = ctx.state.lock() {
                                        if sm.is_pressed {
                                            if let Some(action) = sm.on_hotkey_up(cfg.mode) {
                                                let _ = ctx.tx.send(action);
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        CallNextHookEx(std::ptr::null_mut(), code, wparam, lparam)
    }

    pub fn run_hook_loop(
        config: Arc<Mutex<HookConfig>>,
        callback: Arc<dyn Fn(HotkeyAction) + Send + Sync>,
        tid_slot: Arc<Mutex<Option<u32>>>,
        hook_active: Arc<AtomicBool>,
    ) {
        let (tx, rx) = mpsc::channel::<HotkeyAction>();
        std::thread::spawn(move || {
            while let Ok(action) = rx.recv() {
                callback(action);
            }
        });

        let ctx = Arc::new(HookContext {
            config,
            state: Mutex::new(StateMachine::new()),
            tx,
        });
        let cell = HOOK_CTX.get_or_init(|| Mutex::new(None));
        if let Ok(mut guard) = cell.lock() {
            *guard = Some(ctx);
        }

        unsafe {
            if let Ok(mut tid_guard) = tid_slot.lock() {
                *tid_guard = Some(GetCurrentThreadId());
            }
            let hmod = GetModuleHandleW(std::ptr::null());
            let mut hook = SetWindowsHookExW(WH_KEYBOARD_LL, Some(ll_keyboard_proc), hmod, 0);
            if hook.is_null() {
                hook = SetWindowsHookExW(WH_KEYBOARD_LL, Some(ll_keyboard_proc), std::ptr::null_mut(), 0);
            }
            hook_active.store(!hook.is_null(), Ordering::Release);
            if hook.is_null() {
                return;
            }
            let mut msg: MSG = std::mem::zeroed();
            while GetMessageW(&mut msg, std::ptr::null_mut(), 0, 0) > 0 {
                TranslateMessage(&msg);
                DispatchMessageW(&msg);
            }
            hook_active.store(false, Ordering::Release);
            UnhookWindowsHookEx(hook);
        }
    }
}
