use serde::Serialize;
use std::fs;
use std::io::Write;
use std::path::Path;
use std::time::Duration;
use voxly_core::models::{find_whisper_model, local_models_dir, whisper_model_catalog, WhisperModelInfo};
use voxly_core::updater::{is_safe_zip_entry, verify_sha256_hex};

const WHISPER_X64_URL: &str =
    "https://github.com/ggml-org/whisper.cpp/releases/download/b5907/whisper-bin-x64.zip";
const WHISPER_X64_SHA256: &str =
    "ecca07b277d943e9b9f4712856a144b857271a6b333104e511e1988e80db582b";

const WHISPER_ARM64_URL: &str =
    "https://github.com/ggml-org/whisper.cpp/releases/download/b5907/whisper-bin-win-cpu-arm64.zip";
const WHISPER_ARM64_SHA256: &str =
    "4e522946827dcbc517d3cd7ee8d6cfe760e8143076924ac8513622694aa3ccfd";

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct WhisperModelEntry {
    pub id: String,
    pub display_name: String,
    pub short_label: String,
    pub size_label: String,
    pub description: String,
    pub is_multilingual: bool,
    pub downloaded: bool,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DownloadStatus {
    pub active_model_id: Option<String>,
    pub progress: f64,
    pub stage_label: String,
}

pub fn model_file_path(model_id: &str) -> std::path::PathBuf {
    let info: WhisperModelInfo = find_whisper_model(model_id);
    local_models_dir().join(info.filename)
}

pub fn whisper_cli_path() -> std::path::PathBuf {
    local_models_dir().join("whisper-cli.exe")
}

pub fn is_model_ready(model_id: &str) -> bool {
    whisper_cli_path().exists() && model_file_path(model_id).exists()
}

pub fn list_models_status() -> Vec<WhisperModelEntry> {
    let cli_ok = whisper_cli_path().exists();
    let dir = local_models_dir();
    whisper_model_catalog()
        .into_iter()
        .map(|m| {
            let model_exists = dir.join(&m.filename).exists();
            WhisperModelEntry {
                id: m.id,
                display_name: m.display_name,
                short_label: m.short_label,
                size_label: m.size_label,
                description: m.description,
                is_multilingual: m.is_multilingual,
                downloaded: cli_ok && model_exists,
            }
        })
        .collect()
}

pub fn delete_model(model_id: &str) -> Result<(), String> {
    let path = model_file_path(model_id);
    if path.exists() {
        fs::remove_file(&path).map_err(|e| e.to_string())?;
    }
    let part = path.with_extension("bin.part");
    if part.exists() {
        let _ = fs::remove_file(part);
    }
    Ok(())
}

pub async fn ensure_whisper_cli_and_model<F>(model_id: &str, mut on_progress: F) -> Result<(), String>
where
    F: FnMut(f64, String),
{
    let models_dir = local_models_dir();
    fs::create_dir_all(&models_dir).map_err(|e| e.to_string())?;

    let client = reqwest::Client::builder()
        .timeout(Duration::from_secs(600))
        .build()
        .map_err(|e| e.to_string())?;

    if !whisper_cli_path().exists() {
        on_progress(0.03, "Downloading Whisper runtime…".to_string());
        let (url, expected_sha) = if cfg!(target_arch = "aarch64") {
            (WHISPER_ARM64_URL, WHISPER_ARM64_SHA256)
        } else {
            (WHISPER_X64_URL, WHISPER_X64_SHA256)
        };
        let resp = client.get(url).send().await.map_err(|e| format!("Runtime download failed: {}", e))?;
        if !resp.status().is_success() {
            return Err(format!("Runtime download HTTP {}", resp.status().as_u16()));
        }
        let zip_bytes = resp.bytes().await.map_err(|e| e.to_string())?;
        if !verify_sha256_hex(&zip_bytes, expected_sha) {
            return Err("Whisper runtime archive SHA-256 verification failed.".to_string());
        }
        extract_whisper_runtime(&zip_bytes, &models_dir)?;
    }

    let info = find_whisper_model(model_id);
    let dest = models_dir.join(&info.filename);
    if dest.exists() {
        on_progress(1.0, format!("{} ready", info.short_label));
        return Ok(());
    }

    on_progress(0.10, format!("Downloading {} ({})…", info.short_label, info.size_label));
    let mut resp = client
        .get(&info.download_url)
        .send()
        .await
        .map_err(|e| format!("Model download failed: {}", e))?;
    if !resp.status().is_success() {
        return Err(format!("Model download HTTP {}", resp.status().as_u16()));
    }

    let total = resp.content_length().unwrap_or(0);
    let tmp_path = dest.with_extension("bin.part");
    let mut file = fs::File::create(&tmp_path).map_err(|e| e.to_string())?;
    let mut downloaded: u64 = 0;
    let mut last_pct: i32 = -1;

    while let Some(chunk) = resp.chunk().await.map_err(|e| e.to_string())? {
        file.write_all(&chunk).map_err(|e| e.to_string())?;
        downloaded += chunk.len() as u64;
        if total > 0 {
            let frac = (downloaded as f64 / total as f64).clamp(0.0, 1.0);
            let pct = (frac * 100.0) as i32;
            if pct != last_pct && (pct % 2 == 0 || pct == 100) {
                last_pct = pct;
                on_progress(0.10 + frac * 0.90, format!("Downloading {} ({}%)…", info.short_label, pct));
            }
        }
    }
    file.flush().map_err(|e| e.to_string())?;
    drop(file);

    if downloaded < 1_000_000 {
        let _ = fs::remove_file(&tmp_path);
        return Err("Downloaded model file was incomplete.".to_string());
    }

    fs::rename(&tmp_path, &dest).map_err(|e| e.to_string())?;
    on_progress(1.0, format!("{} ready", info.short_label));
    Ok(())
}

fn extract_whisper_runtime(zip_bytes: &[u8], dest_dir: &Path) -> Result<(), String> {
    let reader = std::io::Cursor::new(zip_bytes);
    let mut archive = zip::ZipArchive::new(reader).map_err(|e| e.to_string())?;
    for idx in 0..archive.len() {
        let mut entry = archive.by_index(idx).map_err(|e| e.to_string())?;
        if entry.is_symlink() || !is_safe_zip_entry(entry.name(), "Release") {
            return Err(format!("Unsafe runtime archive entry: {}", entry.name()));
        }
        let normalized = entry.name().replace('\\', "/");
        let Some(rel) = normalized.strip_prefix("Release/") else {
            continue;
        };
        if rel.is_empty() || entry.is_dir() || rel.contains('/') {
            continue;
        }
        // Only keep whisper-cli.exe and runtime .dll files needed beside it
        let lower = rel.to_ascii_lowercase();
        if lower != "whisper-cli.exe" && !lower.ends_with(".dll") {
            continue;
        }
        let target = dest_dir.join(rel);
        let mut out = fs::File::create(&target).map_err(|e| e.to_string())?;
        std::io::copy(&mut entry, &mut out).map_err(|e| e.to_string())?;
    }
    if !dest_dir.join("whisper-cli.exe").exists() {
        return Err("Whisper runtime archive missing whisper-cli.exe".to_string());
    }
    Ok(())
}
