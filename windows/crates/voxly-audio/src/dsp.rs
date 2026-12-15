pub const TARGET_SAMPLE_RATE: usize = 16_000;
const FRAME_SIZE: usize = 320; // 20ms @ 16kHz

pub fn has_active_speech(samples: &[f32]) -> bool {
    if samples.len() < FRAME_SIZE {
        return false;
    }
    let mean = samples.iter().copied().sum::<f32>() / samples.len() as f32;
    let frame_count = samples.len() / FRAME_SIZE;
    for f in 0..frame_count {
        let start = f * FRAME_SIZE;
        let slice = &samples[start..start + FRAME_SIZE];
        let mut sq_sum = 0.0f32;
        for &s in slice {
            let centered = s - mean;
            sq_sum += centered * centered;
        }
        let rms = (sq_sum / FRAME_SIZE as f32).sqrt();
        if rms > 0.0035 {
            return true;
        }
    }
    false
}

pub fn normalize_speech_audio(samples: &[f32]) -> Vec<f32> {
    if samples.len() <= 64 {
        return samples.to_vec();
    }

    let mean = samples.iter().copied().sum::<f32>() / samples.len() as f32;
    let mut working: Vec<f32> = if mean.abs() > 1e-6 {
        samples.iter().map(|&s| s - mean).collect()
    } else {
        samples.to_vec()
    };

    // 80 Hz single-pole high-pass filter @ 16kHz
    let alpha = 0.969f32;
    let mut filtered = vec![0.0f32; working.len()];
    let mut prev_x = working[0];
    let mut prev_y = 0.0f32;
    for i in 1..working.len() {
        let x = working[i];
        let y = alpha * (prev_y + x - prev_x);
        filtered[i] = y;
        prev_x = x;
        prev_y = y;
    }
    working.clear();

    let frame_count = filtered.len() / FRAME_SIZE;
    if frame_count == 0 {
        return filtered;
    }

    let active_threshold = 0.004f32;
    let mut frame_rms = Vec::with_capacity(frame_count);
    for f in 0..frame_count {
        let start = f * FRAME_SIZE;
        let sq: f32 = filtered[start..start + FRAME_SIZE].iter().map(|&s| s * s).sum();
        frame_rms.push((sq / FRAME_SIZE as f32).sqrt());
    }

    let first_active = frame_rms.iter().position(|&r| r > active_threshold);
    let last_active = frame_rms.iter().rposition(|&r| r > active_threshold);
    let (Some(first_f), Some(last_f)) = (first_active, last_active) else {
        return filtered;
    };

    let pad_samples = 2880usize; // 180ms
    let start_idx = (first_f * FRAME_SIZE).saturating_sub(pad_samples);
    let end_idx = ((last_f + 1) * FRAME_SIZE + pad_samples).min(filtered.len());
    let mut trimmed = filtered[start_idx..end_idx].to_vec();

    let active_vals: Vec<f32> = frame_rms.into_iter().filter(|&r| r > active_threshold).collect();
    let speech_rms = if !active_vals.is_empty() {
        active_vals.iter().sum::<f32>() / active_vals.len() as f32
    } else {
        let sq: f32 = trimmed.iter().map(|&s| s * s).sum();
        (sq / trimmed.len() as f32).sqrt()
    };

    let raw_peak = trimmed
        .iter()
        .fold(0.0f32, |acc, &s| acc.max(s.abs()));

    if speech_rms > 0.0018 && raw_peak > 0.004 {
        let mut gain = (0.16 / speech_rms).clamp(1.0, 14.0);
        if raw_peak * gain < 0.35 {
            gain = (0.50 / raw_peak).clamp(gain, 14.0);
        }
        if gain > 1.02 {
            for s in &mut trimmed {
                *s *= gain;
            }
        }
        for s in &mut trimmed {
            let ax = s.abs();
            if ax > 0.85 {
                let limited = 0.85 + 0.10 * ((ax - 0.85) / 0.10).tanh();
                let capped = limited.min(0.95);
                *s = if *s >= 0.0 { capped } else { -capped };
            }
        }
    }

    trimmed
}

pub fn find_best_split_index(
    samples: &[f32],
    min_chunk_samples: usize,
    max_chunk_samples: usize,
) -> Option<usize> {
    if samples.len() < min_chunk_samples {
        return None;
    }

    let max_scan = samples.len().min(max_chunk_samples);
    let frame_count = max_scan / FRAME_SIZE;
    let min_frame = min_chunk_samples / FRAME_SIZE;
    if frame_count <= min_frame + 7 {
        return None;
    }

    let scan_len = frame_count * FRAME_SIZE;
    let mean = samples[..scan_len].iter().copied().sum::<f32>() / scan_len as f32;
    let mut frame_rms = Vec::with_capacity(frame_count);
    for f in 0..frame_count {
        let start = f * FRAME_SIZE;
        let sq: f32 = samples[start..start + FRAME_SIZE]
            .iter()
            .map(|&s| {
                let c = s - mean;
                c * c
            })
            .sum();
        frame_rms.push((sq / FRAME_SIZE as f32).sqrt());
    }

    let pause_frames = 7usize;
    let quiet_threshold = 0.0065f32;
    let mut quiet_run = 0usize;
    for (f, &rms) in frame_rms.iter().enumerate().skip(min_frame) {
        if rms < quiet_threshold {
            quiet_run += 1;
            if quiet_run >= pause_frames {
                let mid = f - (quiet_run / 2);
                return Some(mid * FRAME_SIZE);
            }
        } else {
            quiet_run = 0;
        }
    }

    if samples.len() < max_chunk_samples {
        return None;
    }

    let search_start = min_frame.max(frame_count.saturating_sub((16_000 * 5 / 2) / FRAME_SIZE));
    let mut best_frame = search_start;
    let mut lowest = f32::MAX;
    for (f, &rms) in frame_rms.iter().enumerate().skip(search_start) {
        if rms < lowest {
            lowest = rms;
            best_frame = f;
        }
    }
    Some(best_frame * FRAME_SIZE)
}

pub fn encode_wav_16khz_mono(samples: &[f32]) -> Vec<u8> {
    let sample_rate: u32 = TARGET_SAMPLE_RATE as u32;
    let num_channels: u16 = 1;
    let bits_per_sample: u16 = 16;
    let byte_rate = sample_rate * u32::from(num_channels) * u32::from(bits_per_sample / 8);
    let block_align = num_channels * (bits_per_sample / 8);
    let data_size = (samples.len() * 2) as u32;
    let chunk_size = 36 + data_size;

    let mut out = Vec::with_capacity(44 + data_size as usize);
    out.extend_from_slice(b"RIFF");
    out.extend_from_slice(&chunk_size.to_le_bytes());
    out.extend_from_slice(b"WAVEfmt ");
    out.extend_from_slice(&16u32.to_le_bytes());
    out.extend_from_slice(&1u16.to_le_bytes());
    out.extend_from_slice(&num_channels.to_le_bytes());
    out.extend_from_slice(&sample_rate.to_le_bytes());
    out.extend_from_slice(&byte_rate.to_le_bytes());
    out.extend_from_slice(&block_align.to_le_bytes());
    out.extend_from_slice(&bits_per_sample.to_le_bytes());
    out.extend_from_slice(b"data");
    out.extend_from_slice(&data_size.to_le_bytes());

    for &s in samples {
        let clamped = s.clamp(-1.0, 1.0);
        let int16 = (clamped * f32::from(i16::MAX)) as i16;
        out.extend_from_slice(&int16.to_le_bytes());
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::f32::consts::PI;

    #[test]
    fn normalizes_quiet_speech_and_ignores_silence() {
        let quiet: Vec<f32> = (0..4800)
            .map(|i| (2.0 * PI * 300.0 * i as f32 / 16000.0).sin() * 0.03)
            .collect();
        let boosted = normalize_speech_audio(&quiet);
        let peak = boosted.iter().fold(0.0f32, |m, &x| m.max(x.abs()));
        assert!(peak > 0.30 && peak <= 0.95);

        let silence = vec![0.0001f32; 3200];
        assert!(!has_active_speech(&silence));
        assert!(!has_active_speech(&vec![0.2f32; 3200]));
    }

    #[test]
    fn splits_inside_pause_boundary() {
        let mut buf: Vec<f32> = (0..(16000 * 5 + 3200))
            .map(|i| (2.0 * PI * 240.0 * i as f32 / 16000.0).sin() * 0.25)
            .collect();
        let p_start = buf.len();
        buf.extend(vec![0.0f32; 4800]);
        let p_end = buf.len();
        buf.extend((0..(16000 * 2)).map(|i| (2.0 * PI * 240.0 * i as f32 / 16000.0).sin() * 0.25));

        let idx = find_best_split_index(&buf, 16000 * 5, 16000 * 12).expect("split expected");
        assert!(idx >= p_start && idx <= p_end);
    }
}
