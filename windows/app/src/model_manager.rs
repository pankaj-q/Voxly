use serde::Serialize;
use std::fs;
use std::io::{Read, Write};
use std::time::Duration;
use voxly_core::models::{find_whisper_model, local_models_dir, whisper_model_catalog, WhisperModelInfo};
use voxly_core::updater::extract_safe_zip_filtered;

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

pub fn whisper_server_path() -> std::path::PathBuf {
    local_models_dir().join("whisper-server.exe")
}

pub fn has_local_whisper_runtime() -> bool {
    whisper_cli_path().exists() && whisper_server_path().exists()
}

pub fn has_ggml_magic(path: &std::path::Path) -> bool {
    let Ok(mut f) = fs::File::open(path) else {
        return false;
    };
    let mut magic = [0u8; 4];
    if f.read_exact(&mut magic).is_err() {
        return false;
    }
    magic == *b"lmgg"
}

pub fn is_valid_ggml_model(path: &std::path::Path, expected_bytes: u64) -> bool {
    let Ok(meta) = fs::metadata(path) else {
        return false;
    };
    if !meta.is_file() || meta.len() < 1_000_000 {
        return false;
    }
    if expected_bytes > 0 && meta.len() != expected_bytes {
        return false;
    }
    has_ggml_magic(path)
}

pub fn is_model_ready(model_id: &str) -> bool {
    let info = find_whisper_model(model_id);
    (whisper_server_path().exists() || whisper_cli_path().exists())
        && is_valid_ggml_model(&local_models_dir().join(&info.filename), info.expected_bytes)
}

pub fn list_models_status() -> Vec<WhisperModelEntry> {
    let runtime_ok = whisper_server_path().exists() || whisper_cli_path().exists();
    let dir = local_models_dir();
    whisper_model_catalog()
        .into_iter()
        .map(|m| {
            let model_ok = is_valid_ggml_model(&dir.join(&m.filename), m.expected_bytes);
            WhisperModelEntry {
                id: m.id,
                display_name: m.display_name,
                short_label: m.short_label,
                size_label: m.size_label,
                description: m.description,
                is_multilingual: m.is_multilingual,
                downloaded: runtime_ok && model_ok,
            }
        })
        .collect()
}

pub fn delete_model(model_id: &str) -> Result<(), String> {
    let path = model_file_path(model_id);
    if path.exists() {
        fs::remove_file(&path).map_err(|e| e.to_string())?;
    }
    let part = std::path::PathBuf::from(format!("{}.part", path.display()));
    if part.exists() {
        let _ = fs::remove_file(part);
    }
    Ok(())
}

fn parse_content_range_bounds(header_val: Option<&reqwest::header::HeaderValue>) -> Option<(u64, Option<u64>)> {
    let s = header_val?.to_str().ok()?.trim();
    let range_part = s.strip_prefix("bytes ")?;
    let (span, total_str) = range_part.split_once('/')?;
    let (start_str, _end_str) = span.split_once('-')?;
    let start = start_str.trim().parse::<u64>().ok()?;
    let total = if total_str.trim() == "*" {
        None
    } else {
        total_str.trim().parse::<u64>().ok()
    };
    Some((start, total))
}

fn rename_with_retry(src: &std::path::Path, dst: &std::path::Path) -> Result<(), String> {
    if !src.exists() {
        return Err(format!(
            "Downloaded temporary model file missing at {} — please retry download.",
            src.display()
        ));
    }
    if let Some(parent) = dst.parent() {
        fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    }
    let mut last_err = String::new();
    for attempt in 0..5 {
        if dst.exists() {
            let _ = fs::remove_file(dst);
        }
        match fs::rename(src, dst) {
            Ok(()) => return Ok(()),
            Err(e) => {
                last_err = format!("Failed to finalize model file {}: {}", dst.display(), e);
                std::thread::sleep(Duration::from_millis(120 * (attempt + 1) as u64));
            }
        }
    }
    Err(last_err)
}

pub async fn ensure_whisper_runtime_installed() -> Result<(), String> {
    let models_dir = local_models_dir();
    fs::create_dir_all(&models_dir).map_err(|e| e.to_string())?;
    let mut noop = |_p: f64, _s: String| {};
    ensure_whisper_runtime(&models_dir, &mut noop).await
}

async fn ensure_whisper_runtime<F>(
    models_dir: &std::path::Path,
    on_progress: &mut F,
) -> Result<(), String>
where
    F: FnMut(f64, String),
{
    if has_local_whisper_runtime() {
        return Ok(());
    }
    crate::transcription::shutdown_whisper_server();

    let client = reqwest::Client::builder()
        .http1_only()
        .connect_timeout(Duration::from_secs(20))
        .read_timeout(Duration::from_secs(60))
        .build()
        .map_err(|e| e.to_string())?;

    let (url, expected_sha) = if cfg!(target_arch = "aarch64") {
        (WHISPER_ARM64_URL, WHISPER_ARM64_SHA256)
    } else {
        (WHISPER_X64_URL, WHISPER_X64_SHA256)
    };

    let mut last_err = String::new();
    for attempt in 0..3 {
        on_progress(
            0.02,
            if attempt == 0 {
                "Downloading Whisper runtime…".to_string()
            } else {
                format!("Retrying Whisper runtime download ({}/3)…", attempt + 1)
            },
        );
        match client.get(url).send().await {
            Ok(mut resp) if resp.status().is_success() => {
                let total = resp.content_length().unwrap_or(0);
                let mut zip_bytes = if total > 0 {
                    Vec::with_capacity(total as usize)
                } else {
                    Vec::new()
                };
                let mut last_pct: i32 = -1;
                let mut stream_err: Option<String> = None;

                loop {
                    match resp.chunk().await {
                        Ok(Some(chunk)) => {
                            zip_bytes.extend_from_slice(&chunk);
                            if total > 0 {
                                let frac = (zip_bytes.len() as f64 / total as f64).clamp(0.0, 1.0);
                                let pct = (frac * 100.0) as i32;
                                if pct != last_pct && (pct % 5 == 0 || pct == 100) {
                                    last_pct = pct;
                                    on_progress(
                                        0.02 + frac * 0.07,
                                        format!("Downloading Whisper runtime ({}%)…", pct),
                                    );
                                }
                            }
                        }
                        Ok(None) => break,
                        Err(e) => {
                            stream_err = Some(format!("Runtime transfer interrupted: {}", e));
                            break;
                        }
                    }
                }

                if let Some(err) = stream_err {
                    last_err = err;
                } else {
                    on_progress(0.09, "Extracting Whisper runtime…".to_string());
                    extract_safe_zip_filtered(&zip_bytes, expected_sha, "Release", models_dir, |rel| {
                        let lower = rel.to_ascii_lowercase();
                        !rel.contains('/')
                            && (lower == "whisper-cli.exe"
                                || lower == "whisper-server.exe"
                                || lower.ends_with(".dll"))
                    })?;
                    if !whisper_cli_path().exists() && !whisper_server_path().exists() {
                        return Err("Whisper runtime archive missing whisper executables.".to_string());
                    }
                    return Ok(());
                }
            }
            Ok(resp) => {
                last_err = format!("Runtime download HTTP {}", resp.status().as_u16());
            }
            Err(e) => last_err = format!("Runtime download failed: {}", e),
        }
        tokio::time::sleep(Duration::from_secs(1 + attempt as u64)).await;
    }
    Err(last_err)
}

pub async fn ensure_whisper_cli_and_model<F>(model_id: &str, mut on_progress: F) -> Result<(), String>
where
    F: FnMut(f64, String),
{
    let models_dir = local_models_dir();
    fs::create_dir_all(&models_dir).map_err(|e| {
        format!(
            "Failed to create models folder ({}): {}",
            models_dir.display(),
            e
        )
    })?;

    ensure_whisper_runtime(&models_dir, &mut on_progress).await?;

    let info = find_whisper_model(model_id);
    let dest = models_dir.join(&info.filename);
    if dest.exists() {
        if is_valid_ggml_model(&dest, info.expected_bytes) {
            on_progress(1.0, format!("{} ready", info.short_label));
            return Ok(());
        }
        // Remove stale/corrupted partial model before clean re-download
        let _ = fs::remove_file(&dest);
    }

    // Remove legacy corrupted unquantized large-v3-turbo if switching to Q5_0
    if info.id == "large-v3-turbo" {
        let legacy_turbo = models_dir.join("ggml-large-v3-turbo.bin");
        if legacy_turbo.exists() && !has_ggml_magic(&legacy_turbo) {
            let _ = fs::remove_file(&legacy_turbo);
        }
    }

    // HTTP/1.1 + connect/read timeouts (never cap total transfer time on large models)
    let client = reqwest::Client::builder()
        .http1_only()
        .connect_timeout(Duration::from_secs(20))
        .read_timeout(Duration::from_secs(30))
        .build()
        .map_err(|e| e.to_string())?;

    let tmp_path = std::path::PathBuf::from(format!("{}.part", dest.display()));
    let max_attempts = 8usize;
    let mut last_err = String::from("Model download failed");

    for attempt in 0..max_attempts {
        if let Some(parent) = tmp_path.parent() {
            fs::create_dir_all(parent).map_err(|e| e.to_string())?;
        }
        let mut existing_len = fs::metadata(&tmp_path).map(|m| m.len()).unwrap_or(0);
        if existing_len > 0 {
            let header_ok = existing_len >= 4 && has_ggml_magic(&tmp_path);
            let bounds_ok = info.expected_bytes == 0 || existing_len <= info.expected_bytes;
            if !header_ok || !bounds_ok {
                let _ = fs::remove_file(&tmp_path);
                existing_len = 0;
            }
        }

        if attempt == 0 && existing_len == 0 {
            on_progress(
                0.10,
                format!("Downloading {} ({})…", info.short_label, info.size_label),
            );
        } else if attempt > 0 {
            on_progress(
                0.10,
                format!(
                    "Resuming {} (attempt {}/{})…",
                    info.short_label,
                    attempt + 1,
                    max_attempts
                ),
            );
        }

        let mut req = client.get(&info.download_url);
        if existing_len > 0 {
            req = req.header(reqwest::header::RANGE, format!("bytes={}-", existing_len));
        }

        let mut resp = match req.send().await {
            Ok(r) => r,
            Err(e) => {
                last_err = format!("Model download connection error: {}", e);
                tokio::time::sleep(Duration::from_secs(1 + (attempt as u64).min(5))).await;
                continue;
            }
        };

        let status = resp.status();
        if status == reqwest::StatusCode::RANGE_NOT_SATISFIABLE {
            let _ = fs::remove_file(&tmp_path);
            last_err = "Server rejected resume offset; restarting cleanly".to_string();
            continue;
        }
        if !status.is_success() {
            last_err = format!("Model download HTTP {}", status.as_u16());
            tokio::time::sleep(Duration::from_secs(1 + (attempt as u64).min(5))).await;
            continue;
        }

        let (mut downloaded, total, mut file) = if status == reqwest::StatusCode::PARTIAL_CONTENT && existing_len > 0 {
            let parsed_range = parse_content_range_bounds(resp.headers().get(reqwest::header::CONTENT_RANGE));
            let range_valid = match parsed_range {
                Some((start, Some(tot))) => {
                    start == existing_len && (info.expected_bytes == 0 || tot == info.expected_bytes)
                }
                Some((start, None)) => start == existing_len,
                None => false,
            };
            if !range_valid {
                let _ = fs::remove_file(&tmp_path);
                last_err = "Resume byte range mismatch; restarting cleanly".to_string();
                continue;
            }
            let total_size = parsed_range
                .and_then(|(_, t)| t)
                .or_else(|| resp.content_length().map(|rem| existing_len + rem))
                .unwrap_or(info.expected_bytes);
            let f = fs::OpenOptions::new()
                .create(true)
                .append(true)
                .open(&tmp_path)
                .map_err(|e| format!("Cannot resume {}: {}", tmp_path.display(), e))?;
            (existing_len, total_size, f)
        } else {
            let total_size = resp.content_length().unwrap_or(info.expected_bytes);
            let f = fs::File::create(&tmp_path)
                .map_err(|e| format!("Cannot create {}: {}", tmp_path.display(), e))?;
            (0u64, total_size, f)
        };

        let mut last_pct: i32 = if total > 0 {
            ((downloaded as f64 / total as f64) * 100.0) as i32
        } else {
            -1
        };
        let mut bytes_since_flush: usize = 0;
        let mut stream_ok = true;

        loop {
            match resp.chunk().await {
                Ok(Some(chunk)) => {
                    file.write_all(&chunk).map_err(|e| e.to_string())?;
                    downloaded += chunk.len() as u64;
                    bytes_since_flush += chunk.len();
                    if bytes_since_flush >= 4 * 1024 * 1024 {
                        let _ = file.flush();
                        bytes_since_flush = 0;
                    }
                    if total > 0 {
                        let frac = (downloaded as f64 / total as f64).clamp(0.0, 1.0);
                        let pct = (frac * 100.0) as i32;
                        if pct != last_pct {
                            last_pct = pct;
                            on_progress(
                                0.10 + frac * 0.90,
                                format!("Downloading {} ({}%)…", info.short_label, pct),
                            );
                        }
                    }
                }
                Ok(None) => break,
                Err(e) => {
                    let _ = file.flush();
                    last_err = format!("Model stream interrupted ({}): {}", info.short_label, e);
                    stream_ok = false;
                    break;
                }
            }
        }

        let _ = file.flush();
        let _ = file.sync_all();
        drop(file);

        let expected_done = if info.expected_bytes > 0 {
            downloaded == info.expected_bytes
        } else {
            total == 0 || downloaded >= total
        };

        if stream_ok && expected_done && is_valid_ggml_model(&tmp_path, info.expected_bytes) {
            rename_with_retry(&tmp_path, &dest)?;
            on_progress(1.0, format!("{} ready", info.short_label));
            return Ok(());
        }
        if stream_ok && (!expected_done || !is_valid_ggml_model(&tmp_path, info.expected_bytes)) {
            let _ = fs::remove_file(&tmp_path);
            last_err = format!(
                "Downloaded model verification failed ({} bytes) — retrying cleanly",
                downloaded
            );
        }

        tokio::time::sleep(Duration::from_secs(1 + (attempt as u64).min(5))).await;
    }

    Err(format!(
        "{}. Partial progress is saved — click Download again to resume.",
        last_err
    ))
}

#[cfg(test)]
mod tests {
    use super::*;
    use reqwest::header::HeaderValue;

    #[test]
    fn parses_content_range_bounds_correctly() {
        let hv = HeaderValue::from_static("bytes 1024-2047/1540096000");
        assert_eq!(parse_content_range_bounds(Some(&hv)), Some((1024, Some(1_540_096_000))));
        let unknown = HeaderValue::from_static("bytes 0-100/*");
        assert_eq!(parse_content_range_bounds(Some(&unknown)), Some((0, None)));
        assert_eq!(parse_content_range_bounds(None), None);
    }
}
