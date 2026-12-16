use base64::Engine as _;
use ed25519_dalek::{Signature, Verifier, VerifyingKey};
use serde::Deserialize;
use sha2::{Digest, Sha256, Sha512};
use std::collections::BTreeMap;
use std::io::Read;

pub const TRUSTED_MANIFEST_PUBLIC_KEY_B64: &str = "EEPOHTjK9rjuNdNl9jo+Cu0O8I5ROEtYgK6ABEVGuWk=";
pub const TRUSTED_MANIFEST_KEY_ID: &str = "voxly-ed25519-v1";

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ManifestArtifact {
    pub filename: String,
    pub url: String,
    pub sha256: String,
    pub size: u64,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SignedManifest {
    pub schema_version: u32,
    pub package_name: String,
    pub version: String,
    pub build_number: String,
    pub key_id: String,
    pub signature: String,
    pub artifacts: BTreeMap<String, ManifestArtifact>,
}

pub fn current_windows_target_key() -> &'static str {
    if cfg!(target_arch = "aarch64") {
        "win32-arm64"
    } else {
        "win32-x64"
    }
}

pub fn parse_semver(version: &str) -> [u64; 3] {
    let cleaned = version.trim().trim_start_matches('v').split('-').next().unwrap_or("");
    let mut parts = cleaned.split('.').filter_map(|s| s.parse::<u64>().ok());
    [
        parts.next().unwrap_or(0),
        parts.next().unwrap_or(0),
        parts.next().unwrap_or(0),
    ]
}

pub fn is_newer_version(candidate: &str, current: &str) -> bool {
    parse_semver(candidate) > parse_semver(current)
}

pub fn canonical_manifest_message(manifest: &SignedManifest) -> Vec<u8> {
    let mut lines = vec![
        "voxly-manifest-v2".to_string(),
        format!("package={}", manifest.package_name),
        format!("version={}", manifest.version),
        format!("build={}", manifest.build_number),
        format!("keyId={}", manifest.key_id),
    ];
    for (plat, artifact) in &manifest.artifacts {
        lines.push(format!(
            "artifact={}|{}|{}|{}|{}",
            plat,
            artifact.filename,
            artifact.url,
            artifact.sha256.to_lowercase(),
            artifact.size
        ));
    }
    let mut joined = lines.join("\n");
    joined.push('\n');
    joined.into_bytes()
}

pub fn verify_signed_manifest(
    manifest: &SignedManifest,
    expected_version: &str,
    expected_package: &str,
) -> Result<(), String> {
    if manifest.schema_version != 2 {
        return Err("Unsupported manifest schema version".to_string());
    }
    if manifest.package_name != expected_package {
        return Err("Manifest package mismatch".to_string());
    }
    if manifest.version != expected_version {
        return Err("Manifest version mismatch".to_string());
    }
    if manifest.key_id != TRUSTED_MANIFEST_KEY_ID {
        return Err("Untrusted manifest key ID".to_string());
    }
    if manifest.artifacts.is_empty() {
        return Err("Manifest has no platform artifacts".to_string());
    }

    let pinned_prefix = format!(
        "https://github.com/pankaj-q/Voxly/releases/download/v{}/",
        expected_version
    );
    for (plat, art) in &manifest.artifacts {
        if !art.url.starts_with(&pinned_prefix) {
            return Err(format!("Unpinned artifact URL for {}", plat));
        }
        if art.sha256.len() != 64 || !art.sha256.chars().all(|c| c.is_ascii_hexdigit()) {
            return Err(format!("Invalid SHA-256 digest for {}", plat));
        }
        if art.size <= 1024 {
            return Err(format!("Invalid artifact size for {}", plat));
        }
    }

    let raw_pub = base64::engine::general_purpose::STANDARD
        .decode(TRUSTED_MANIFEST_PUBLIC_KEY_B64)
        .map_err(|e| e.to_string())?;
    let pub_arr: [u8; 32] = raw_pub
        .try_into()
        .map_err(|_| "Invalid embedded public key length".to_string())?;
    let verifying_key = VerifyingKey::from_bytes(&pub_arr).map_err(|e| e.to_string())?;

    let sig_bytes = base64::engine::general_purpose::STANDARD
        .decode(&manifest.signature)
        .map_err(|e| e.to_string())?;
    let sig_arr: [u8; 64] = sig_bytes
        .try_into()
        .map_err(|_| "Invalid Ed25519 signature length".to_string())?;
    let signature = Signature::from_bytes(&sig_arr);

    let msg = canonical_manifest_message(manifest);
    verifying_key
        .verify(&msg, &signature)
        .map_err(|_| "Manifest Ed25519 signature verification failed".to_string())
}

pub fn verify_sha512_integrity(data: &[u8], sri: &str) -> bool {
    if let Some(expected_b64) = sri.strip_prefix("sha512-") {
        let digest = Sha512::digest(data);
        let actual_b64 = base64::engine::general_purpose::STANDARD.encode(digest);
        return actual_b64 == expected_b64;
    }
    false
}

pub fn verify_sha256_hex(data: &[u8], expected_hex: &str) -> bool {
    let actual = hex::encode(Sha256::digest(data));
    actual.eq_ignore_ascii_case(expected_hex)
}

pub fn is_safe_zip_entry(name: &str, allowed_root: &str) -> bool {
    if name.is_empty() || name.contains('\0') {
        return false;
    }
    let normalized = name.replace('\\', "/");
    if normalized.starts_with('/') || normalized.as_bytes().get(1) == Some(&b':') {
        return false;
    }
    let segs: Vec<&str> = normalized.split('/').filter(|s| !s.is_empty()).collect();
    if segs.is_empty() || segs.iter().any(|s| *s == "." || *s == "..") {
        return false;
    }
    segs[0] == allowed_root.trim_end_matches('/')
}

pub fn validate_safe_zip_bytes(zip_bytes: &[u8], expected_sha256: &str, allowed_root: &str) -> Result<(), String> {
    if !verify_sha256_hex(zip_bytes, expected_sha256) {
        return Err("ZIP archive SHA-256 verification failed".to_string());
    }
    let reader = std::io::Cursor::new(zip_bytes);
    let mut archive = zip::ZipArchive::new(reader).map_err(|e| e.to_string())?;
    if archive.is_empty() {
        return Err("ZIP archive is empty".to_string());
    }
    for idx in 0..archive.len() {
        let mut entry = archive.by_index(idx).map_err(|e| e.to_string())?;
        if entry.is_symlink() || !is_safe_zip_entry(entry.name(), allowed_root) {
            return Err(format!("Unsafe ZIP entry rejected: {}", entry.name()));
        }
        // Sanity check entry readability up to limit
        let mut probe = [0u8; 64];
        let _ = entry.read(&mut probe);
    }
    Ok(())
}

pub fn extract_safe_zip_to_dir(
    zip_bytes: &[u8],
    expected_sha256: &str,
    allowed_root: &str,
    dest_dir: &std::path::Path,
) -> Result<(), String> {
    extract_safe_zip_filtered(zip_bytes, expected_sha256, allowed_root, dest_dir, |_| true)
}

pub fn extract_safe_zip_filtered<F>(
    zip_bytes: &[u8],
    expected_sha256: &str,
    allowed_root: &str,
    dest_dir: &std::path::Path,
    mut keep_rel: F,
) -> Result<(), String>
where
    F: FnMut(&str) -> bool,
{
    validate_safe_zip_bytes(zip_bytes, expected_sha256, allowed_root)?;
    let reader = std::io::Cursor::new(zip_bytes);
    let mut archive = zip::ZipArchive::new(reader).map_err(|e| e.to_string())?;
    let strip_prefix = format!("{}/", allowed_root.trim_end_matches('/'));

    for idx in 0..archive.len() {
        let mut entry = archive.by_index(idx).map_err(|e| e.to_string())?;
        let normalized = entry.name().replace('\\', "/");
        let rel = normalized.strip_prefix(&strip_prefix).unwrap_or(&normalized);
        if rel.is_empty() || !keep_rel(rel) {
            continue;
        }
        let target = dest_dir.join(rel);
        if !target.starts_with(dest_dir) {
            return Err(format!("Escaped destination path rejected: {}", normalized));
        }
        if entry.is_dir() {
            std::fs::create_dir_all(&target).map_err(|e| e.to_string())?;
        } else {
            if let Some(parent) = target.parent() {
                std::fs::create_dir_all(parent).map_err(|e| e.to_string())?;
            }
            let mut out = std::fs::File::create(&target).map_err(|e| e.to_string())?;
            std::io::copy(&mut entry, &mut out).map_err(|e| e.to_string())?;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use ed25519_dalek::{Signer, SigningKey};

    #[test]
    fn rejects_forged_or_unpinned_manifest() {
        let sk = SigningKey::from_bytes(&[7u8; 32]);
        let mut arts = BTreeMap::new();
        arts.insert(
            "win32-x64".to_string(),
            ManifestArtifact {
                filename: "Voxly-windows-x64.zip".to_string(),
                url: "https://github.com/pankaj-q/Voxly/releases/latest/download/Voxly-windows-x64.zip".to_string(),
                sha256: "a".repeat(64),
                size: 4_500_000,
            },
        );
        let mut m = SignedManifest {
            schema_version: 2,
            package_name: "voxly".to_string(),
            version: "1.0.5".to_string(),
            build_number: "10005".to_string(),
            key_id: TRUSTED_MANIFEST_KEY_ID.to_string(),
            signature: String::new(),
            artifacts: arts,
        };
        let sig = sk.sign(&canonical_manifest_message(&m));
        m.signature = base64::engine::general_purpose::STANDARD.encode(sig.to_bytes());
        assert!(verify_signed_manifest(&m, "1.0.5", "voxly").is_err());
    }

    #[test]
    fn zip_entry_safety_blocks_traversal() {
        assert!(is_safe_zip_entry("Voxly/Voxly.exe", "Voxly"));
        assert!(!is_safe_zip_entry("Voxly/../../evil.exe", "Voxly"));
        assert!(!is_safe_zip_entry("C:\\Windows\\evil.exe", "Voxly"));
        assert!(!is_safe_zip_entry("/etc/passwd", "Voxly"));
    }
}
