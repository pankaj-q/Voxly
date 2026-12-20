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
        Self::LocalWhisper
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
    F8,
}

impl Default for HotkeyPreset {
    fn default() -> Self {
        Self::CtrlSpace
    }
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct WhisperModelInfo {
    pub id: String,
    pub display_name: String,
    pub short_label: String,
    pub filename: String,
    pub download_url: String,
    pub expected_bytes: u64,
    pub size_label: String,
    pub description: String,
    pub is_multilingual: bool,
}

pub fn whisper_model_catalog() -> Vec<WhisperModelInfo> {
    vec![
        WhisperModelInfo {
            id: "tiny.en".into(),
            display_name: "Tiny English (~75 MB)".into(),
            short_label: "Tiny.en".into(),
            filename: "ggml-tiny.en.bin".into(),
            download_url: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-tiny.en.bin".into(),
            expected_bytes: 77_704_715,
            size_label: "~75 MB".into(),
            description: "Fastest download & startup. Good for quick English notes.".into(),
            is_multilingual: false,
        },
        WhisperModelInfo {
            id: "base.en".into(),
            display_name: "Base English (~145 MB)".into(),
            short_label: "Base.en".into(),
            filename: "ggml-base.en.bin".into(),
            download_url: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.en.bin".into(),
            expected_bytes: 147_964_211,
            size_label: "~145 MB".into(),
            description: "Very fast with solid everyday English accuracy.".into(),
            is_multilingual: false,
        },
        WhisperModelInfo {
            id: "base".into(),
            display_name: "Base Multilingual (~145 MB)".into(),
            short_label: "Base Multi".into(),
            filename: "ggml-base.bin".into(),
            download_url: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.bin".into(),
            expected_bytes: 147_951_465,
            size_label: "~145 MB".into(),
            description: "Fast multilingual model (English, Hindi/Hinglish, 99 languages).".into(),
            is_multilingual: true,
        },
        WhisperModelInfo {
            id: "small.en".into(),
            display_name: "Small English (~480 MB)".into(),
            short_label: "Small.en".into(),
            filename: "ggml-small.en.bin".into(),
            download_url: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small.en.bin".into(),
            expected_bytes: 487_614_201,
            size_label: "~480 MB".into(),
            description: "Great balance of speed and technical English accuracy.".into(),
            is_multilingual: false,
        },
        WhisperModelInfo {
            id: "small".into(),
            display_name: "Small Multilingual (~480 MB)".into(),
            short_label: "Small Multi".into(),
            filename: "ggml-small.bin".into(),
            download_url: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small.bin".into(),
            expected_bytes: 487_601_967,
            size_label: "~480 MB".into(),
            description: "High accuracy multilingual model (great for Hinglish & mixed accents).".into(),
            is_multilingual: true,
        },
        WhisperModelInfo {
            id: "large-v3-turbo".into(),
            display_name: "Large v3 Turbo Q5 (~574 MB)".into(),
            short_label: "Large-v3-Turbo".into(),
            filename: "ggml-large-v3-turbo-q5_0.bin".into(),
            download_url: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin".into(),
            expected_bytes: 574_041_195,
            size_label: "~574 MB".into(),
            description: "5-bit quantized Whisper Large v3 Turbo — top accuracy & ~3x faster on CPU.".into(),
            is_multilingual: true,
        },
    ]
}

pub fn find_whisper_model(id: &str) -> WhisperModelInfo {
    let catalog = whisper_model_catalog();
    catalog
        .into_iter()
        .find(|m| m.id == id)
        .unwrap_or_else(|| whisper_model_catalog().into_iter().nth(3).unwrap())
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

fn default_whisper_model() -> String {
    "small.en".to_string()
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AppConfig {
    pub backend: TranscriptionBackend,
    #[serde(default = "default_whisper_model")]
    pub whisper_model: String,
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
    #[serde(default)]
    pub sound_defaults_v2_applied: bool,
    pub dictionary_entries: Vec<DictionaryEntry>,
    pub history: Vec<TranscriptRecord>,
}

impl Default for AppConfig {
    fn default() -> Self {
        Self {
            backend: TranscriptionBackend::default(),
            whisper_model: default_whisper_model(),
            cleanup_mode: CleanupMode::RulesOnly,
            hotkey_preset: HotkeyPreset::default(),
            trigger_mode: RecordingTriggerMode::HoldAndDoubleTap,
            language_code: "en".to_string(),
            selected_mic_name: "default".to_string(),
            play_sound_cues: true,
            ui_sound_effects_enabled: true,
            ui_sound_overrides: HashMap::new(),
            start_sound_name: "Bottle".to_string(),
            stop_sound_name: "Bottle".to_string(),
            sound_volume: 0.75,
            indicator_style: RecordingIndicatorStyle::Waveform5,
            restore_clipboard: true,
            auto_enter_after_paste: false,
            remove_filler_words: true,
            cloud_llm_base_url: "https://api.groq.com/openai/v1/chat/completions".to_string(),
            cloud_llm_model: "llama-3.3-70b-versatile".to_string(),
            telemetry_enabled: true,
            sound_defaults_v2_applied: true,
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
                if !parsed.sound_defaults_v2_applied {
                    if parsed.start_sound_name == "kenney:click_004"
                        || parsed.start_sound_name == "bottle"
                        || parsed.start_sound_name.is_empty()
                    {
                        parsed.start_sound_name = "Bottle".to_string();
                    }
                    if parsed.stop_sound_name == "kenney:drop_002"
                        || parsed.stop_sound_name == "bottle"
                        || parsed.stop_sound_name.is_empty()
                    {
                        parsed.stop_sound_name = "Bottle".to_string();
                    }
                    parsed.sound_defaults_v2_applied = true;
                    let _ = parsed.save();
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
