use crate::model_manager::{
    delete_model as delete_local_model, ensure_whisper_cli_and_model, list_models_status,
    DownloadStatus, WhisperModelEntry,
};
use crate::transcription::{
    polish_with_cloud_llm, prewarm_local_whisper_server, shutdown_whisper_server, transcribe_samples,
};
use serde::Serialize;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, SystemTime, UNIX_EPOCH};
use tauri::{AppHandle, Emitter};
use voxly_audio::capture::AudioCapture;
use voxly_audio::dsp::has_active_speech;
use voxly_core::models::{AppConfig, CleanupMode, TranscriptRecord, TranscriptionBackend};
use voxly_core::secrets::{load_secrets, save_secrets, ApiSecrets};
use voxly_core::text_processor::{is_hinglish_mode, process_local_pipeline};
use voxly_core::updater::{
    current_windows_target_key, extract_safe_zip_to_dir, is_newer_version, verify_sha256_hex,
    verify_signed_manifest, SignedManifest,
};
use voxly_win32::hotkeys::{HotkeyAction, HotkeyManager};
use voxly_win32::hud::{FloatingHud, HudPhase};
use voxly_win32::paster::{frontmost_app_name, insert_text_at_cursor};
use voxly_win32::permissions::{check_microphone_privacy_allowed, WindowsPermissionsStatus};
use voxly_win32::sounds::play_cue_by_name;

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct UiStateSnapshot {
    pub version: String,
    pub phase: String,
    pub last_error: Option<String>,
    pub config: AppConfig,
    pub has_groq_key: bool,
    pub has_open_ai_key: bool,
    pub has_cloud_llm_key: bool,
    pub microphones: Vec<String>,
    pub total_words: usize,
    pub estimated_minutes_saved: f64,
    pub models: Vec<WhisperModelEntry>,
    pub download_status: DownloadStatus,
    pub permissions: WindowsPermissionsStatus,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct UpdateCheckResponse {
    pub status: String, // "up_to_date" | "update_available" | "unavailable"
    pub current_version: String,
    pub latest_version: Option<String>,
    pub install_command: Option<String>,
    pub message: Option<String>,
}

pub struct AppCoordinator {
    app_handle: AppHandle,
    rt: tokio::runtime::Runtime,
    pub config: Mutex<AppConfig>,
    pub secrets: Mutex<ApiSecrets>,
    capture: Arc<Mutex<AudioCapture>>,
    hud: Arc<FloatingHud>,
    hotkeys: Mutex<Option<HotkeyManager>>,
    is_listening: Arc<AtomicBool>,
    is_busy: Arc<AtomicBool>,
    session_seq: Arc<AtomicU64>,
    chunk_texts: Arc<Mutex<Vec<String>>>,
    chunk_worker: Mutex<Option<tokio::task::JoinHandle<()>>>,
    last_error: Mutex<Option<String>>,
    phase_label: Mutex<String>,
    download_status: Mutex<DownloadStatus>,
}

struct FinishCleanupGuard {
    coord: Arc<AppCoordinator>,
    session_id: u64,
}

impl Drop for FinishCleanupGuard {
    fn drop(&mut self) {
        if self.coord.session_seq.load(Ordering::SeqCst) == self.session_id {
            self.coord.hud.set_phase(HudPhase::Hidden);
            if let Ok(mut p) = self.coord.phase_label.lock() {
                *p = "idle".to_string();
            }
            if let Ok(hk) = self.coord.hotkeys.lock() {
                if let Some(h) = hk.as_ref() {
                    h.reset_to_idle();
                }
            }
            self.coord.is_busy.store(false, Ordering::SeqCst);
            self.coord.emit_snapshot();
        }
    }
}

impl AppCoordinator {
    pub fn new(app_handle: AppHandle) -> Arc<Self> {
        let config = AppConfig::load();
        let secrets = load_secrets();
        let rt = tokio::runtime::Runtime::new().expect("Tokio runtime init failed");
        let coordinator = Arc::new(Self {
            app_handle,
            rt,
            config: Mutex::new(config),
            secrets: Mutex::new(secrets),
            capture: Arc::new(Mutex::new(AudioCapture::new())),
            hud: Arc::new(FloatingHud::new()),
            hotkeys: Mutex::new(None),
            is_listening: Arc::new(AtomicBool::new(false)),
            is_busy: Arc::new(AtomicBool::new(false)),
            session_seq: Arc::new(AtomicU64::new(0)),
            chunk_texts: Arc::new(Mutex::new(Vec::new())),
            chunk_worker: Mutex::new(None),
            last_error: Mutex::new(None),
            phase_label: Mutex::new("idle".to_string()),
            download_status: Mutex::new(DownloadStatus {
                active_model_id: None,
                progress: 0.0,
                stage_label: String::new(),
            }),
        });

        let cfg = coordinator.config.lock().map(|g| g.clone()).unwrap_or_default();
        let coord_weak = Arc::downgrade(&coordinator);
        let hk = HotkeyManager::start(cfg.hotkey_preset, cfg.trigger_mode, move |action| {
            if let Some(coord) = coord_weak.upgrade() {
                coord.handle_hotkey_action(action);
            }
        });
        if let Ok(mut guard) = coordinator.hotkeys.lock() {
            *guard = Some(hk);
        }

        // Pre-warm audio capture & local Whisper server in the background for instant <5ms response
        let mic_name = cfg.selected_mic_name.clone();
        let cap_arc = Arc::clone(&coordinator.capture);
        std::thread::spawn(move || {
            if let Ok(mut cap) = cap_arc.lock() {
                let _ = cap.prewarm(&mic_name);
            }
        });
        if cfg.backend == TranscriptionBackend::LocalWhisper {
            let model_id = cfg.whisper_model.clone();
            coordinator.rt.spawn(async move {
                prewarm_local_whisper_server(&model_id).await;
            });
        }

        coordinator
    }

    pub fn snapshot(&self) -> UiStateSnapshot {
        let cfg = self.config.lock().map(|g| g.clone()).unwrap_or_default();
        let sec = self.secrets.lock().map(|g| g.clone()).unwrap_or_default();
        let phase = self.phase_label.lock().map(|g| g.clone()).unwrap_or_else(|_| "idle".to_string());
        let last_error = self.last_error.lock().ok().and_then(|g| g.clone());
        let total_words: usize = cfg.history.iter().map(|h| h.word_count).sum();
        let w = total_words as f64;
        let saved = ((w / 40.0) - (w / 140.0)).max(0.0);

        let mics = AudioCapture::list_input_devices();
        let has_mics = mics.len() > 1;
        let hook_ok = self
            .hotkeys
            .lock()
            .ok()
            .and_then(|g| g.as_ref().map(|h| h.is_active()))
            .unwrap_or(false);
        let exe_path = std::env::current_exe()
            .map(|p| p.display().to_string())
            .unwrap_or_else(|_| "Voxly.exe".to_string());
        let dl_status = self
            .download_status
            .lock()
            .map(|g| g.clone())
            .unwrap_or(DownloadStatus {
                active_model_id: None,
                progress: 0.0,
                stage_label: String::new(),
            });

        UiStateSnapshot {
            version: env!("CARGO_PKG_VERSION").to_string(),
            phase,
            last_error,
            has_groq_key: !sec.groq_api_key.trim().is_empty(),
            has_open_ai_key: !sec.open_ai_api_key.trim().is_empty(),
            has_cloud_llm_key: !sec.cloud_llm_api_key.trim().is_empty(),
            microphones: mics,
            total_words,
            estimated_minutes_saved: saved,
            models: list_models_status(),
            download_status: dl_status,
            permissions: WindowsPermissionsStatus {
                microphone_allowed: check_microphone_privacy_allowed(has_mics),
                hotkey_hook_active: hook_ok,
                clipboard_ready: true,
                running_exe_path: exe_path,
                speech_pack_note: "Optional — only needed when using Windows Speech (Built-in).".to_string(),
            },
            config: cfg,
        }
    }

    fn emit_snapshot(&self) {
        let snap = self.snapshot();
        let _ = self.app_handle.emit("voxly://state", snap);
    }

    fn emit_download_progress(&self, status: &DownloadStatus) {
        let _ = self.app_handle.emit("voxly://download-progress", status.clone());
    }

    pub fn handle_hotkey_action(self: &Arc<Self>, action: HotkeyAction) {
        match action {
            HotkeyAction::StartRecording { hands_free } => self.start_recording(hands_free),
            HotkeyAction::PromoteToHandsFree => {
                if self.is_listening.load(Ordering::SeqCst) {
                    if let Ok(mut p) = self.phase_label.lock() {
                        *p = "listening (locked)".to_string();
                    }
                    self.emit_snapshot();
                }
            }
            HotkeyAction::FinishRecording => self.finish_recording(),
            HotkeyAction::CancelRecording => self.cancel_recording(),
        }
    }

    pub fn toggle_manual_recording(self: &Arc<Self>) {
        if self.is_listening.load(Ordering::SeqCst) {
            self.finish_recording();
        } else if self.is_busy.load(Ordering::SeqCst) {
            self.cancel_recording();
        } else {
            self.start_recording(true);
        }
    }

    pub fn start_recording(self: &Arc<Self>, hands_free: bool) {
        if self.is_listening.load(Ordering::SeqCst) {
            return;
        }
        if self.is_busy.load(Ordering::SeqCst) {
            if let Ok(hk) = self.hotkeys.lock() {
                if let Some(h) = hk.as_ref() {
                    h.reset_to_idle();
                }
            }
            return;
        }
        let cfg = self.config.lock().map(|g| g.clone()).unwrap_or_default();

        if let Ok(mut chunks) = self.chunk_texts.lock() {
            chunks.clear();
        }
        if let Ok(mut err) = self.last_error.lock() {
            *err = None;
        }

        // Play start cue and display HUD immediately like macOS while pre-warmed mic flips on (<1ms)
        self.hud.set_phase(HudPhase::Listening {
            bars: [0.16, 0.24, 0.34, 0.24, 0.16],
            hands_free,
            style: cfg.indicator_style,
        });
        if cfg.play_sound_cues {
            play_cue_by_name(&cfg.start_sound_name);
        }

        let start_res = self
            .capture
            .lock()
            .map_err(|_| "Audio capture lock error".to_string())
            .and_then(|mut c| c.start(&cfg.selected_mic_name));

        if let Err(e) = start_res {
            if let Ok(mut err) = self.last_error.lock() {
                *err = Some(e.clone());
            }
            if let Ok(hk) = self.hotkeys.lock() {
                if let Some(h) = hk.as_ref() {
                    h.reset_to_idle();
                }
            }
            self.hud.set_phase(HudPhase::Notice {
                message: e,
                is_error: true,
            });
            let hud_clone = Arc::clone(&self.hud);
            self.rt.spawn(async move {
                tokio::time::sleep(Duration::from_millis(2000)).await;
                hud_clone.set_phase(HudPhase::Hidden);
            });
            self.emit_snapshot();
            return;
        }

        let session_id = self.session_seq.fetch_add(1, Ordering::SeqCst) + 1;
        self.is_listening.store(true, Ordering::SeqCst);
        if let Ok(mut p) = self.phase_label.lock() {
            *p = if hands_free {
                "listening (locked)".to_string()
            } else {
                "listening".to_string()
            };
        }
        self.emit_snapshot();

        // Background HUD meter + pause-bounded chunk worker while user speaks
        let coord = Arc::clone(self);
        let worker_handle = self.rt.spawn(async move {
            let mut tick_count = 0u64;
            while coord.is_listening.load(Ordering::SeqCst)
                && coord.session_seq.load(Ordering::SeqCst) == session_id
            {
                let bars = coord
                    .capture
                    .lock()
                    .map(|c| c.five_band_levels())
                    .unwrap_or([0.12; 5]);
                let style = coord
                    .config
                    .lock()
                    .map(|g| g.indicator_style)
                    .unwrap_or_default();
                if coord.is_listening.load(Ordering::SeqCst)
                    && coord.session_seq.load(Ordering::SeqCst) == session_id
                {
                    coord.hud.set_phase(HudPhase::Listening {
                        bars,
                        hands_free,
                        style,
                    });
                }

                tick_count += 1;
                if tick_count % 10 == 0 {
                    let ready = coord
                        .capture
                        .lock()
                        .ok()
                        .and_then(|c| c.pop_ready_chunk(9.0, 16.0));
                    if let Some(chunk) = ready {
                        if has_active_speech(&chunk) {
                            let cfg_snap = coord.config.lock().map(|g| g.clone()).unwrap_or_default();
                            let sec_snap = coord.secrets.lock().map(|g| g.clone()).unwrap_or_default();
                            if let Ok(Ok(txt)) = tokio::time::timeout(
                                Duration::from_secs(25),
                                transcribe_samples(&chunk, &cfg_snap, &sec_snap),
                            )
                            .await
                            {
                                let clean = txt.trim().to_string();
                                if !clean.is_empty()
                                    && coord.session_seq.load(Ordering::SeqCst) == session_id
                                    && coord.is_listening.load(Ordering::SeqCst)
                                {
                                    if let Ok(mut list) = coord.chunk_texts.lock() {
                                        list.push(clean);
                                    }
                                }
                            }
                        }
                    }
                }
                tokio::time::sleep(Duration::from_millis(35)).await;
            }
        });
        if let Ok(mut worker_guard) = self.chunk_worker.lock() {
            if let Some(prev) = worker_guard.replace(worker_handle) {
                prev.abort();
            }
        }
    }

    pub fn cancel_recording(&self) {
        self.session_seq.fetch_add(1, Ordering::SeqCst);
        let was_listening = self.is_listening.swap(false, Ordering::SeqCst);
        let was_busy = self.is_busy.swap(false, Ordering::SeqCst);
        if !was_listening && !was_busy {
            self.hud.set_phase(HudPhase::Hidden);
            return;
        }
        if let Ok(mut worker_guard) = self.chunk_worker.lock() {
            if let Some(handle) = worker_guard.take() {
                handle.abort();
            }
        }
        if let Ok(mut cap) = self.capture.lock() {
            cap.cancel();
        }
        if let Ok(mut chunks) = self.chunk_texts.lock() {
            chunks.clear();
        }
        if let Ok(hk) = self.hotkeys.lock() {
            if let Some(h) = hk.as_ref() {
                h.reset_to_idle();
            }
        }
        self.hud.set_phase(HudPhase::Hidden);
        if let Ok(mut p) = self.phase_label.lock() {
            *p = "idle".to_string();
        }
        self.emit_snapshot();
    }

    pub fn finish_recording(self: &Arc<Self>) {
        if !self.is_listening.swap(false, Ordering::SeqCst) {
            return;
        }
        let session_id = self.session_seq.load(Ordering::SeqCst);
        self.is_busy.store(true, Ordering::SeqCst);

        let coord = Arc::clone(self);
        let worker_handle = self.chunk_worker.lock().ok().and_then(|mut g| g.take());
        self.rt.spawn(async move {
            let _cleanup = FinishCleanupGuard {
                coord: Arc::clone(&coord),
                session_id,
            };

            let cfg = coord.config.lock().map(|g| g.clone()).unwrap_or_default();
            let sec = coord.secrets.lock().map(|g| g.clone()).unwrap_or_default();

            // Stop capture FIRST & play stop sound immediately upon key release (matching macOS)
            tokio::time::sleep(Duration::from_millis(20)).await;
            let captured = coord
                .capture
                .lock()
                .ok()
                .map(|mut c| c.stop_tail());

            if cfg.play_sound_cues {
                play_cue_by_name(&cfg.stop_sound_name);
            }
            if let Ok(hk) = coord.hotkeys.lock() {
                if let Some(h) = hk.as_ref() {
                    h.reset_to_idle();
                }
            }

            let Some(cap) = captured else {
                return;
            };

            if cap.all_samples.len() <= 2000 || cap.duration_seconds < 0.12 {
                if let Some(handle) = worker_handle {
                    handle.abort();
                }
                return;
            }

            if coord.session_seq.load(Ordering::SeqCst) != session_id {
                return;
            }
            coord.hud.set_phase(HudPhase::Transcribing {
                style: cfg.indicator_style,
            });
            if let Ok(mut p) = coord.phase_label.lock() {
                *p = "transcribing".to_string();
            }
            coord.emit_snapshot();

            // Wait briefly for any in-flight chunk worker; if it stalls, fall back cleanly to all_samples
            let mut chunk_timed_out = false;
            if let Some(handle) = worker_handle {
                if tokio::time::timeout(Duration::from_secs(3), handle).await.is_err() {
                    chunk_timed_out = true;
                }
            }

            if coord.session_seq.load(Ordering::SeqCst) != session_id {
                return;
            }

            let prefix_chunks = if chunk_timed_out {
                Vec::new()
            } else {
                coord
                    .chunk_texts
                    .lock()
                    .map(|mut l| std::mem::take(&mut *l))
                    .unwrap_or_default()
            };

            let raw_res = if !prefix_chunks.is_empty() {
                let mut parts = prefix_chunks;
                if cap.tail_samples.len() > 1600 && has_active_speech(&cap.tail_samples) {
                    match tokio::time::timeout(
                        Duration::from_secs(32),
                        transcribe_samples(&cap.tail_samples, &cfg, &sec),
                    )
                    .await
                    {
                        Ok(Ok(tail)) => {
                            let clean = tail.trim().to_string();
                            if !clean.is_empty() {
                                parts.push(clean);
                            }
                            Ok(parts.join(" "))
                        }
                        Ok(Err(e)) => Err(e),
                        Err(_) => Err("Transcription timed out.".to_string()),
                    }
                } else {
                    Ok(parts.join(" "))
                }
            } else {
                match tokio::time::timeout(
                    Duration::from_secs(35),
                    transcribe_samples(&cap.all_samples, &cfg, &sec),
                )
                .await
                {
                    Ok(res) => res,
                    Err(_) => Err("Transcription timed out.".to_string()),
                }
            };

            if coord.session_seq.load(Ordering::SeqCst) != session_id {
                return;
            }

            match raw_res {
                Ok(raw_text) => {
                    let trimmed = raw_text.trim().to_string();
                    if !trimmed.is_empty() {
                        let target_app = frontmost_app_name();
                        let rules_enabled = cfg.cleanup_mode != CleanupMode::Off;
                        let mut final_text = process_local_pipeline(
                            &trimmed,
                            &cfg.language_code,
                            rules_enabled,
                            cfg.remove_filler_words,
                            &cfg.dictionary_entries,
                        );

                        if cfg.cleanup_mode == CleanupMode::CloudLLM {
                            if let Ok(Some(polished)) = tokio::time::timeout(
                                Duration::from_secs(16),
                                polish_with_cloud_llm(
                                    &final_text,
                                    &target_app,
                                    is_hinglish_mode(&cfg.language_code),
                                    &cfg,
                                    &sec,
                                ),
                            )
                            .await
                            {
                                final_text = polished;
                            }
                        }

                        if !final_text.is_empty() {
                            let pasted = insert_text_at_cursor(
                                &final_text,
                                cfg.restore_clipboard,
                                cfg.auto_enter_after_paste,
                            );
                            let wc = final_text.split_whitespace().count();
                            let now_unix = SystemTime::now()
                                .duration_since(UNIX_EPOCH)
                                .map(|d| d.as_secs() as i64)
                                .unwrap_or(0);
                            if let Ok(mut cfg_guard) = coord.config.lock() {
                                cfg_guard.history.insert(
                                    0,
                                    TranscriptRecord {
                                        id: uuid::Uuid::new_v4().to_string(),
                                        raw_text: trimmed,
                                        final_text: final_text.clone(),
                                        target_app_name: target_app,
                                        duration_seconds: cap.duration_seconds,
                                        word_count: wc,
                                        backend_name: format!("{:?}", cfg.backend),
                                        timestamp_unix: now_unix,
                                    },
                                );
                                if cfg_guard.history.len() > 200 {
                                    cfg_guard.history.truncate(200);
                                }
                                let _ = cfg_guard.save();
                            }
                            if !pasted {
                                if let Ok(mut err) = coord.last_error.lock() {
                                    *err = Some("Copied to clipboard (SendInput blocked by elevated app)".to_string());
                                }
                            }
                        }
                    }
                }
                Err(e) => {
                    if let Ok(mut err) = coord.last_error.lock() {
                        *err = Some(e.clone());
                    }
                    coord.hud.set_phase(HudPhase::Notice {
                        message: e,
                        is_error: true,
                    });
                    tokio::time::sleep(Duration::from_millis(1800)).await;
                }
            }
        });
    }

    pub fn update_config(&self, next: AppConfig) -> Result<UiStateSnapshot, String> {
        let hotkey_preset = next.hotkey_preset;
        let trigger_mode = next.trigger_mode;
        let prev = self.config.lock().map(|g| g.clone()).unwrap_or_default();
        let mic_changed = prev.selected_mic_name != next.selected_mic_name;
        let model_changed = prev.whisper_model != next.whisper_model;
        let backend_changed = prev.backend != next.backend;
        let next_mic = next.selected_mic_name.clone();
        let next_model = next.whisper_model.clone();
        let next_backend = next.backend;

        next.save()?;
        if let Ok(mut guard) = self.config.lock() {
            *guard = next;
        }
        if let Ok(hk) = self.hotkeys.lock() {
            if let Some(h) = hk.as_ref() {
                h.reconfigure(hotkey_preset, trigger_mode);
            }
        }
        if mic_changed {
            let cap_arc = Arc::clone(&self.capture);
            std::thread::spawn(move || {
                if let Ok(mut cap) = cap_arc.lock() {
                    let _ = cap.prewarm(&next_mic);
                }
            });
        }
        if backend_changed || model_changed {
            if next_backend == TranscriptionBackend::LocalWhisper {
                self.rt.spawn(async move {
                    prewarm_local_whisper_server(&next_model).await;
                });
            } else {
                shutdown_whisper_server();
            }
        }
        let snap = self.snapshot();
        self.emit_snapshot();
        Ok(snap)
    }

    pub fn update_secrets(&self, groq: String, openai: String, llm: String) -> Result<UiStateSnapshot, String> {
        let mut next = self.secrets.lock().map(|g| g.clone()).unwrap_or_default();
        if !groq.trim().is_empty() {
            next.groq_api_key = groq.trim().to_string();
        }
        if !openai.trim().is_empty() {
            next.open_ai_api_key = openai.trim().to_string();
        }
        if !llm.trim().is_empty() {
            next.cloud_llm_api_key = llm.trim().to_string();
        }
        save_secrets(&next)?;
        if let Ok(mut guard) = self.secrets.lock() {
            *guard = next;
        }
        let snap = self.snapshot();
        self.emit_snapshot();
        Ok(snap)
    }

    pub fn clear_secret(&self, provider: &str) -> Result<UiStateSnapshot, String> {
        let mut next = self.secrets.lock().map(|g| g.clone()).unwrap_or_default();
        match provider {
            "groq" => next.groq_api_key.clear(),
            "openai" => next.open_ai_api_key.clear(),
            "cloudLlm" => next.cloud_llm_api_key.clear(),
            _ => return Err("Unknown API provider".to_string()),
        }
        save_secrets(&next)?;
        if let Ok(mut guard) = self.secrets.lock() {
            *guard = next;
        }
        let snap = self.snapshot();
        self.emit_snapshot();
        Ok(snap)
    }

    pub fn select_model(&self, model_id: String) -> Result<UiStateSnapshot, String> {
        let mut next = self.config.lock().map(|g| g.clone()).unwrap_or_default();
        next.whisper_model = model_id;
        self.update_config(next)
    }

    pub async fn download_model_async(self: &Arc<Self>, model_id: String) -> Result<UiStateSnapshot, String> {
        if self
            .download_status
            .lock()
            .ok()
            .and_then(|dl| dl.active_model_id.clone())
            .is_some()
        {
            return Err("A model download is already in progress.".to_string());
        }
        let _ = self.select_model(model_id.clone());
        let initial_dl = DownloadStatus {
            active_model_id: Some(model_id.clone()),
            progress: 0.02,
            stage_label: "Preparing download…".to_string(),
        };
        if let Ok(mut dl) = self.download_status.lock() {
            *dl = initial_dl.clone();
        }
        self.emit_snapshot();

        let coord = Arc::clone(self);
        let res = ensure_whisper_cli_and_model(&model_id, |progress, label| {
            let status = DownloadStatus {
                active_model_id: Some(model_id.clone()),
                progress,
                stage_label: label,
            };
            if let Ok(mut dl) = coord.download_status.lock() {
                *dl = status.clone();
            }
            coord.emit_download_progress(&status);
        })
        .await;

        if let Ok(mut dl) = self.download_status.lock() {
            dl.active_model_id = None;
            dl.progress = 0.0;
            dl.stage_label.clear();
        }
        if let Err(err) = res {
            if let Ok(mut e) = self.last_error.lock() {
                *e = Some(err.clone());
            }
            self.emit_snapshot();
            return Err(err);
        }
        if self.config.lock().map(|g| g.backend).unwrap_or_default() == TranscriptionBackend::LocalWhisper {
            let warm_id = model_id;
            self.rt.spawn(async move {
                prewarm_local_whisper_server(&warm_id).await;
            });
        }
        let snap = self.snapshot();
        self.emit_snapshot();
        Ok(snap)
    }

    pub fn delete_model_entry(&self, model_id: &str) -> Result<UiStateSnapshot, String> {
        shutdown_whisper_server();
        delete_local_model(model_id)?;
        let snap = self.snapshot();
        self.emit_snapshot();
        Ok(snap)
    }

    pub fn restart_hotkey_hook(self: &Arc<Self>) -> UiStateSnapshot {
        let cfg = self.config.lock().map(|g| g.clone()).unwrap_or_default();
        if let Ok(mut guard) = self.hotkeys.lock() {
            if let Some(old) = guard.take() {
                old.stop();
            }
            let coord_weak = Arc::downgrade(self);
            let hk = HotkeyManager::start(cfg.hotkey_preset, cfg.trigger_mode, move |action| {
                if let Some(coord) = coord_weak.upgrade() {
                    coord.handle_hotkey_action(action);
                }
            });
            *guard = Some(hk);
        }
        let snap = self.snapshot();
        self.emit_snapshot();
        snap
    }

    pub async fn check_updates_async(&self) -> UpdateCheckResponse {
        let current = env!("CARGO_PKG_VERSION").to_string();

        #[derive(serde::Deserialize)]
        struct RegistryPayload {
            version: String,
            dist: Option<DistPayload>,
        }
        #[derive(serde::Deserialize)]
        struct DistPayload {
            tarball: Option<String>,
            integrity: Option<String>,
        }

        let Ok(client) = reqwest::Client::builder().timeout(Duration::from_secs(8)).build() else {
            return UpdateCheckResponse {
                status: "unavailable".into(),
                current_version: current,
                latest_version: None,
                install_command: None,
                message: Some("HTTP client failed".into()),
            };
        };

        let Ok(resp) = client.get("https://registry.npmjs.org/voxly/latest").send().await else {
            return UpdateCheckResponse {
                status: "unavailable".into(),
                current_version: current,
                latest_version: None,
                install_command: None,
                message: Some("Offline or npm registry unreachable.".into()),
            };
        };
        if !resp.status().is_success() {
            return UpdateCheckResponse {
                status: "unavailable".into(),
                current_version: current,
                latest_version: None,
                install_command: None,
                message: Some(format!("Registry returned HTTP {}", resp.status().as_u16())),
            };
        }
        let Ok(payload) = resp.json::<RegistryPayload>().await else {
            return UpdateCheckResponse {
                status: "unavailable".into(),
                current_version: current,
                latest_version: None,
                install_command: None,
                message: Some("Invalid registry response.".into()),
            };
        };

        if is_newer_version(&payload.version, &current) {
            let _ = (payload.dist.as_ref().and_then(|d| d.tarball.as_ref()), payload.dist.as_ref().and_then(|d| d.integrity.as_ref()));
            UpdateCheckResponse {
                status: "update_available".into(),
                current_version: current,
                latest_version: Some(payload.version),
                install_command: Some("npm install -g voxly@latest && voxly".into()),
                message: None,
            }
        } else {
            UpdateCheckResponse {
                status: "up_to_date".into(),
                current_version: current,
                latest_version: Some(payload.version),
                install_command: None,
                message: None,
            }
        }
    }

    pub async fn install_update_async(&self, target_version: Option<String>) -> Result<String, String> {
        let exe = std::env::current_exe().map_err(|e| e.to_string())?;
        let install_dir = exe
            .parent()
            .ok_or_else(|| "Missing executable directory".to_string())?
            .to_path_buf();
        let probe_file = install_dir.join(format!(".voxly-write-test-{}", std::process::id()));
        if std::fs::write(&probe_file, b"ok").is_err() {
            return Err("Install folder is read-only. Update in Terminal/PowerShell: npm install -g voxly@latest && voxly".into());
        }
        let _ = std::fs::remove_file(&probe_file);

        let latest = match target_version.filter(|s| !s.trim().is_empty()) {
            Some(v) => v,
            None => match self.check_updates_async().await.latest_version {
                Some(v) => v,
                None => return Err("Could not determine latest version from npm registry.".into()),
            },
        };
        let manifest_url = format!(
            "https://github.com/pankaj-q/Voxly/releases/download/v{}/manifest.json",
            latest
        );
        let target_key = current_windows_target_key();

        let client = reqwest::Client::builder()
            .timeout(Duration::from_secs(30))
            .build()
            .map_err(|e| e.to_string())?;
        let manifest_resp = client.get(&manifest_url).send().await.map_err(|e| e.to_string())?;
        if !manifest_resp.status().is_success() {
            return Err(format!(
                "Release manifest v{} not available yet (HTTP {}). Run: npm install -g voxly@latest",
                latest,
                manifest_resp.status().as_u16()
            ));
        }
        let manifest: SignedManifest = manifest_resp.json().await.map_err(|e| e.to_string())?;
        verify_signed_manifest(&manifest, &latest, "voxly")?;

        let artifact = manifest
            .artifacts
            .get(target_key)
            .ok_or_else(|| format!("No signed Windows artifact found for {}", target_key))?;

        let zip_resp = client.get(&artifact.url).send().await.map_err(|e| e.to_string())?;
        if !zip_resp.status().is_success() {
            return Err(format!("Failed to download Windows update archive (HTTP {})", zip_resp.status().as_u16()));
        }
        let zip_bytes = zip_resp.bytes().await.map_err(|e| e.to_string())?;
        if zip_bytes.len() as u64 != artifact.size {
            return Err("Downloaded archive size mismatch against signed manifest.".into());
        }
        if !verify_sha256_hex(&zip_bytes, &artifact.sha256) {
            return Err("Downloaded archive SHA-256 verification failed.".into());
        }

        let staging = std::env::temp_dir().join(format!("voxly-update-{}-{}", latest, std::process::id()));
        let _ = std::fs::remove_dir_all(&staging);
        std::fs::create_dir_all(&staging).map_err(|e| e.to_string())?;
        extract_safe_zip_to_dir(&zip_bytes, &artifact.sha256, "Voxly", &staging)?;

        #[cfg(windows)]
        {
            use std::os::windows::process::CommandExt;
            const CREATE_NO_WINDOW: u32 = 0x08000000;
            let script_path = std::env::temp_dir().join(format!("voxly-swap-update-{}.cmd", std::process::id()));
            let script = format!(
                "@echo off\r\ntimeout /t 2 /nobreak >nul\r\nxcopy /E /Y /I \"{}\\*\" \"{}\" >nul\r\nif errorlevel 1 exit /b 1\r\nrmdir /S /Q \"{}\"\r\nstart \"\" \"{}\"\r\ndel /f /q \"%~f0\" >nul 2>&1\r\n",
                staging.display(),
                install_dir.display(),
                staging.display(),
                exe.display()
            );
            std::fs::write(&script_path, script).map_err(|e| e.to_string())?;
            std::process::Command::new("cmd.exe")
                .args(["/C", &script_path.to_string_lossy()])
                .creation_flags(CREATE_NO_WINDOW)
                .spawn()
                .map_err(|e| e.to_string())?;
            std::thread::spawn(|| {
                std::thread::sleep(Duration::from_millis(350));
                std::process::exit(0);
            });
        }
        #[cfg(not(windows))]
        {
            let _ = (staging, install_dir, exe);
        }

        Ok(format!("Verified Ed25519 + SHA-256 for v{}. Restarting...", latest))
    }
}
