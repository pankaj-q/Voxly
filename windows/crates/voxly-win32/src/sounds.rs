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
        "bottle" => Some(include_bytes!("../assets/bottle.wav")),
        "kenney:click_004" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/click_004.wav")),
        "kenney:click_003" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/click_003.wav")),
        "kenney:click_001" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/click_001.wav")),
        "kenney:drop_002" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/drop_002.wav")),
        "kenney:confirmation_002" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/confirmation_002.wav")),
        "kenney:tick_001" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/tick_001.wav")),
        "kenney:toggle_001" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/toggle_001.wav")),
        "kenney:error_005" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/error_005.wav")),
        "kenney:bong_001" => Some(include_bytes!("../../../../Sources/Voxly/Resources/Sounds/bong_001.wav")),
        _ => None,
    };
    if let Some(data) = bytes {
        play_wav_bytes(data);
    }
}
