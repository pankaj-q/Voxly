import Foundation

enum TranscriptionBackend: String, CaseIterable, Codable, Identifiable {
    case whisperKit
    case appleSpeech
    case groq
    case openAI

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .whisperKit: return "WhisperKit (Local)"
        case .appleSpeech: return "Apple Speech (Built-in)"
        case .groq: return "Groq Whisper (Cloud)"
        case .openAI: return "OpenAI Whisper (Cloud)"
        }
    }

    var subtitle: String {
        switch self {
        case .whisperKit: return "Private, offline Apple Silicon CoreML"
        case .appleSpeech: return "Zero-download macOS dictation"
        case .groq: return "Ultra-fast cloud Whisper API"
        case .openAI: return "OpenAI cloud transcription API"
        }
    }
}

enum WhisperModelVariant: String, CaseIterable, Codable, Identifiable {
    case tinyEn = "openai_whisper-tiny.en"
    case baseEn = "openai_whisper-base.en"
    case baseMulti = "openai_whisper-base"
    case smallEn = "openai_whisper-small.en"
    case smallMulti = "openai_whisper-small"
    case largeV3Turbo = "openai_whisper-large-v3-v20240930"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .tinyEn: return "Tiny English (~75 MB)"
        case .baseEn: return "Base English (~145 MB)"
        case .baseMulti: return "Base Multilingual (~145 MB)"
        case .smallEn: return "Small English (~480 MB)"
        case .smallMulti: return "Small Multilingual (~480 MB)"
        case .largeV3Turbo: return "Large v3 Turbo (~1.5 GB)"
        }
    }

    var shortLabel: String {
        switch self {
        case .tinyEn: return "Tiny.en"
        case .baseEn: return "Base.en"
        case .baseMulti: return "Base"
        case .smallEn: return "Small.en"
        case .smallMulti: return "Small"
        case .largeV3Turbo: return "Large-v3-Turbo"
        }
    }

    var descriptionText: String {
        switch self {
        case .tinyEn: return "Fastest download & startup. Good for quick English notes."
        case .baseEn: return "Very fast with solid everyday English accuracy."
        case .baseMulti: return "Fast multilingual model (English, Hindi/Hinglish, 99 languages)."
        case .smallEn: return "Great balance of speed and technical English accuracy."
        case .smallMulti: return "High accuracy multilingual model (great for mixed accents)."
        case .largeV3Turbo: return "Official 4-layer Whisper Large v3 Turbo (~1.5 GB) — best accuracy & speed."
        }
    }

    var isMultilingual: Bool {
        switch self {
        case .baseMulti, .smallMulti, .largeV3Turbo:
            return true
        case .tinyEn, .baseEn, .smallEn:
            return false
        }
    }
}

enum CleanupMode: String, CaseIterable, Codable, Identifiable {
    case off
    case rulesOnly
    case appleIntelligence
    case cloudLLM

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .off: return "Raw Transcript"
        case .rulesOnly: return "Smart Rules (Offline)"
        case .appleIntelligence: return "Apple Intelligence (On-Device)"
        case .cloudLLM: return "Cloud LLM Polish"
        }
    }

    var subtitle: String {
        switch self {
        case .off: return "Insert speech-to-text output as-is + dictionary/snippets"
        case .rulesOnly: return "Remove filler words (um/uh), fix spacing & casing"
        case .appleIntelligence: return "Uses macOS FoundationModels for self-corrections & formatting"
        case .cloudLLM: return "Uses your OpenAI-compatible API key for smart cleanup"
        }
    }
}

enum HotkeyPreset: String, CaseIterable, Codable, Identifiable {
    case fnKey
    case rightOption
    case rightCommand
    case optionSpace
    case controlSpace

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .fnKey: return "Fn (Globe)"
        case .rightOption: return "Right Option (⌥)"
        case .rightCommand: return "Right Command (⌘)"
        case .optionSpace: return "Option + Space (⌥Space)"
        case .controlSpace: return "Control + Space (⌃Space)"
        }
    }

    var shortBadge: String {
        switch self {
        case .fnKey: return "Fn"
        case .rightOption: return "Right ⌥"
        case .rightCommand: return "Right ⌘"
        case .optionSpace: return "⌥Space"
        case .controlSpace: return "⌃Space"
        }
    }

    var isModifierOnly: Bool {
        switch self {
        case .fnKey, .rightOption, .rightCommand:
            return true
        case .optionSpace, .controlSpace:
            return false
        }
    }
}

enum RecordingTriggerMode: String, CaseIterable, Codable, Identifiable {
    case holdAndDoubleTap
    case pushToTalkOnly
    case toggleOnly

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .holdAndDoubleTap: return "Hold to Talk + Double-Tap Lock"
        case .pushToTalkOnly: return "Hold to Talk Only"
        case .toggleOnly: return "Tap to Start / Tap to Stop"
        }
    }
}

enum RecordingIndicatorStyle: String, CaseIterable, Codable, Identifiable {
    case waveform5
    case glowingOrb
    case pulseBar

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .waveform5: return "5-Bar Waveform"
        case .glowingOrb: return "Glowing Orb"
        case .pulseBar: return "Glowing Bar"
        }
    }

    var subtitle: String {
        switch self {
        case .waveform5: return "5 frequency-reactive glowing bars (low to high)"
        case .glowingOrb: return "Luminous pulsing orb that reacts to your voice"
        case .pulseBar: return "Minimal glowing horizontal light bar"
        }
    }
}

enum DictationPhase: Equatable {
    case idle
    case listening(handsFree: Bool)
    case transcribing
    case polishing
    case notice(message: String, isError: Bool)

    var isActive: Bool {
        switch self {
        case .idle: return false
        default: return true
        }
    }
}

struct DictionaryEntry: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var spoken: String
    var replacement: String
    var isSnippet: Bool = false
}

struct TranscriptRecord: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var date: Date = Date()
    var rawText: String
    var finalText: String
    var targetAppName: String
    var durationSeconds: Double
    var wordCount: Int
    var backendName: String
}

struct AudioInputDevice: Identifiable, Hashable {
    var id: String // "default" or CoreAudio UID
    var name: String
    var deviceID: UInt32
}

struct PermissionStatus: Equatable {
    var microphone: Bool = false
    var accessibility: Bool = false
    var inputMonitoring: Bool = false
    var speechRecognition: Bool = false
}

struct SoundChoice: Identifiable, Hashable {
    var id: String { name }
    let name: String
    let displayName: String

    static let noneName = "None"

    static let kenneyPresets: [(name: String, display: String)] = [
        ("kenney:click_001", "Kenney Click Soft"),
        ("kenney:click_002", "Kenney Click Crisp"),
        ("kenney:click_003", "Kenney Click Tap"),
        ("kenney:click_004", "Kenney Click Light"),
        ("kenney:tick_001", "Kenney Tick Soft"),
        ("kenney:tick_002", "Kenney Tick Crisp"),
        ("kenney:tick_004", "Kenney Tick Deep"),
        ("kenney:select_001", "Kenney Select Soft"),
        ("kenney:select_002", "Kenney Select Pop"),
        ("kenney:select_004", "Kenney Select Bright"),
        ("kenney:switch_001", "Kenney Switch 1"),
        ("kenney:switch_002", "Kenney Switch 2"),
        ("kenney:switch_003", "Kenney Switch 3"),
        ("kenney:toggle_001", "Kenney Toggle On"),
        ("kenney:toggle_002", "Kenney Toggle Off"),
        ("kenney:glass_001", "Kenney Glass 1"),
        ("kenney:glass_002", "Kenney Glass 2"),
        ("kenney:glass_004", "Kenney Glass 4"),
        ("kenney:pluck_001", "Kenney Pluck 1"),
        ("kenney:pluck_002", "Kenney Pluck 2"),
        ("kenney:confirmation_002", "Kenney Confirm"),
        ("kenney:drop_002", "Kenney Drop"),
        ("kenney:open_001", "Kenney Open"),
        ("kenney:close_001", "Kenney Close"),
        ("kenney:back_003", "Kenney Back"),
        ("kenney:maximize_004", "Kenney Maximize"),
        ("kenney:bong_001", "Kenney Bong"),
        ("kenney:error_005", "Kenney Alert")
    ]

    static func choices(includingCustomValue custom: String? = nil) -> [SoundChoice] {
        var list = availableSounds
        if let custom, custom.hasPrefix("file:") {
            let path = String(custom.dropFirst("file:".count))
            let filename = URL(fileURLWithPath: path).lastPathComponent
            list.insert(SoundChoice(name: custom, displayName: "Custom: \(filename)"), at: 1)
        }
        return list
    }

    static var availableSounds: [SoundChoice] {
        var choices: [SoundChoice] = [
            SoundChoice(name: noneName, displayName: "None (Silent)")
        ]
        for item in kenneyPresets {
            choices.append(SoundChoice(name: item.name, displayName: item.display))
        }
        let soundsDir = URL(fileURLWithPath: "/System/Library/Sounds", isDirectory: true)
        if let files = try? FileManager.default.contentsOfDirectory(at: soundsDir, includingPropertiesForKeys: nil) {
            let names = files
                .filter { $0.pathExtension.lowercased() == "aiff" }
                .map { $0.deletingPathExtension().lastPathComponent }
                .sorted()
            for name in names {
                choices.append(SoundChoice(name: name, displayName: name))
            }
        } else {
            let fallback = ["Basso", "Blow", "Bottle", "Frog", "Funk", "Glass", "Hero", "Morse", "Ping", "Pop", "Purr", "Sosumi", "Submarine", "Tink"]
            for name in fallback {
                choices.append(SoundChoice(name: name, displayName: name))
            }
        }
        return choices
    }
}
