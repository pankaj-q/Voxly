import Foundation
import Observation
import Security

@MainActor
@Observable
final class AppSettings {
    static let shared = AppSettings()

    private enum Keys {
        static let backend = "wf.backend"
        static let whisperModel = "wf.whisperModel"
        static let cleanupMode = "wf.cleanupMode"
        static let hotkeyPreset = "wf.hotkeyPreset"
        static let triggerMode = "wf.triggerMode"
        static let languageCode = "wf.languageCode"
        static let selectedMicUID = "wf.selectedMicUID"
        static let playSoundCues = "wf.playSoundCues"
        static let uiSoundEffectsEnabled = "wf.uiSoundEffectsEnabled"
        static let uiSoundOverrides = "wf.uiSoundOverrides"
        static let startSoundName = "wf.startSoundName"
        static let stopSoundName = "wf.stopSoundName"
        static let soundVolume = "wf.soundVolume"
        static let recordingIndicatorStyle = "wf.recordingIndicatorStyle"
        static let restoreClipboard = "wf.restoreClipboard"
        static let liveStreamInsertion = "wf.liveStreamMode"
        static let autoEnterAfterPaste = "wf.autoSendOnPaste"
        static let removeFillerWords = "wf.removeFillerWords"
        static let launchOnboardingShown = "wf.launchOnboardingShown"
        static let cloudLLMBaseURL = "wf.cloudLLMBaseURL"
        static let cloudLLMModel = "wf.cloudLLMModel"
        static let telemetryEnabled = "wf.telemetryEnabled"
    }

    var backend: TranscriptionBackend {
        didSet {
            saveValue(backend.rawValue, forKey: Keys.backend)
            if backend != oldValue {
                Analytics.capture("transcription_backend_changed", properties: [
                    "backend": backend.rawValue,
                    "previous_backend": oldValue.rawValue
                ])
            }
        }
    }

    var whisperModel: WhisperModelVariant {
        didSet { saveValue(whisperModel.rawValue, forKey: Keys.whisperModel) }
    }

    var cleanupMode: CleanupMode {
        didSet {
            saveValue(cleanupMode.rawValue, forKey: Keys.cleanupMode)
            if cleanupMode != oldValue {
                Analytics.capture("cleanup_mode_changed", properties: [
                    "cleanup_mode": cleanupMode.rawValue,
                    "previous_cleanup_mode": oldValue.rawValue
                ])
            }
        }
    }

    var hotkeyPreset: HotkeyPreset {
        didSet { saveValue(hotkeyPreset.rawValue, forKey: Keys.hotkeyPreset) }
    }

    var triggerMode: RecordingTriggerMode {
        didSet { saveValue(triggerMode.rawValue, forKey: Keys.triggerMode) }
    }

    var languageCode: String {
        didSet { saveValue(languageCode, forKey: Keys.languageCode) }
    }

    var selectedMicUID: String {
        didSet { saveValue(selectedMicUID, forKey: Keys.selectedMicUID) }
    }

    var playSoundCues: Bool {
        didSet { saveValue(playSoundCues, forKey: Keys.playSoundCues) }
    }

    var uiSoundEffectsEnabled: Bool {
        didSet { saveValue(uiSoundEffectsEnabled, forKey: Keys.uiSoundEffectsEnabled) }
    }

    var uiSoundOverrides: [String: String] {
        didSet { saveValue(uiSoundOverrides, forKey: Keys.uiSoundOverrides) }
    }

    var startSoundName: String {
        didSet { saveValue(startSoundName, forKey: Keys.startSoundName) }
    }

    var stopSoundName: String {
        didSet { saveValue(stopSoundName, forKey: Keys.stopSoundName) }
    }

    var soundVolume: Double {
        didSet { saveValue(soundVolume, forKey: Keys.soundVolume) }
    }

    var recordingIndicatorStyle: RecordingIndicatorStyle {
        didSet { saveValue(recordingIndicatorStyle.rawValue, forKey: Keys.recordingIndicatorStyle) }
    }

    var restoreClipboard: Bool {
        didSet { saveValue(restoreClipboard, forKey: Keys.restoreClipboard) }
    }

    var liveStreamInsertion: Bool {
        didSet { saveValue(liveStreamInsertion, forKey: Keys.liveStreamInsertion) }
    }

    var autoEnterAfterPaste: Bool {
        didSet { saveValue(autoEnterAfterPaste, forKey: Keys.autoEnterAfterPaste) }
    }

    var removeFillerWords: Bool {
        didSet { saveValue(removeFillerWords, forKey: Keys.removeFillerWords) }
    }

    var hasCompletedOnboarding: Bool {
        didSet { saveValue(hasCompletedOnboarding, forKey: Keys.launchOnboardingShown) }
    }

    var cloudLLMBaseURL: String {
        didSet { saveValue(cloudLLMBaseURL, forKey: Keys.cloudLLMBaseURL) }
    }

    var cloudLLMModel: String {
        didSet { saveValue(cloudLLMModel, forKey: Keys.cloudLLMModel) }
    }

    var telemetryEnabled: Bool {
        didSet {
            saveValue(telemetryEnabled, forKey: Keys.telemetryEnabled)
            Analytics.setEnabled(telemetryEnabled)
        }
    }

    // Secrets stored in ~/Library/Application Support/Voxly/secrets.json (0600)
    var groqAPIKey: String = "" { didSet { persistSecrets() } }
    var openAIAPIKey: String = "" { didSet { persistSecrets() } }
    var cloudLLMAPIKey: String = "" { didSet { persistSecrets() } }

    var dictionaryEntries: [DictionaryEntry] = [] { didSet { persistDictionary() } }
    var history: [TranscriptRecord] = [] { didSet { persistHistory() } }

    private let defaults = UserDefaults.standard
    private let appSupportDir: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let voxlyDir = base.appendingPathComponent("Voxly", isDirectory: true)
        let legacyDir = base.appendingPathComponent("WhisperFlow", isDirectory: true)
        let fm = FileManager.default
        if !fm.fileExists(atPath: voxlyDir.path), fm.fileExists(atPath: legacyDir.path) {
            try? fm.moveItem(at: legacyDir, to: voxlyDir)
        }
        self.appSupportDir = voxlyDir
        try? fm.createDirectory(
            at: appSupportDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: appSupportDir.path)

        // Carry over legacy com.pankaj.WhisperFlow defaults once if Voxly has no saved settings yet
        if defaults.string(forKey: Keys.hotkeyPreset) == nil,
           let legacyDefaults = UserDefaults(suiteName: "com.pankaj.WhisperFlow") {
            let legacyKeys = [
                Keys.backend, Keys.whisperModel, Keys.cleanupMode,
                Keys.hotkeyPreset, Keys.triggerMode, Keys.languageCode,
                Keys.selectedMicUID, Keys.playSoundCues, Keys.startSoundName,
                Keys.stopSoundName, Keys.soundVolume, Keys.recordingIndicatorStyle,
                Keys.restoreClipboard, Keys.autoEnterAfterPaste, Keys.removeFillerWords,
                Keys.cloudLLMBaseURL, Keys.cloudLLMModel
            ]
            for key in legacyKeys {
                if let val = legacyDefaults.object(forKey: key) {
                    defaults.set(val, forKey: key)
                }
            }
        }

        self.backend = TranscriptionBackend(rawValue: defaults.string(forKey: Keys.backend) ?? "") ?? .whisperKit
        let savedModelRaw = defaults.string(forKey: Keys.whisperModel) ?? ""
        if savedModelRaw == "openai_whisper-large-v3_turbo" {
            self.whisperModel = .largeV3Turbo
            defaults.set(WhisperModelVariant.largeV3Turbo.rawValue, forKey: Keys.whisperModel)
        } else {
            self.whisperModel = WhisperModelVariant(rawValue: savedModelRaw) ?? .smallEn
        }
        self.cleanupMode = CleanupMode(rawValue: defaults.string(forKey: Keys.cleanupMode) ?? "") ?? .rulesOnly
        self.hotkeyPreset = HotkeyPreset(rawValue: defaults.string(forKey: Keys.hotkeyPreset) ?? "") ?? .fnKey
        self.triggerMode = RecordingTriggerMode(rawValue: defaults.string(forKey: Keys.triggerMode) ?? "") ?? .holdAndDoubleTap
        self.languageCode = defaults.string(forKey: Keys.languageCode) ?? "en"
        self.selectedMicUID = defaults.string(forKey: Keys.selectedMicUID) ?? "default"
        self.playSoundCues = defaults.object(forKey: Keys.playSoundCues) as? Bool ?? true
        self.uiSoundEffectsEnabled = defaults.object(forKey: Keys.uiSoundEffectsEnabled) as? Bool ?? true
        self.uiSoundOverrides = defaults.dictionary(forKey: Keys.uiSoundOverrides) as? [String: String] ?? [:]
        self.startSoundName = defaults.string(forKey: Keys.startSoundName) ?? "Bottle"
        self.stopSoundName = defaults.string(forKey: Keys.stopSoundName) ?? "Bottle"
        let savedVol = defaults.object(forKey: Keys.soundVolume) as? Double
        self.soundVolume = savedVol ?? 0.75
        self.recordingIndicatorStyle = RecordingIndicatorStyle(
            rawValue: defaults.string(forKey: Keys.recordingIndicatorStyle) ?? ""
        ) ?? .waveform5
        self.restoreClipboard = defaults.object(forKey: Keys.restoreClipboard) as? Bool ?? true
        // Clear any previously enabled mid-speech live typing so Voxly never injects partial guesses while speaking
        defaults.set(false, forKey: Keys.liveStreamInsertion)
        self.liveStreamInsertion = false
        self.autoEnterAfterPaste = defaults.object(forKey: Keys.autoEnterAfterPaste) as? Bool ?? false
        self.removeFillerWords = defaults.object(forKey: Keys.removeFillerWords) as? Bool ?? true
        self.hasCompletedOnboarding = defaults.bool(forKey: Keys.launchOnboardingShown)
        self.cloudLLMBaseURL = defaults.string(forKey: Keys.cloudLLMBaseURL) ?? "https://api.groq.com/openai/v1/chat/completions"
        self.cloudLLMModel = defaults.string(forKey: Keys.cloudLLMModel) ?? "llama-3.3-70b-versatile"
        self.telemetryEnabled = defaults.object(forKey: Keys.telemetryEnabled) as? Bool ?? true

        loadSecrets()
        loadDictionary()
        loadHistory()
    }

    var modelsDirectoryURL: URL {
        let url = appSupportDir.appendingPathComponent("Models", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func addHistoryRecord(_ record: TranscriptRecord) {
        history.insert(record, at: 0)
        if history.count > 200 {
            history = Array(history.prefix(200))
        }
    }

    func soundChoice(for event: AppUISoundEvent) -> String {
        uiSoundOverrides[event.rawValue] ?? event.defaultChoice
    }

    func setSoundChoice(_ choice: String, for event: AppUISoundEvent) {
        uiSoundOverrides[event.rawValue] = choice
    }

    func resetUISoundChoices() {
        uiSoundOverrides.removeAll()
    }

    func clearHistory() {
        history.removeAll()
    }

    var totalWordsDictated: Int {
        history.reduce(0) { $0 + $1.wordCount }
    }

    var estimatedMinutesSaved: Double {
        // Typing ~40 wpm vs speaking ~140 wpm
        let words = Double(totalWordsDictated)
        let typingMinutes = words / 40.0
        let speakingMinutes = words / 140.0
        return max(0, typingMinutes - speakingMinutes)
    }

    private func saveValue(_ value: Any?, forKey key: String) {
        defaults.set(value, forKey: key)
    }

    // MARK: - Persistence

    private struct SecretsPayload: Codable {
        var groqAPIKey: String
        var openAIAPIKey: String
        var cloudLLMAPIKey: String
    }

    struct BackupPayload: Codable {
        var schemaVersion: Int
        var hotkeyPreset: String
        var triggerMode: String
        var languageCode: String
        var cleanupMode: String
        var removeFillerWords: Bool
        var restoreClipboard: Bool
        var autoEnterAfterPaste: Bool
        var dictionaryEntries: [DictionaryEntry]
    }

    private var secretsURL: URL { appSupportDir.appendingPathComponent("secrets.json") }
    private var dictionaryURL: URL { appSupportDir.appendingPathComponent("dictionary.json") }
    private var historyURL: URL { appSupportDir.appendingPathComponent("history.json") }

    private static var shouldUseKeychain: Bool {
        Bundle.main.bundleURL.pathExtension == "app" &&
        ProcessInfo.processInfo.environment["VOXLY_DISABLE_KEYCHAIN"] != "1"
    }

    func exportSettingsBackupJSON() -> Data? {
        let payload = BackupPayload(
            schemaVersion: 1,
            hotkeyPreset: hotkeyPreset.rawValue,
            triggerMode: triggerMode.rawValue,
            languageCode: languageCode,
            cleanupMode: cleanupMode.rawValue,
            removeFillerWords: removeFillerWords,
            restoreClipboard: restoreClipboard,
            autoEnterAfterPaste: autoEnterAfterPaste,
            dictionaryEntries: dictionaryEntries
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? encoder.encode(payload)
    }

    func importSettingsBackupJSON(_ data: Data) throws {
        let payload = try JSONDecoder().decode(BackupPayload.self, from: data)
        if let preset = HotkeyPreset(rawValue: payload.hotkeyPreset) { hotkeyPreset = preset }
        if let trig = RecordingTriggerMode(rawValue: payload.triggerMode) { triggerMode = trig }
        if !payload.languageCode.isEmpty { languageCode = payload.languageCode }
        if let cleanup = CleanupMode(rawValue: payload.cleanupMode) { cleanupMode = cleanup }
        removeFillerWords = payload.removeFillerWords
        restoreClipboard = payload.restoreClipboard
        autoEnterAfterPaste = payload.autoEnterAfterPaste
        dictionaryEntries = payload.dictionaryEntries
    }

    private func loadSecrets() {
        if Self.shouldUseKeychain,
           let kcData = Self.readKeychainData(),
           let payload = try? JSONDecoder().decode(SecretsPayload.self, from: kcData) {
            groqAPIKey = payload.groqAPIKey
            openAIAPIKey = payload.openAIAPIKey
            cloudLLMAPIKey = payload.cloudLLMAPIKey
            return
        }

        guard let data = try? Data(contentsOf: secretsURL),
              let payload = try? JSONDecoder().decode(SecretsPayload.self, from: data) else {
            return
        }
        groqAPIKey = payload.groqAPIKey
        openAIAPIKey = payload.openAIAPIKey
        cloudLLMAPIKey = payload.cloudLLMAPIKey

        // One-time migration from plaintext 0600 file into macOS Keychain when running inside .app
        if Self.shouldUseKeychain && Self.writeKeychainData(data) {
            try? Data(repeating: 0, count: data.count).write(to: secretsURL, options: .atomic)
            try? FileManager.default.removeItem(at: secretsURL)
        }
    }

    private func persistSecrets() {
        let payload = SecretsPayload(
            groqAPIKey: groqAPIKey,
            openAIAPIKey: openAIAPIKey,
            cloudLLMAPIKey: cloudLLMAPIKey
        )
        if Self.shouldUseKeychain, let data = try? JSONEncoder().encode(payload) {
            if Self.writeKeychainData(data) {
                try? FileManager.default.removeItem(at: secretsURL)
                return
            }
        }
        persistJSON(payload, to: secretsURL, restrictive: true)
    }

    private static let keychainService = "com.pankaj.Voxly"
    private static let keychainAccount = "api-secrets"

    private static func readKeychainData() -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return nil }
        return result as? Data
    }

    @discardableResult
    private static func writeKeychainData(_ data: Data) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var createQuery = query
            createQuery[kSecValueData as String] = data
            createQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            return SecItemAdd(createQuery as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }

    private func loadDictionary() {
        if let data = try? Data(contentsOf: dictionaryURL),
           let entries = try? JSONDecoder().decode([DictionaryEntry].self, from: data) {
            dictionaryEntries = entries
        } else {
            dictionaryEntries = [
                DictionaryEntry(spoken: "voxly", replacement: "Voxly", isSnippet: false),
                DictionaryEntry(spoken: "swift ui", replacement: "SwiftUI", isSnippet: false)
            ]
        }
    }

    private func persistDictionary() {
        persistJSON(dictionaryEntries, to: dictionaryURL, restrictive: false)
    }

    private func loadHistory() {
        guard let data = try? Data(contentsOf: historyURL),
              let items = try? JSONDecoder().decode([TranscriptRecord].self, from: data) else {
            return
        }
        history = items
    }

    private func persistHistory() {
        persistJSON(history, to: historyURL, restrictive: false)
    }

    private func persistJSON<T: Encodable>(_ payload: T, to destinationURL: URL, restrictive: Bool) {
        guard let data = try? JSONEncoder().encode(payload) else { return }
        if !restrictive {
            try? data.write(to: destinationURL, options: .atomic)
            return
        }

        // Write restricted files (API keys) into a 0600 temp file before replacing destination atomically
        let fm = FileManager.default
        let tempURL = destinationURL.deletingLastPathComponent()
            .appendingPathComponent(".\(destinationURL.lastPathComponent).tmp-\(UUID().uuidString)")
        guard fm.createFile(atPath: tempURL.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            return
        }
        do {
            _ = try fm.replaceItemAt(destinationURL, withItemAt: tempURL)
        } catch {
            try? fm.removeItem(at: tempURL)
        }
    }
}
