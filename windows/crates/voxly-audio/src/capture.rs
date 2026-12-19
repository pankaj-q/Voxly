use crate::dsp::{find_best_split_index, TARGET_SAMPLE_RATE};
use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
use cpal::{SampleFormat, StreamConfig};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{mpsc, Arc, Mutex};
use std::thread::JoinHandle;
use std::time::Instant;

struct SharedBuffer {
    samples: Vec<f32>,
    chunk_cursor: usize,
    is_capturing: bool,
    five_bands: [f32; 5],
}

impl Default for SharedBuffer {
    fn default() -> Self {
        Self {
            samples: Vec::with_capacity(TARGET_SAMPLE_RATE * 30),
            chunk_cursor: 0,
            is_capturing: false,
            five_bands: [0.12; 5],
        }
    }
}

pub struct CaptureResult {
    pub tail_samples: Vec<f32>,
    pub all_samples: Vec<f32>,
    pub duration_seconds: f64,
}

struct CaptureThread {
    stop_flag: Arc<AtomicBool>,
    join: Option<JoinHandle<()>>,
}

pub struct AudioCapture {
    shared: Arc<Mutex<SharedBuffer>>,
    capture_thread: Option<CaptureThread>,
    started_at: Option<Instant>,
    is_capturing_flag: Arc<AtomicBool>,
    thread_alive: Arc<AtomicBool>,
    active_device: Option<String>,
}

impl Default for AudioCapture {
    fn default() -> Self {
        Self::new()
    }
}

impl AudioCapture {
    pub fn new() -> Self {
        Self {
            shared: Arc::new(Mutex::new(SharedBuffer::default())),
            capture_thread: None,
            started_at: None,
            is_capturing_flag: Arc::new(AtomicBool::new(false)),
            thread_alive: Arc::new(AtomicBool::new(false)),
            active_device: None,
        }
    }

    pub fn list_input_devices() -> Vec<String> {
        let mut names = vec!["default".to_string()];
        let host = cpal::default_host();
        if let Ok(devs) = host.input_devices() {
            for dev in devs {
                if let Ok(name) = dev.name() {
                    if !names.contains(&name) {
                        names.push(name);
                    }
                }
            }
        }
        names
    }

    /// Pre-opens and parks the WASAPI input stream so hotkey presses capture in <5 ms.
    pub fn prewarm(&mut self, device_name: &str) -> Result<(), String> {
        let norm_name = if device_name.is_empty() {
            "default"
        } else {
            device_name
        };
        if self.capture_thread.is_some()
            && self.active_device.as_deref() == Some(norm_name)
            && self.thread_alive.load(Ordering::Acquire)
        {
            return Ok(());
        }

        self.stop_stream_only();
        self.is_capturing_flag.store(false, Ordering::Release);

        let dev_name = norm_name.to_string();
        let shared = Arc::clone(&self.shared);
        let capturing_flag = Arc::clone(&self.is_capturing_flag);
        let alive_flag = Arc::clone(&self.thread_alive);
        let stop_flag = Arc::new(AtomicBool::new(false));
        let thread_stop = Arc::clone(&stop_flag);
        let (init_tx, init_rx) = mpsc::channel::<Result<(), String>>();

        let join = std::thread::Builder::new()
            .name("voxly-audio-capture".to_string())
            .spawn(move || {
                let host = cpal::default_host();
                let device = if dev_name == "default" || dev_name.is_empty() {
                    host.default_input_device()
                } else {
                    host.input_devices()
                        .ok()
                        .and_then(|mut it| it.find(|d| d.name().ok().as_deref() == Some(dev_name.as_str())))
                        .or_else(|| host.default_input_device())
                };
                let Some(device) = device else {
                    let _ = init_tx.send(Err("No active microphone device found.".to_string()));
                    return;
                };

                let supported = match device.default_input_config() {
                    Ok(cfg) => cfg,
                    Err(e) => {
                        let _ = init_tx.send(Err(format!("Failed to read microphone config: {}", e)));
                        return;
                    }
                };
                let in_rate = supported.sample_rate().0 as usize;
                let channels = supported.channels() as usize;
                let sample_format = supported.sample_format();
                let config: StreamConfig = supported.into();

                let shared_cb = Arc::clone(&shared);
                let cb_flag = Arc::clone(&capturing_flag);
                let push_mono = move |mono: &[f32]| {
                    let resampled = resample_linear(mono, in_rate, TARGET_SAMPLE_RATE);
                    if resampled.is_empty() {
                        return;
                    }
                    let level = resampled
                        .iter()
                        .fold(0.0f32, |m, &s| m.max(s.abs()))
                        .clamp(0.08, 1.0);
                    if let Ok(mut guard) = shared_cb.lock() {
                        if guard.is_capturing {
                            guard.samples.extend_from_slice(&resampled);
                            for (i, b) in guard.five_bands.iter_mut().enumerate() {
                                let weight = match i {
                                    2 => 1.0,
                                    1 | 3 => 0.85,
                                    _ => 0.65,
                                };
                                *b = (*b * 0.45 + (level * weight) * 0.55).clamp(0.10, 1.0);
                            }
                        }
                    }
                };

                let err_alive_f32 = Arc::clone(&alive_flag);
                let err_alive_i16 = Arc::clone(&alive_flag);
                let err_alive_u16 = Arc::clone(&alive_flag);
                let flag_f32 = Arc::clone(&cb_flag);
                let flag_i16 = Arc::clone(&cb_flag);
                let flag_u16 = Arc::clone(&cb_flag);

                let stream_res = match sample_format {
                    SampleFormat::F32 => device.build_input_stream(
                        &config,
                        move |data: &[f32], _| {
                            if !flag_f32.load(Ordering::Acquire) {
                                return;
                            }
                            let mono = downmix_to_mono_f32(data, channels);
                            push_mono(&mono);
                        },
                        move |_| {
                            err_alive_f32.store(false, Ordering::Release);
                        },
                        None,
                    ),
                    SampleFormat::I16 => device.build_input_stream(
                        &config,
                        move |data: &[i16], _| {
                            if !flag_i16.load(Ordering::Acquire) {
                                return;
                            }
                            let floats: Vec<f32> = data.iter().map(|&s| s as f32 / 32768.0).collect();
                            let mono = downmix_to_mono_f32(&floats, channels);
                            push_mono(&mono);
                        },
                        move |_| {
                            err_alive_i16.store(false, Ordering::Release);
                        },
                        None,
                    ),
                    SampleFormat::U16 => device.build_input_stream(
                        &config,
                        move |data: &[u16], _| {
                            if !flag_u16.load(Ordering::Acquire) {
                                return;
                            }
                            let floats: Vec<f32> = data
                                .iter()
                                .map(|&s| (s as f32 / 32768.0) - 1.0)
                                .collect();
                            let mono = downmix_to_mono_f32(&floats, channels);
                            push_mono(&mono);
                        },
                        move |_| {
                            err_alive_u16.store(false, Ordering::Release);
                        },
                        None,
                    ),
                    other => {
                        let _ = init_tx.send(Err(format!("Unsupported microphone format: {:?}", other)));
                        return;
                    }
                };

                let stream = match stream_res {
                    Ok(s) => s,
                    Err(e) => {
                        let _ = init_tx.send(Err(format!("Microphone capture error: {}", e)));
                        return;
                    }
                };

                if let Err(e) = stream.play() {
                    let _ = init_tx.send(Err(format!("Audio stream play failed: {}", e)));
                    return;
                }

                alive_flag.store(true, Ordering::Release);
                let _ = init_tx.send(Ok(()));
                while !thread_stop.load(Ordering::Acquire) && alive_flag.load(Ordering::Acquire) {
                    std::thread::park_timeout(std::time::Duration::from_millis(250));
                }
                alive_flag.store(false, Ordering::Release);
                drop(stream);
            })
            .map_err(|e| format!("Failed to spawn audio thread: {}", e))?;

        match init_rx.recv() {
            Ok(Ok(())) => {
                self.capture_thread = Some(CaptureThread {
                    stop_flag,
                    join: Some(join),
                });
                self.active_device = Some(norm_name.to_string());
                Ok(())
            }
            Ok(Err(err)) => {
                stop_flag.store(true, Ordering::Release);
                join.thread().unpark();
                let _ = join.join();
                Err(err)
            }
            Err(_) => {
                stop_flag.store(true, Ordering::Release);
                join.thread().unpark();
                let _ = join.join();
                Err("Audio thread terminated unexpectedly".to_string())
            }
        }
    }

    pub fn start(&mut self, device_name: &str) -> Result<(), String> {
        self.prewarm(device_name)?;

        {
            let mut guard = self.shared.lock().map_err(|_| "Audio lock poisoned")?;
            guard.samples.clear();
            guard.chunk_cursor = 0;
            guard.is_capturing = true;
            guard.five_bands = [0.12; 5];
        }
        self.is_capturing_flag.store(true, Ordering::Release);
        self.started_at = Some(Instant::now());
        Ok(())
    }

    pub fn five_band_levels(&self) -> [f32; 5] {
        self.shared
            .lock()
            .map(|g| g.five_bands)
            .unwrap_or([0.12; 5])
    }

    pub fn pop_ready_chunk(&self, min_secs: f64, max_secs: f64) -> Option<Vec<f32>> {
        let min_samples = (min_secs * TARGET_SAMPLE_RATE as f64) as usize;
        let max_samples = (max_secs * TARGET_SAMPLE_RATE as f64) as usize;

        let (cursor, slice) = {
            let guard = self.shared.lock().ok()?;
            if !guard.is_capturing || guard.samples.len().saturating_sub(guard.chunk_cursor) < min_samples {
                return None;
            }
            (guard.chunk_cursor, guard.samples[guard.chunk_cursor..].to_vec())
        };

        let rel_split = find_best_split_index(&slice, min_samples, max_samples)?;

        let mut guard = self.shared.lock().ok()?;
        if !guard.is_capturing || guard.chunk_cursor != cursor || cursor + rel_split > guard.samples.len() {
            return None;
        }
        let chunk = guard.samples[cursor..cursor + rel_split].to_vec();
        guard.chunk_cursor = cursor + rel_split;
        Some(chunk)
    }

    pub fn stop_tail(&mut self) -> CaptureResult {
        self.is_capturing_flag.store(false, Ordering::Release);
        let duration = self
            .started_at
            .take()
            .map(|t| t.elapsed().as_secs_f64())
            .unwrap_or(0.0);

        let (tail, all) = if let Ok(mut guard) = self.shared.lock() {
            guard.is_capturing = false;
            let all_s = std::mem::take(&mut guard.samples);
            let cursor = guard.chunk_cursor.min(all_s.len());
            let tail_s = if cursor > 0 {
                all_s[cursor..].to_vec()
            } else {
                all_s.clone()
            };
            guard.chunk_cursor = 0;
            guard.five_bands = [0.12; 5];
            (tail_s, all_s)
        } else {
            (Vec::new(), Vec::new())
        };

        CaptureResult {
            tail_samples: tail,
            all_samples: all,
            duration_seconds: duration,
        }
    }

    pub fn cancel(&mut self) {
        self.started_at = None;
        self.is_capturing_flag.store(false, Ordering::Release);
        if let Ok(mut guard) = self.shared.lock() {
            guard.is_capturing = false;
            guard.samples.clear();
            guard.chunk_cursor = 0;
            guard.five_bands = [0.12; 5];
        }
    }

    fn stop_stream_only(&mut self) {
        self.is_capturing_flag.store(false, Ordering::Release);
        self.thread_alive.store(false, Ordering::Release);
        self.active_device = None;
        if let Some(mut handle) = self.capture_thread.take() {
            handle.stop_flag.store(true, Ordering::Release);
            if let Some(join) = handle.join.take() {
                join.thread().unpark();
                let _ = join.join();
            }
        }
    }
}

impl Drop for AudioCapture {
    fn drop(&mut self) {
        self.stop_stream_only();
    }
}

fn downmix_to_mono_f32(data: &[f32], channels: usize) -> Vec<f32> {
    if channels <= 1 {
        return data.to_vec();
    }
    let frames = data.len() / channels;
    let mut mono = Vec::with_capacity(frames);
    let inv = 1.0 / channels as f32;
    for chunk in data.chunks_exact(channels) {
        mono.push(chunk.iter().sum::<f32>() * inv);
    }
    mono
}

fn resample_linear(input: &[f32], src_rate: usize, dst_rate: usize) -> Vec<f32> {
    if input.is_empty() || src_rate == 0 || src_rate == dst_rate {
        return input.to_vec();
    }
    let ratio = dst_rate as f64 / src_rate as f64;
    let out_len = ((input.len() as f64) * ratio).round().max(1.0) as usize;
    let mut out = Vec::with_capacity(out_len);
    for i in 0..out_len {
        let src_pos = (i as f64) / ratio;
        let idx = (src_pos as usize).min(input.len() - 1);
        let frac = (src_pos - idx as f64) as f32;
        let s0 = input[idx];
        let s1 = input[(idx + 1).min(input.len() - 1)];
        out.push(s0 + (s1 - s0) * frac);
    }
    out
}
