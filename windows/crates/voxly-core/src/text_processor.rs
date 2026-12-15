use crate::hinglish::transliterate_devanagari_to_hinglish;
use crate::models::DictionaryEntry;
use regex::Regex;
use url::Url;

pub fn normalize_for_snippet_match(text: &str) -> String {
    text.to_lowercase()
        .chars()
        .filter(|c| c.is_alphanumeric() || c.is_whitespace())
        .collect::<String>()
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
}

pub fn apply_rule_cleanup(input: &str, remove_fillers: bool) -> String {
    let mut text = input.to_string();

    if let Ok(re) = Regex::new(r"(?i)[,.]?\s*\bnew paragraph\b[,.]?\s*") {
        text = re.replace_all(&text, "\n\n").into_owned();
    }
    if let Ok(re) = Regex::new(r"(?i)[,.]?\s*\b(?:new|next) line\b[,.]?\s*") {
        text = re.replace_all(&text, "\n").into_owned();
    }
    if let Ok(re) = Regex::new(r"(?i)(?:^|[.!?\n]\s*)[^.!?\n]*?\bscratch that\b[,.!?]*\s*") {
        text = re.replace_all(&text, "").into_owned();
    }

    if remove_fillers {
        if let Ok(re) = Regex::new(r"(?i),\s*(?:um+|uh+|uhh+|erm+|emm+|ah+)\s*,") {
            text = re.replace_all(&text, ",").into_owned();
        }
        if let Ok(re) = Regex::new(r"(?i)(?:^|[ \t])(?:um+|uh+|uhh+|erm+|emm+|ah+)(?:,|\.|\b)") {
            text = re.replace_all(&text, " ").into_owned();
        }
    }

    // Collapse repeated consecutive short stutter words
    let stutter_set = ["i", "the", "a", "an", "to", "we", "you", "it", "is", "that", "and", "but", "so"];
    let tokens: Vec<String> = text.split(' ').map(|s| s.to_string()).collect();
    let mut collapsed: Vec<String> = Vec::with_capacity(tokens.len());
    for tok in tokens {
        let lower = tok.to_lowercase();
        let prev_matches = collapsed
            .last()
            .map(|p| p.to_lowercase() == lower && stutter_set.contains(&lower.as_str()))
            .unwrap_or(false);
        if !prev_matches {
            collapsed.push(tok);
        }
    }
    text = collapsed.join(" ");

    if let Ok(re) = Regex::new(r"[ \t]+([,.!?;:])") {
        text = re.replace_all(&text, "$1").into_owned();
    }
    if let Ok(re) = Regex::new(r"[ \t]{2,}") {
        text = re.replace_all(&text, " ").into_owned();
    }

    let lines: Vec<String> = text
        .split('\n')
        .map(|line| {
            let trimmed = line.trim_matches(|c| c == ' ' || c == '\t');
            let mut chars = trimmed.chars();
            match chars.next() {
                None => String::new(),
                Some(first) if first.is_lowercase() => {
                    first.to_uppercase().collect::<String>() + chars.as_str()
                }
                Some(_) => trimmed.to_string(),
            }
        })
        .collect();

    lines.join("\n").trim().to_string()
}

pub fn apply_dictionary(text: &str, entries: &[DictionaryEntry]) -> String {
    let mut result = text.to_string();
    for entry in entries.iter().filter(|e| !e.is_snippet) {
        let spoken = entry.spoken.trim();
        if spoken.is_empty() {
            continue;
        }
        let pattern = format!(r"(?i)\b{}\b", regex::escape(spoken));
        if let Ok(re) = Regex::new(&pattern) {
            result = re
                .replace_all(&result, regex::NoExpand(&entry.replacement))
                .into_owned();
        }
    }
    result
}

pub fn validate_polished_transcript(original: &str, candidate: &str) -> Option<String> {
    let trimmed_orig = original.trim();
    let cleaned = candidate
        .trim()
        .replace("<transcript>", "")
        .replace("</transcript>", "");
    let cleaned = cleaned.trim().to_string();
    if cleaned.is_empty() || trimmed_orig.is_empty() {
        return None;
    }

    let orig_words = trimmed_orig.split_whitespace().count();
    let cand_words = cleaned.split_whitespace().count();
    if cand_words == 0 {
        return None;
    }

    let max_allowed = std::cmp::max(orig_words + 4, ((orig_words as f64) * 1.35) as usize);
    if cand_words > max_allowed {
        return None;
    }

    let has_scratch = trimmed_orig.to_lowercase().contains("scratch that");
    if !has_scratch && orig_words >= 3 {
        let min_allowed = std::cmp::max(2, ((orig_words as f64) * 0.72).ceil() as usize);
        if cand_words < min_allowed {
            return None;
        }
    }

    if !trimmed_orig.contains('\n') && (cleaned.contains("\n1.") || cleaned.contains("\n- ")) {
        return None;
    }

    Some(cleaned)
}

pub fn is_allowed_endpoint_url(raw_url: &str) -> bool {
    let Ok(parsed) = Url::parse(raw_url.trim()) else {
        return false;
    };
    let scheme = parsed.scheme().to_ascii_lowercase();
    let Some(host) = parsed.host_str() else {
        return false;
    };
    let host_lower = host.to_ascii_lowercase();
    if host_lower.is_empty() {
        return false;
    }
    if scheme == "https" {
        return true;
    }
    scheme == "http" && matches!(host_lower.as_str(), "localhost" | "127.0.0.1" | "::1")
}

pub fn is_hinglish_mode(language_code: &str) -> bool {
    matches!(language_code.trim(), "hinglish" | "hi-Latn")
}

pub fn process_local_pipeline(
    raw_text: &str,
    language_code: &str,
    cleanup_rules: bool,
    remove_fillers: bool,
    entries: &[DictionaryEntry],
) -> String {
    let trimmed = raw_text.trim();
    if trimmed.is_empty() {
        return String::new();
    }

    let norm_key = normalize_for_snippet_match(trimmed);
    if let Some(snippet) = entries
        .iter()
        .find(|e| e.is_snippet && normalize_for_snippet_match(&e.spoken) == norm_key)
    {
        return snippet.replacement.clone();
    }

    let is_hinglish = is_hinglish_mode(language_code);
    let mut working = if is_hinglish {
        transliterate_devanagari_to_hinglish(trimmed)
    } else {
        trimmed.to_string()
    };

    if cleanup_rules {
        working = apply_rule_cleanup(&working, remove_fillers);
    }

    if is_hinglish {
        working = transliterate_devanagari_to_hinglish(&working);
    }

    working = apply_dictionary(&working, entries);
    working.trim().to_string()
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde::Deserialize;
    use std::fs;
    use std::path::PathBuf;

    #[derive(Deserialize)]
    #[serde(rename_all = "camelCase")]
    struct RuleCase {
        input: String,
        remove_fillers: bool,
        expected: String,
    }

    #[derive(Deserialize)]
    struct HinglishCase {
        input: String,
        expected: String,
    }

    #[derive(Deserialize)]
    struct FidelityCase {
        original: String,
        candidate: String,
        accepted: bool,
    }

    #[derive(Deserialize)]
    struct UrlCase {
        url: String,
        allowed: bool,
    }

    #[derive(Deserialize)]
    #[serde(rename_all = "camelCase")]
    struct Vectors {
        rule_cleanup: Vec<RuleCase>,
        hinglish_transliteration: Vec<HinglishCase>,
        fidelity_guard: Vec<FidelityCase>,
        url_security: Vec<UrlCase>,
    }

    #[test]
    fn matches_shared_cross_platform_vectors() {
        let mut p = PathBuf::from(env!("CARGO_MANIFEST_DIR"));
        p.pop(); // crates
        p.pop(); // windows
        p.pop(); // repo root
        p.push("shared/spec/text_pipeline_vectors.json");

        let raw = fs::read_to_string(&p).expect("Missing shared/spec/text_pipeline_vectors.json");
        let vectors: Vectors = serde_json::from_str(&raw).expect("Invalid vector JSON");

        for tc in vectors.rule_cleanup {
            assert_eq!(apply_rule_cleanup(&tc.input, tc.remove_fillers), tc.expected);
        }
        for tc in vectors.hinglish_transliteration {
            assert_eq!(transliterate_devanagari_to_hinglish(&tc.input), tc.expected);
        }
        for tc in vectors.fidelity_guard {
            assert_eq!(
                validate_polished_transcript(&tc.original, &tc.candidate).is_some(),
                tc.accepted
            );
        }
        for tc in vectors.url_security {
            assert_eq!(is_allowed_endpoint_url(&tc.url), tc.allowed);
        }
    }
}
