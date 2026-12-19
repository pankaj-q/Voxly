pub fn play_wav_bytes(wav_bytes: &'static [u8]) {
    #[cfg(windows)]
    {
        use windows_sys::Win32::Media::Audio::{PlaySoundW, SND_ASYNC, SND_MEMORY, SND_NODEFAULT};
        unsafe {
            PlaySoundW(
                wav_bytes.as_ptr() as *const u16,
                std::ptr::null_mut(),
                SND_MEMORY | SND_ASYNC | SND_NODEFAULT,
            );
        }
    }
    #[cfg(not(windows))]
    {
        let _ = wav_bytes;
    }
}

pub fn play_cue_by_name(choice: &str) {
    let bytes: Option<&'static [u8]> = match choice {
        // 14 macOS System Sounds
        "Basso" => Some(include_bytes!("../assets/Basso.wav")),
        "Blow" => Some(include_bytes!("../assets/Blow.wav")),
        "Bottle" | "bottle" => Some(include_bytes!("../assets/Bottle.wav")),
        "Frog" => Some(include_bytes!("../assets/Frog.wav")),
        "Funk" => Some(include_bytes!("../assets/Funk.wav")),
        "Glass" => Some(include_bytes!("../assets/Glass.wav")),
        "Hero" => Some(include_bytes!("../assets/Hero.wav")),
        "Morse" => Some(include_bytes!("../assets/Morse.wav")),
        "Ping" => Some(include_bytes!("../assets/Ping.wav")),
        "Pop" => Some(include_bytes!("../assets/Pop.wav")),
        "Purr" => Some(include_bytes!("../assets/Purr.wav")),
        "Sosumi" => Some(include_bytes!("../assets/Sosumi.wav")),
        "Submarine" => Some(include_bytes!("../assets/Submarine.wav")),
        "Tink" => Some(include_bytes!("../assets/Tink.wav")),
        // 28 Kenney Presets (matching macOS SoundChoice.kenneyPresets)
        "kenney:click_001" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/click_001.wav")),
        "kenney:click_002" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/click_002.wav")),
        "kenney:click_003" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/click_003.wav")),
        "kenney:click_004" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/click_004.wav")),
        "kenney:tick_001" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/tick_001.wav")),
        "kenney:tick_002" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/tick_002.wav")),
        "kenney:tick_004" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/tick_004.wav")),
        "kenney:select_001" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/select_001.wav")),
        "kenney:select_002" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/select_002.wav")),
        "kenney:select_004" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/select_004.wav")),
        "kenney:switch_001" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/switch_001.wav")),
        "kenney:switch_002" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/switch_002.wav")),
        "kenney:switch_003" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/switch_003.wav")),
        "kenney:toggle_001" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/toggle_001.wav")),
        "kenney:toggle_002" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/toggle_002.wav")),
        "kenney:glass_001" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/glass_001.wav")),
        "kenney:glass_002" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/glass_002.wav")),
        "kenney:glass_004" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/glass_004.wav")),
        "kenney:pluck_001" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/pluck_001.wav")),
        "kenney:pluck_002" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/pluck_002.wav")),
        "kenney:confirmation_002" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/confirmation_002.wav")),
        "kenney:drop_002" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/drop_002.wav")),
        "kenney:open_001" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/open_001.wav")),
        "kenney:close_001" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/close_001.wav")),
        "kenney:back_003" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/back_003.wav")),
        "kenney:maximize_004" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/maximize_004.wav")),
        "kenney:bong_001" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/bong_001.wav")),
        "kenney:error_005" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/error_005.wav")),
        _ => None,
    };
    if let Some(data) = bytes {
        play_wav_bytes(data);
    }
}
