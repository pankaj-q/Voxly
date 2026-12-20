use std::sync::{Arc, Mutex};
use voxly_core::models::RecordingIndicatorStyle;

#[derive(Debug, Clone)]
pub enum HudPhase {
    Hidden,
    Listening {
        bars: [f32; 5],
        hands_free: bool,
        style: RecordingIndicatorStyle,
    },
    Transcribing {
        style: RecordingIndicatorStyle,
    },
    Notice {
        message: String,
        is_error: bool,
    },
}

pub struct FloatingHud {
    state: Arc<Mutex<HudPhase>>,
}

impl Default for FloatingHud {
    fn default() -> Self {
        Self::new()
    }
}

impl FloatingHud {
    pub fn new() -> Self {
        let state = Arc::new(Mutex::new(HudPhase::Hidden));
        #[cfg(windows)]
        {
            let state_clone = Arc::clone(&state);
            std::thread::spawn(move || {
                win32_hud::run_hud_window(state_clone);
            });
        }
        Self { state }
    }

    pub fn set_phase(&self, phase: HudPhase) {
        if let Ok(mut guard) = self.state.lock() {
            *guard = phase;
        }
    }
}

#[cfg(windows)]
mod win32_hud {
    use super::*;
    use std::ffi::OsStr;
    use std::os::windows::ffi::OsStrExt;
    use windows_sys::Win32::Foundation::{HWND, LPARAM, LRESULT, POINT, SIZE, WPARAM};
    use windows_sys::Win32::Graphics::Gdi::{
        CreateCompatibleDC, CreateDIBSection, DeleteDC, DeleteObject, GetDC, ReleaseDC,
        SelectObject, BITMAPINFO, BITMAPINFOHEADER, BI_RGB, BLENDFUNCTION, DIB_RGB_COLORS,
        AC_SRC_ALPHA, AC_SRC_OVER,
    };
    use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
    use windows_sys::Win32::UI::WindowsAndMessaging::{
        CreateWindowExW, DefWindowProcW, DispatchMessageW, GetSystemMetrics, IsWindowVisible,
        PeekMessageW, RegisterClassExW, ShowWindow, TranslateMessage, UpdateLayeredWindow,
        HWND_TOPMOST, MSG, PM_REMOVE, SM_CXSCREEN, SM_CYSCREEN, SW_HIDE, SW_SHOWNOACTIVATE,
        ULW_ALPHA, WNDCLASSEXW, WS_EX_LAYERED, WS_EX_NOACTIVATE, WS_EX_TOOLWINDOW, WS_EX_TOPMOST,
        WS_POPUP,
    };

    const HUD_W: i32 = 160;
    const HUD_H: i32 = 58;

    unsafe extern "system" fn wnd_proc(
        hwnd: HWND,
        msg: u32,
        wparam: WPARAM,
        lparam: LPARAM,
    ) -> LRESULT {
        DefWindowProcW(hwnd, msg, wparam, lparam)
    }

    pub fn run_hud_window(state: Arc<Mutex<HudPhase>>) {
        unsafe {
            let class_name: Vec<u16> = OsStr::new("VoxlyFloatingHudClass")
                .encode_wide()
                .chain(std::iter::once(0))
                .collect();
            let hinst = GetModuleHandleW(std::ptr::null());
            let wc = WNDCLASSEXW {
                cbSize: std::mem::size_of::<WNDCLASSEXW>() as u32,
                style: 0,
                lpfnWndProc: Some(wnd_proc),
                cbClsExtra: 0,
                cbWndExtra: 0,
                hInstance: hinst,
                hIcon: std::ptr::null_mut(),
                hCursor: std::ptr::null_mut(),
                hbrBackground: std::ptr::null_mut(),
                lpszMenuName: std::ptr::null(),
                lpszClassName: class_name.as_ptr(),
                hIconSm: std::ptr::null_mut(),
            };
            RegisterClassExW(&wc);

            let screen_w = GetSystemMetrics(SM_CXSCREEN);
            let screen_h = GetSystemMetrics(SM_CYSCREEN);
            let x = (screen_w - HUD_W) / 2;
            let y = screen_h - HUD_H - 72;

            let hwnd = CreateWindowExW(
                WS_EX_LAYERED | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TOPMOST,
                class_name.as_ptr(),
                class_name.as_ptr(),
                WS_POPUP,
                x,
                y,
                HUD_W,
                HUD_H,
                std::ptr::null_mut(),
                std::ptr::null_mut(),
                hinst,
                std::ptr::null(),
            );
            if hwnd.is_null() {
                return;
            }

            let mut visible = false;
            let mut tick = 0u64;
            let mut msg: MSG = std::mem::zeroed();

            loop {
                while PeekMessageW(&mut msg, std::ptr::null_mut(), 0, 0, PM_REMOVE) != 0 {
                    TranslateMessage(&msg);
                    DispatchMessageW(&msg);
                }

                let phase = state.lock().map(|g| g.clone()).unwrap_or(HudPhase::Hidden);
                match phase {
                    HudPhase::Hidden => {
                        if visible || IsWindowVisible(hwnd) != 0 {
                            render_layered_hud(hwnd, x, y, &HudPhase::Hidden, tick);
                            ShowWindow(hwnd, SW_HIDE);
                            visible = false;
                        }
                        std::thread::sleep(std::time::Duration::from_millis(60));
                    }
                    other => {
                        render_layered_hud(hwnd, x, y, &other, tick);
                        if !visible {
                            ShowWindow(hwnd, SW_SHOWNOACTIVATE);
                            visible = true;
                        }
                        tick = tick.wrapping_add(1);
                        std::thread::sleep(std::time::Duration::from_millis(33));
                    }
                }
            }
        }
    }

    unsafe fn render_layered_hud(hwnd: HWND, x: i32, y: i32, phase: &HudPhase, tick: u64) {
        let screen_dc = GetDC(std::ptr::null_mut());
        let mem_dc = CreateCompatibleDC(screen_dc);

        let mut bmi: BITMAPINFO = std::mem::zeroed();
        bmi.bmiHeader.biSize = std::mem::size_of::<BITMAPINFOHEADER>() as u32;
        bmi.bmiHeader.biWidth = HUD_W;
        bmi.bmiHeader.biHeight = -HUD_H;
        bmi.bmiHeader.biPlanes = 1;
        bmi.bmiHeader.biBitCount = 32;
        bmi.bmiHeader.biCompression = BI_RGB;

        let mut bits_ptr: *mut core::ffi::c_void = std::ptr::null_mut();
        let hbm = CreateDIBSection(mem_dc, &bmi, DIB_RGB_COLORS, &mut bits_ptr, std::ptr::null_mut(), 0);
        if !hbm.is_null() && !bits_ptr.is_null() {
            let pixels = std::slice::from_raw_parts_mut(bits_ptr as *mut u32, (HUD_W * HUD_H) as usize);
            draw_hud_pixels(pixels, phase, tick);

            let old_bm = SelectObject(mem_dc, hbm);
            let pt_dst = POINT { x, y };
            let size = SIZE { cx: HUD_W, cy: HUD_H };
            let pt_src = POINT { x: 0, y: 0 };
            let blend = BLENDFUNCTION {
                BlendOp: AC_SRC_OVER as u8,
                BlendFlags: 0,
                SourceConstantAlpha: 255,
                AlphaFormat: AC_SRC_ALPHA as u8,
            };
            UpdateLayeredWindow(
                hwnd,
                screen_dc,
                &pt_dst,
                &size,
                mem_dc,
                &pt_src,
                0,
                &blend,
                ULW_ALPHA,
            );
            SelectObject(mem_dc, old_bm);
            DeleteObject(hbm);
        }

        DeleteDC(mem_dc);
        ReleaseDC(std::ptr::null_mut(), screen_dc);
        let _ = HWND_TOPMOST;
    }

    fn draw_hud_pixels(pixels: &mut [u32], phase: &HudPhase, tick: u64) {
        pixels.fill(0);
        let pad_x = 18i32;
        let pad_y = 7i32;
        let box_w = HUD_W - pad_x * 2;
        let box_h = HUD_H - pad_y * 2;
        let radius = 14.0f32;

        // Draw dark capsule background with soft cyan-violet border
        for py in 0..box_h {
            for px in 0..box_w {
                let gx = pad_x + px;
                let gy = pad_y + py;
                let dx = ((px as f32 + 0.5) - radius).min(0.0).abs().max((px as f32 + 0.5) - (box_w as f32 - radius));
                let dy = ((py as f32 + 0.5) - radius).min(0.0).abs().max((py as f32 + 0.5) - (box_h as f32 - radius));
                let corner_dist = (dx * dx + dy * dy).sqrt();
                if px as f32 >= radius && (px as f32) <= (box_w as f32 - radius)
                    || py as f32 >= radius && (py as f32) <= (box_h as f32 - radius)
                    || corner_dist <= radius
                {
                    let is_border = px == 0
                        || px == box_w - 1
                        || py == 0
                        || py == box_h - 1
                        || ((px as f32) < radius || (px as f32) > (box_w as f32 - radius))
                            && ((py as f32) < radius || (py as f32) > (box_h as f32 - radius))
                            && corner_dist > radius - 1.5;

                    let argb = if is_border {
                        let frac = px as f32 / box_w as f32;
                        let r = (56.0 + frac * (184.0 - 56.0)) as u32;
                        let g = (217.0 + frac * (97.0 - 217.0)) as u32;
                        let b = 255u32;
                        (210 << 24) | (r << 16) | (g << 8) | b
                    } else {
                        (242 << 24) | (15 << 16) | (20 << 8) | 33
                    };
                    pixels[(gy * HUD_W + gx) as usize] = argb;
                }
            }
        }

        // Select active indicator style + waveform levels
        let (style, bars, is_transcribing): (RecordingIndicatorStyle, [f32; 5], bool) = match phase {
            HudPhase::Listening { bars, style, .. } => (*style, *bars, false),
            HudPhase::Transcribing { style } => {
                let t = tick as f32 * 0.22;
                let shimmer = [
                    0.28 + 0.50 * (0.5 + 0.5 * (t).sin()),
                    0.28 + 0.50 * (0.5 + 0.5 * (t - 0.65).sin()),
                    0.28 + 0.50 * (0.5 + 0.5 * (t - 1.30).sin()),
                    0.28 + 0.50 * (0.5 + 0.5 * (t - 1.95).sin()),
                    0.28 + 0.50 * (0.5 + 0.5 * (t - 2.60).sin()),
                ];
                (*style, shimmer, true)
            }
            HudPhase::Notice { is_error, .. } => {
                let col = if *is_error {
                    0xFF_F5_9E_0B
                } else {
                    0xFF_22_C5_5E
                };
                for dx in -6..=6 {
                    for dy in -6..=6 {
                        if dx * dx + dy * dy <= 36 {
                            let gx = HUD_W / 2 + dx;
                            let gy = HUD_H / 2 + dy;
                            pixels[(gy * HUD_W + gx) as usize] = col;
                        }
                    }
                }
                return;
            }
            HudPhase::Hidden => return,
        };

        let mid_x = HUD_W / 2;
        let mid_y = HUD_H / 2;
        let peak = bars.iter().copied().fold(0.12f32, f32::max).clamp(0.1, 1.0);

        match style {
            RecordingIndicatorStyle::Waveform5 => {
                let bar_colors: [u32; 5] = [
                    0xFF_38_D9_FF,
                    0xFF_38_D9_FF,
                    0xFF_7A_75_FF,
                    0xFF_B8_61_FF,
                    0xFF_B8_61_FF,
                ];
                let bar_w = 7i32;
                let gap = 7i32;
                let total_w = bar_w * 5 + gap * 4;
                let start_x = (HUD_W - total_w) / 2;

                for (i, &lvl) in bars.iter().enumerate() {
                    let h = (6.0 + lvl.clamp(0.0, 1.0) * 26.0) as i32;
                    let bx = start_x + (i as i32) * (bar_w + gap);
                    let y0 = mid_y - h / 2;
                    let y1 = mid_y + h / 2;
                    for py in y0..=y1 {
                        for px in bx..(bx + bar_w) {
                            if px > 0 && px < HUD_W && py > 0 && py < HUD_H {
                                pixels[(py * HUD_W + px) as usize] = bar_colors[i];
                            }
                        }
                    }
                }
            }
            RecordingIndicatorStyle::GlowingOrb => {
                let pulse = if is_transcribing {
                    0.35 + 0.35 * (0.5 + 0.5 * (tick as f32 * 0.18).sin())
                } else {
                    peak
                };
                let core_r = 8.5 + pulse * 6.5;
                let halo_r = core_r + 10.0;
                let r_bound = halo_r.ceil() as i32;

                for dy in -r_bound..=r_bound {
                    for dx in -r_bound..=r_bound {
                        let gx = mid_x + dx;
                        let gy = mid_y + dy;
                        if gx <= pad_x || gx >= HUD_W - pad_x || gy <= pad_y || gy >= HUD_H - pad_y {
                            continue;
                        }
                        let dist = ((dx * dx + dy * dy) as f32).sqrt();
                        if dist <= core_r {
                            let frac = (dist / core_r).clamp(0.0, 1.0);
                            let r = (56.0 + frac * (145.0 - 56.0)) as u32;
                            let g = (225.0 - frac * (225.0 - 115.0)) as u32;
                            let b = 255u32;
                            pixels[(gy * HUD_W + gx) as usize] = (255 << 24) | (r << 16) | (g << 8) | b;
                        } else if dist <= halo_r {
                            let falloff = (1.0 - (dist - core_r) / (halo_r - core_r)).clamp(0.0, 1.0);
                            let glow = falloff * falloff * 0.72;
                            let idx = (gy * HUD_W + gx) as usize;
                            let dst = pixels[idx];
                            let dr = ((dst >> 16) & 0xFF) as f32;
                            let dg = ((dst >> 8) & 0xFF) as f32;
                            let db = (dst & 0xFF) as f32;
                            let nr = (dr + (120.0 - dr) * glow).clamp(0.0, 255.0) as u32;
                            let ng = (dg + (135.0 - dg) * glow).clamp(0.0, 255.0) as u32;
                            let nb = (db + (255.0 - db) * glow).clamp(0.0, 255.0) as u32;
                            pixels[idx] = (245 << 24) | (nr << 16) | (ng << 8) | nb;
                        }
                    }
                }
            }
            RecordingIndicatorStyle::PulseBar => {
                let pulse = if is_transcribing {
                    0.3 + 0.55 * (0.5 + 0.5 * (tick as f32 * 0.22).sin())
                } else {
                    peak
                };
                let bar_w = (44.0 + pulse * 56.0) as i32;
                let bar_h = (7.0 + pulse * 4.5) as i32;
                let x0 = mid_x - bar_w / 2;
                let x1 = x0 + bar_w;
                let y0 = mid_y - bar_h / 2;
                let y1 = y0 + bar_h;
                let r_end = (bar_h as f32) * 0.5;

                for py in (y0 - 3)..=(y1 + 3) {
                    for px in (x0 - 3)..=(x1 + 3) {
                        if px <= pad_x || px >= HUD_W - pad_x || py <= pad_y || py >= HUD_H - pad_y {
                            continue;
                        }
                        let cx = px.clamp(x0 + r_end as i32, x1 - r_end as i32);
                        let cy = mid_y;
                        let in_bar = px >= x0
                            && px < x1
                            && py >= y0
                            && py < y1
                            && (((px - cx) as f32).hypot((py - cy) as f32) <= r_end
                                || (px >= x0 + r_end as i32 && px <= x1 - r_end as i32));
                        if in_bar {
                            let frac = ((px - x0) as f32 / bar_w.max(1) as f32).clamp(0.0, 1.0);
                            let r = (56.0 + frac * (184.0 - 56.0)) as u32;
                            let g = (217.0 - frac * (217.0 - 97.0)) as u32;
                            let b = 255u32;
                            pixels[(py * HUD_W + px) as usize] = (255 << 24) | (r << 16) | (g << 8) | b;
                        }
                    }
                }
            }
        }
    }
}
