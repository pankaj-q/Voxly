import AppKit
import Foundation

enum AppUISoundEvent: String, CaseIterable, Identifiable {
    case tabSwitch
    case toggleChanged
    case optionPicked
    case buttonTap
    case addOrSuccess
    case copyItem
    case deleteOrClear
    case windowOpen
    case windowClose
    case refreshAction
    case errorAlert

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .tabSwitch: return "Sidebar Tab Switch"
        case .toggleChanged: return "Toggle Switch"
        case .optionPicked: return "Picker / Option Select"
        case .buttonTap: return "Button Click"
        case .addOrSuccess: return "Add / Save / Download"
        case .copyItem: return "Copy Transcript"
        case .deleteOrClear: return "Delete / Clear"
        case .windowOpen: return "Open Window"
        case .windowClose: return "Close Window"
        case .refreshAction: return "Refresh / Relaunch"
        case .errorAlert: return "Validation / Alert"
        }
    }

    var defaultChoice: String {
        switch self {
        case .tabSwitch: return "kenney:tick_001"
        case .toggleChanged: return "kenney:toggle_001"
        case .optionPicked: return "kenney:click_001"
        case .buttonTap: return "kenney:click_003"
        case .addOrSuccess: return "kenney:confirmation_002"
        case .copyItem: return "kenney:drop_002"
        case .deleteOrClear: return "kenney:back_003"
        case .windowOpen: return "kenney:open_001"
        case .windowClose: return "kenney:close_001"
        case .refreshAction: return "kenney:maximize_004"
        case .errorAlert: return "kenney:error_005"
        }
    }

    var defaultResourceFileName: String {
        String(defaultChoice.dropFirst("kenney:".count))
    }
}

@MainActor
final class SoundEffectManager {
    static let shared = SoundEffectManager()

    private var cachedSounds: [String: NSSound] = [:]

    private init() {
        preloadAll()
    }

    func preloadAll() {
        for preset in SoundChoice.kenneyPresets {
            let file = preset.name.replacingOccurrences(of: "kenney:", with: "")
            _ = loadBundledKenneySound(named: file)
        }
    }

    func play(_ event: AppUISoundEvent) {
        let settings = AppSettings.shared
        guard settings.uiSoundEffectsEnabled else { return }
        let choice = settings.soundChoice(for: event)
        guard choice != SoundChoice.noneName, !choice.isEmpty else { return }
        playResolved(key: choice, volume: Float(settings.soundVolume) * 0.85)
    }

    func playCue(named soundName: String, volume: Float) {
        guard soundName != SoundChoice.noneName, !soundName.isEmpty else { return }
        playResolved(key: soundName, volume: volume)
    }

    func bundledSoundExists(named fileName: String) -> Bool {
        resolveBundledSoundURL(named: fileName) != nil
    }

    private func playResolved(key: String, volume: Float) {
        let sound: NSSound?
        if key.hasPrefix("kenney:") {
            let fileName = String(key.dropFirst("kenney:".count))
            sound = loadBundledKenneySound(named: fileName)
        } else if key.hasPrefix("file:") {
            let path = String(key.dropFirst("file:".count))
            sound = loadCustomFileSound(at: path)
        } else {
            sound = loadSystemSound(named: key)
        }
        guard let sound else { return }
        sound.stop()
        sound.volume = max(0.05, min(1.0, volume))
        sound.play()
    }

    private func loadCustomFileSound(at path: String) -> NSSound? {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL
        let cleanPath = standardized.path
        let cacheKey = "file:\(cleanPath)"
        if let cached = cachedSounds[cacheKey] {
            return cached
        }
        guard let resourceValues = try? standardized.resourceValues(forKeys: [.isRegularFileKey]),
              resourceValues.isRegularFile == true,
              let sound = NSSound(contentsOf: standardized, byReference: true) else {
            return nil
        }
        cachedSounds[cacheKey] = sound
        return sound
    }

    private func loadBundledKenneySound(named fileName: String) -> NSSound? {
        let cacheKey = "kenney:\(fileName)"
        if let cached = cachedSounds[cacheKey] {
            return cached
        }
        guard let url = resolveBundledSoundURL(named: fileName),
              let sound = NSSound(contentsOf: url, byReference: true) else {
            return nil
        }
        cachedSounds[cacheKey] = sound
        return sound
    }

    private func loadSystemSound(named soundName: String) -> NSSound? {
        if let cached = cachedSounds[soundName] {
            return cached
        }
        let path = "/System/Library/Sounds/\(soundName).aiff"
        let sound = NSSound(contentsOfFile: path, byReference: true) ?? NSSound(named: NSSound.Name(soundName))
        if let sound {
            cachedSounds[soundName] = sound
        }
        return sound
    }

    private func resolveBundledSoundURL(named fileName: String) -> URL? {
        if let mainURL = Bundle.main.url(forResource: fileName, withExtension: "wav", subdirectory: "Sounds") {
            return mainURL
        }
        if let modSub = Bundle.module.url(forResource: fileName, withExtension: "wav", subdirectory: "Resources/Sounds") {
            return modSub
        }
        return Bundle.module.url(forResource: fileName, withExtension: "wav", subdirectory: "Sounds")
    }
}
