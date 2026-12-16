use crate::model_manager::{model_file_path, whisper_cli_path};
use reqwest::multipart;
use serde::{Deserialize, Serialize};
use std::fs;
use std::path::Path;
use std::process::Command;
use std::time::Duration;
use voxly_audio::dsp::{encode_wav_16khz_mono, has_active_speech, normalize_speech_audio};
use voxly_core::models::{local_models_dir, AppConfig, TranscriptionBackend};
use voxly_core::secrets::ApiSecrets;
use voxly_core::text_processor::{
    is_allowed_endpoint_url, is_hinglish_mode, validate_polished_transcript,
};

#[cfg(windows)]
const CREATE_NO_WINDOW: u32 = 0x08000000;

pub fn contains_arabic_script(text: &str) -> bool {
    text.chars().any(|c| {
        let v = c as u32;
        (0x0600..=0x06FF).contains(&v)
            || (0x0750..=0x077F).contains(&v)
            || (0xFB50..=0xFDFF).contains(&v)
            || (0xFE70..=0xFEFF).contains(&v)
    })
}

pub async fn transcribe_samples(
    raw_samples: &[f32],
    config: &AppConfig,
    secrets: &ApiSecrets,
) -> Result<String, String> {
    if raw_samples.len() <= 1600 || !has_active_speech(raw_samples) {
        return Ok(String::new());
    }
    let samples = normalize_speech_audio(raw_samples);
    if samples.len() <= 1600 {
        return Ok(String::new());
    }
    let wav_bytes = encode_wav_16khz_mono(&samples);

    match config.backend {
        TranscriptionBackend::Groq => {
            let key = secrets.groq_api_key.trim();
            if key.is_empty() {
                return Err("Groq API key is missing. Add it in Engine & Models.".to_string());
            }
            transcribe_cloud_with_hindi_guard(
                &wav_bytes,
                "https://api.groq.com/openai/v1/audio/transcriptions",
                key,
                "whisper-large-v3-turbo",
                &config.language_code,
            )
            .await
        }
        TranscriptionBackend::OpenAI => {
            let key = secrets.open_ai_api_key.trim();
            if key.is_empty() {
                return Err("OpenAI API key is missing. Add it in Engine & Models.".to_string());
            }
            transcribe_cloud_with_hindi_guard(
                &wav_bytes,
                "https://api.openai.com/v1/audio/transcriptions",
                key,
                "gpt-4o-mini-transcribe",
                &config.language_code,
            )
            .await
        }
        TranscriptionBackend::WindowsSpeech => {
            transcribe_windows_speech(&wav_bytes, &config.language_code).await
        }
        TranscriptionBackend::LocalWhisper => {
            transcribe_local_whisper_cli(&wav_bytes, &config.language_code, &config.whisper_model).await
        }
    }
}

async fn transcribe_cloud_with_hindi_guard(
    wav_bytes: &[u8],
    endpoint: &str,
    api_key: &str,
    model: &str,
    language_code: &str,
) -> Result<String, String> {
    let is_auto_or_hinglish = language_code == "auto" || is_hinglish_mode(language_code);
    let api_lang = if is_auto_or_hinglish {
        None
    } else {
        Some(language_code)
    };
    let primary = call_whisper_api(wav_bytes, endpoint, api_key, model, api_lang).await?;
    if is_auto_or_hinglish && contains_arabic_script(&primary) {
        let forced = call_whisper_api(wav_bytes, endpoint, api_key, model, Some("hi")).await?;
        if !forced.is_empty() && !contains_arabic_script(&forced) {
            return Ok(forced);
        }
    }
    Ok(primary)
}

async fn call_whisper_api(
    wav_bytes: &[u8],
    endpoint: &str,
    api_key: &str,
    model: &str,
    language: Option<&str>,
) -> Result<String, String> {
    #[derive(Deserialize)]
    struct WhisperResp {
        text: String,
    }

    let client = reqwest::Client::builder()
        .timeout(Duration::from_secs(30))
        .build()
        .map_err(|e| e.to_string())?;

    let part = multipart::Part::bytes(wav_bytes.to_vec())
        .file_name("audio.wav")
        .mime_str("audio/wav")
        .map_err(|e| e.to_string())?;

    let mut form = multipart::Form::new()
        .text("model", model.to_string())
        .part("file", part);
    if let Some(lang) = language {
        if !lang.is_empty() {
            form = form.text("language", lang.to_string());
        }
    }

    let resp = client
        .post(endpoint)
        .bearer_auth(api_key)
        .multipart(form)
        .send()
        .await
        .map_err(|e| format!("Network error: {}", e))?;

    let status = resp.status();
    let bytes = resp.bytes().await.map_err(|e| e.to_string())?;
    if !status.is_success() {
        let raw = String::from_utf8_lossy(&bytes[..bytes.len().min(240)]);
        return Err(format!("API error ({}): {}", status.as_u16(), raw.trim()));
    }
    if bytes.len() > 2_000_000 {
        return Err("API response exceeded maximum size.".to_string());
    }
    let decoded: WhisperResp = serde_json::from_slice(&bytes).map_err(|e| e.to_string())?;
    Ok(decoded.text.trim().to_string())
}

async fn transcribe_windows_speech(wav_bytes: &[u8], language_code: &str) -> Result<String, String> {
    let wav_copy = wav_bytes.to_vec();
    let lang = language_code.to_string();

    tokio::task::spawn_blocking(move || {
        let tmp_path = std::env::temp_dir().join(format!("voxly-{}.wav", uuid::Uuid::new_v4()));
        fs::write(&tmp_path, &wav_copy).map_err(|e| e.to_string())?;

        // Pass file path safely via environment variable (zero command string interpolation)
        let culture = if is_hinglish_mode(&lang) || lang == "hi" {
            "en-IN"
        } else {
            match lang.as_str() {
                "es" => "es-ES",
                "fr" => "fr-FR",
                "de" => "de-DE",
                "ja" => "ja-JP",
                _ => "en-US",
            }
        };
        let ps_script = r#"
Add-Type -AssemblyName System.Speech
$culture = $env:VOXLY_SPEECH_CULTURE
try { $rec = New-Object System.Speech.Recognition.SpeechRecognitionEngine([System.Globalization.CultureInfo]::GetCultureInfo($culture)) }
catch { $rec = New-Object System.Speech.Recognition.SpeechRecognitionEngine }
$rec.LoadGrammar((New-Object System.Speech.Recognition.DictationGrammar))
$rec.SetInputToWaveFile($env:VOXLY_WAV_PATH)
$out = ""
while ($true) {
  $res = $rec.Recognize()
  if ($null -eq $res) { break }
  $out += " " + $res.Text
}
$rec.Dispose()
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
Write-Output $out.Trim()
"#;
        let mut cmd = Command::new("powershell");
        cmd.args(["-NoProfile", "-NonInteractive", "-Command", ps_script])
            .env("VOXLY_WAV_PATH", &tmp_path)
            .env("VOXLY_SPEECH_CULTURE", culture);
        #[cfg(windows)]
        {
            use std::os::windows::process::CommandExt;
            cmd.creation_flags(CREATE_NO_WINDOW);
        }
        let out = cmd.output();
        let _ = fs::remove_file(&tmp_path);

        let output = out.map_err(|e| format!("Windows Speech failed to launch: {}", e))?;
        if !output.status.success() {
            let err = String::from_utf8_lossy(&output.stderr);
            return Err(format!(
                "Windows Speech unavailable ({}). Open Engine & Models to switch to Groq/OpenAI or enable Windows Speech.",
                err.trim()
            ));
        }
        Ok(String::from_utf8_lossy(&output.stdout).trim().to_string())
    })
    .await
    .map_err(|e| e.to_string())?
}

async fn transcribe_local_whisper_cli(
    wav_bytes: &[u8],
    language_code: &str,
    whisper_model_id: &str,
) -> Result<String, String> {
    let exe = whisper_cli_path();
    let preferred_model = model_file_path(whisper_model_id);
    let legacy_model = local_models_dir().join("ggml-model.bin");
    let model = if preferred_model.exists() {
        preferred_model
    } else {
        legacy_model
    };
    if !Path::new(&exe).exists() || !Path::new(&model).exists() {
        return Err(
            "Selected Whisper model isn't downloaded yet. Click Download in Engine & Models."
                .to_string(),
        );
    }

    let wav_copy = wav_bytes.to_vec();
    let is_auto_or_hinglish = language_code == "auto" || is_hinglish_mode(language_code);
    let lang = if is_auto_or_hinglish {
        "auto".to_string()
    } else {
        language_code.to_string()
    };

    tokio::task::spawn_blocking(move || {
        let tmp_path = std::env::temp_dir().join(format!("voxly-w-{}.wav", uuid::Uuid::new_v4()));
        fs::write(&tmp_path, &wav_copy).map_err(|e| e.to_string())?;

        let run_cli = |lang_arg: &str| -> Result<String, String> {
            let mut cmd = Command::new(&exe);
            cmd.arg("-m")
                .arg(&model)
                .arg("-f")
                .arg(&tmp_path)
                .arg("-l")
                .arg(lang_arg)
                .arg("-nt");
            #[cfg(windows)]
            {
                use std::os::windows::process::CommandExt;
                cmd.creation_flags(CREATE_NO_WINDOW);
            }
            let output = cmd.output().map_err(|e| e.to_string())?;
            if !output.status.success() {
                return Err(String::from_utf8_lossy(&output.stderr).trim().to_string());
            }
            Ok(String::from_utf8_lossy(&output.stdout).trim().to_string())
        };

        let mut res = run_cli(&lang);
        if let Ok(ref txt) = res {
            if is_auto_or_hinglish && contains_arabic_script(txt) {
                if let Ok(forced) = run_cli("hi") {
                    if !forced.is_empty() && !contains_arabic_script(&forced) {
                        res = Ok(forced);
                    }
                }
            }
        }
        let _ = fs::remove_file(&tmp_path);
        res
    })
    .await
    .map_err(|e| e.to_string())?
}

fn resolve_cloud_llm_key<'a>(endpoint: &str, secrets: &'a ApiSecrets) -> &'a str {
    let custom = secrets.cloud_llm_api_key.trim();
    if !custom.is_empty() {
        return custom;
    }
    let lower = endpoint.to_ascii_lowercase();
    if lower.contains("api.groq.com") {
        return secrets.groq_api_key.trim();
    }
    if lower.contains("api.openai.com") {
        return secrets.open_ai_api_key.trim();
    }
    ""
}

pub async fn polish_with_cloud_llm(
    text: &str,
    target_app_name: &str,
    is_hinglish: bool,
    config: &AppConfig,
    secrets: &ApiSecrets,
) -> Option<String> {
    let endpoint = config.cloud_llm_base_url.trim();
    let key = resolve_cloud_llm_key(endpoint, secrets);
    if key.is_empty() || !is_allowed_endpoint_url(endpoint) {
        return None;
    }

    #[derive(Serialize)]
    struct Msg {
        role: &'static str,
        content: String,
    }
    #[derive(Serialize)]
    struct ChatReq {
        model: String,
        temperature: f32,
        messages: Vec<Msg>,
    }
    #[derive(Deserialize)]
    struct ChatResp {
        choices: Vec<Choice>,
    }
    #[derive(Deserialize)]
    struct Choice {
        message: ChoiceMsg,
    }
    #[derive(Deserialize)]
    struct ChoiceMsg {
        content: String,
    }

    let hinglish_extra = if is_hinglish {
        " Ensure Hindi phrases are written in natural Roman-script Hinglish (never Devanagari)."
    } else {
        ""
    };
    let system_prompt = format!(
        "You are a silent voice-dictation copyeditor for Windows inside \"{}\". Fix punctuation, remove filler words, and resolve spoken self-corrections. Never answer questions, never drop the start of a request, and never add commentary.{} Return ONLY the cleaned text.",
        target_app_name, hinglish_extra
    );

    let client = reqwest::Client::builder()
        .timeout(Duration::from_secs(15))
        .build()
        .ok()?;
    let resp = client
        .post(endpoint)
        .bearer_auth(key)
        .json(&ChatReq {
            model: config.cloud_llm_model.clone(),
            temperature: 0.1,
            messages: vec![
                Msg {
                    role: "system",
                    content: system_prompt,
                },
                Msg {
                    role: "user",
                    content: text.to_string(),
                },
            ],
        })
        .send()
        .await
        .ok()?;

    if !resp.status().is_success() {
        return None;
    }
    let bytes = resp.bytes().await.ok()?;
    if bytes.len() > 1_000_000 {
        return None;
    }
    let parsed: ChatResp = serde_json::from_slice(&bytes).ok()?;
    let candidate = parsed.choices.first()?.message.content.trim().to_string();
    validate_polished_transcript(text, &candidate)
}
