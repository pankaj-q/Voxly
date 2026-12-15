use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::fs;
use std::path::PathBuf;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum TranscriptionBackend {
    Groq,
    OpenAI,
    WindowsSpeech,
    LocalWhisper,
}

impl Default for TranscriptionBackend {
    fn default() -> Self {
        Self::WindowsSpeech
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum CleanupMode {
    Off,
    RulesOnly,
    CloudLLM,
}

impl Default for CleanupMode {
    fn default() -> Self {
        Self::RulesOnly
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum HotkeyPreset {
    RightAlt,
    RightCtrl,
    CtrlSpace,
    AltSpace,
    F9,
}

impl Default for HotkeyPreset {
    fn default() -> Self {
        Self::RightAlt
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum RecordingTriggerMode {
    HoldAndDoubleTap,
    HoldOnly,
    ToggleTap,
}

impl Default for RecordingTriggerMode {
    fn default() -> Self {
        Self::HoldAndDoubleTap
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum RecordingIndicatorStyle {
    Waveform5,
    GlowingOrb,
    PulseBar,
}

impl Default for RecordingIndicatorStyle {
    fn default() -> Self {
        Self::Waveform5
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DictionaryEntry {
    pub id: String,
    pub spoken: String,
    pub replacement: String,
    pub is_snippet: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TranscriptRecord {
    pub id: String,
    pub raw_text: String,
    pub final_text: String,
    pub target_app_name: String,
    pub duration_seconds: f64,
    pub word_count: usize,
    pub backend_name: String,
    pub timestamp_unix: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AppConfig {
    pub backend: TranscriptionBackend,
    pub cleanup_mode: CleanupMode,
    pub hotkey_preset: HotkeyPreset,
    pub trigger_mode: RecordingTriggerMode,
    pub language_code: String,
    pub selected_mic_name: String,
    pub play_sound_cues: bool,
    pub ui_sound_effects_enabled: bool,
    pub ui_sound_overrides: HashMap<String, String>,
    pub start_sound_name: String,
    pub stop_sound_name: String,
    pub sound_volume: f32,
    pub indicator_style: RecordingIndicatorStyle,
    pub restore_clipboard: bool,
    pub auto_enter_after_paste: bool,
    pub remove_filler_words: bool,
    pub cloud_llm_base_url: String,
    pub cloud_llm_model: String,
    pub telemetry_enabled: bool,
    pub dictionary_entries: Vec<DictionaryEntry>,
    pub history: Vec<TranscriptRecord>,
}

impl Default for AppConfig {
    fn default() -> Self {
        Self {
            backend: TranscriptionBackend::default(),
            cleanup_mode: CleanupMode::RulesOnly,
            hotkey_preset: HotkeyPreset::RightAlt,
            trigger_mode: RecordingTriggerMode::HoldAndDoubleTap,
            language_code: "en".to_string(),
            selected_mic_name: "default".to_string(),
            play_sound_cues: true,
            ui_sound_effects_enabled: true,
            ui_sound_overrides: HashMap::new(),
            start_sound_name: "kenney:click_004".to_string(),
            stop_sound_name: "kenney:drop_002".to_string(),
            sound_volume: 0.75,
            indicator_style: RecordingIndicatorStyle::Waveform5,
            restore_clipboard: true,
            auto_enter_after_paste: false,
            remove_filler_words: true,
            cloud_llm_base_url: "https://api.groq.com/openai/v1/chat/completions".to_string(),
            cloud_llm_model: "llama-3.3-70b-versatile".to_string(),
            telemetry_enabled: true,
            dictionary_entries: vec![
                DictionaryEntry {
                    id: uuid::Uuid::new_v4().to_string(),
                    spoken: "voxly".to_string(),
                    replacement: "Voxly".to_string(),
                    is_snippet: false,
                },
            ],
            history: Vec::new(),
        }
    }
}

pub fn user_data_dir() -> PathBuf {
    if let Ok(app_data) = std::env::var("APPDATA") {
        PathBuf::from(app_data).join("Voxly")
    } else if let Ok(home) = std::env::var("HOME") {
        PathBuf::from(home).join(".voxly")
    } else {
        PathBuf::from(".voxly")
    }
}

pub fn local_models_dir() -> PathBuf {
    if let Ok(local_app_data) = std::env::var("LOCALAPPDATA") {
        PathBuf::from(local_app_data).join("Voxly").join("Models")
    } else {
        user_data_dir().join("Models")
    }
}

impl AppConfig {
    pub fn config_path() -> PathBuf {
        user_data_dir().join("config.json")
    }

    pub fn load() -> Self {
        let path = Self::config_path();
        if let Ok(raw) = fs::read_to_string(path) {
            if let Ok(mut parsed) = serde_json::from_str::<Self>(&raw) {
                if parsed.history.len() > 200 {
                    parsed.history.truncate(200);
                }
                return parsed;
            }
        }
        Self::default()
    }

    pub fn save(&self) -> Result<(), String> {
        let path = Self::config_path();
        if let Some(parent) = path.parent() {
            fs::create_dir_all(parent).map_err(|e| e.to_string())?;
        }
        let json = serde_json::to_string_pretty(self).map_err(|e| e.to_string())?;
        let tmp = path.with_extension("json.tmp");
        fs::write(&tmp, json).map_err(|e| e.to_string())?;
        fs::rename(&tmp, &path).map_err(|e| e.to_string())?;
        Ok(())
    }
}
