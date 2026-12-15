import CryptoKit
import Foundation
@testable import VoxlyCore

func check(_ condition: Bool, _ message: String) {
    if !condition {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

@main
enum SelfTestRunner {
    @MainActor
    static func main() async throws {
        let processor = TextProcessor()

        // 1. Filler & stutter removal
        let raw = "um, I I think we should , uh , ship this today ."
        let cleaned = processor.applyRuleCleanup(raw, removeFillers: true)
        check(cleaned == "I think we should, ship this today.", "Expected cleaned text, got: \(cleaned)")

        // 2. Preserve real words starting with um/uh
        let realWords = "bring an umbrella ahead of the storm"
        let cleanedReal = processor.applyRuleCleanup(realWords, removeFillers: true)
        check(cleanedReal == "Bring an umbrella ahead of the storm", "Got: \(cleanedReal)")

        // 3. Snippets and dictionary replacements
        let settings = AppSettings.shared
        let originalEntries = settings.dictionaryEntries
        let originalCleanup = settings.cleanupMode
        defer {
            settings.dictionaryEntries = originalEntries
            settings.cleanupMode = originalCleanup
        }

        settings.cleanupMode = .rulesOnly
        settings.dictionaryEntries = [
            DictionaryEntry(spoken: "my email", replacement: "pankaj@example.com", isSnippet: true),
            DictionaryEntry(spoken: "voxly app", replacement: "Voxly", isSnippet: false)
        ]

        let snippetOut = await processor.process(rawText: "My email.", targetAppName: "Mail", settings: settings)
        check(snippetOut == "pankaj@example.com", "Snippet failed: \(snippetOut)")

        let dictOut = await processor.process(
            rawText: "I am building voxly app for mac",
            targetAppName: "Notes",
            settings: settings
        )
        check(dictOut == "I am building Voxly for mac", "Dictionary failed: \(dictOut)")

        // 4. WAV header and sample encoding
        let samples: [Float] = [0.0, 0.5, -0.5, 1.0, -1.0]
        let wav = try TranscriptionService.makeWAVData(from: samples, sampleRate: 16000)
        check(wav.count == 44 + samples.count * 2, "WAV size mismatch: \(wav.count)")
        check(String(data: wav.subdata(in: 0..<4), encoding: .ascii) == "RIFF", "Missing RIFF")
        check(String(data: wav.subdata(in: 8..<12), encoding: .ascii) == "WAVE", "Missing WAVE")
        check(String(data: wav.subdata(in: 36..<40), encoding: .ascii) == "data", "Missing data")

        // 5. Sound choices discovery
        let sounds = SoundChoice.availableSounds
        check(sounds.count > 5, "Expected multiple system sounds, got: \(sounds.count)")
        check(sounds.contains(where: { $0.name == "Tink" }), "Missing Tink sound")
        check(sounds.contains(where: { $0.name == "Pop" }), "Missing Pop sound")

        // 6. Frequency analyzer separates low vs high frequencies
        let lowAnalyzer = FrequencyAnalyzer()
        let lowTone = (0..<512).map { i -> Float in
            sin(2.0 * Float.pi * 140.0 * Float(i) / 16000.0) * 0.5
        }
        lowTone.withUnsafeBufferPointer { lowAnalyzer.pushSamples($0) }
        let lowBands = lowAnalyzer.computeBands()
        let lowAvgLow = lowBands[0..<6].reduce(0, +) / 6.0
        let lowAvgHigh = lowBands[18..<24].reduce(0, +) / 6.0
        check(lowAvgLow > lowAvgHigh, "Expected low-frequency tone to light up low bands (\(lowAvgLow) > \(lowAvgHigh))")

        let highAnalyzer = FrequencyAnalyzer()
        let highTone = (0..<512).map { i -> Float in
            sin(2.0 * Float.pi * 4500.0 * Float(i) / 16000.0) * 0.5
        }
        highTone.withUnsafeBufferPointer { highAnalyzer.pushSamples($0) }
        let highBands = highAnalyzer.computeBands()
        let highAvgLow = highBands[0..<6].reduce(0, +) / 6.0
        let highAvgHigh = highBands[18..<24].reduce(0, +) / 6.0
        check(highAvgHigh > highAvgLow, "Expected high-frequency tone to light up high bands (\(highAvgHigh) > \(highAvgLow))")

        // 7. Live delta calculation
        let delta1 = TextInserter.computeDelta(from: "Hello ", to: "Hello world")
        check(delta1 == TextInserter.LiveDelta(deleteCount: 0, appendText: "world"), "Delta append failed: \(delta1)")
        let delta2 = TextInserter.computeDelta(from: "Hello wrld", to: "Hello world")
        check(delta2 == TextInserter.LiveDelta(deleteCount: 3, appendText: "orld"), "Delta replace failed: \(delta2)")

        // 8. Auto-send disabled by default & trailing newlines stripped
        check(AppSettings.shared.autoEnterAfterPaste == false, "autoEnterAfterPaste must default to false")
        let noNewline = await processor.process(rawText: "hello world\n\n", targetAppName: "ChatGPT", settings: settings)
        check(!noNewline.hasSuffix("\n"), "Must not end with newline")

        // 9. Wispr-style spoken newlines, scratch-that, and app-aware hints
        let formatted = processor.applyRuleCleanup("first point new line second point new paragraph closing note", removeFillers: true)
        check(formatted == "First point\nSecond point\n\nClosing note", "Spoken formatting failed: \(formatted)")
        let scratched = processor.applyRuleCleanup("send email to bob scratch that send email to alice", removeFillers: true)
        check(scratched == "Send email to alice", "Scratch-that failed: \(scratched)")
        check(processor.appStyleHint(for: "OpenCode").contains("Developer"), "App hint failed")

        // 10. Devanagari -> Hinglish transliteration (mixed Hindi + English)
        let hinglish1 = TextProcessor.transliterateDevanagariToHinglish("भाई अभी ये ChatGPT prompt सही कर दो")
        check(hinglish1 == "bhai abhi ye ChatGPT prompt sahi kar do", "Hinglish 1 failed: \(hinglish1)")
        let hinglish2 = TextProcessor.transliterateDevanagariToHinglish("मैं आज काम करना चाहता हूँ।")
        check(hinglish2 == "main aaj kaam karna chahta hoon.", "Hinglish 2 failed: \(hinglish2)")

        let prevLang = settings.languageCode
        settings.languageCode = "hinglish"
        defer { settings.languageCode = prevLang }
        let hinglishProcessed = await processor.process(
            rawText: "भाई मुझे समझ नहीं आ रहा है",
            targetAppName: "Claude",
            settings: settings
        )
        check(hinglishProcessed == "Bhai mujhe samajh nahi aa raha hai", "Hinglish process failed: \(hinglishProcessed)")

        let loanwordMixed = TextProcessor.transliterateDevanagariToHinglish("भाई प्लीज चैटजीपीटी कोड फिक्स कर दो")
        check(loanwordMixed == "bhai please ChatGPT code fix kar do", "Loanword Hinglish failed: \(loanwordMixed)")

        // 11. Speech normalization boosts quiet mic recordings cleanly without blowing up silence
        let quietTone = (0..<4800).map { i -> Float in
            sin(2.0 * Float.pi * 300.0 * Float(i) / 16000.0) * 0.03
        }
        let boosted = AudioRecorder.normalizeSpeechAudio(quietTone)
        let boostedPeak = boosted.map { abs($0) }.max() ?? 0
        check(boostedPeak > 0.30 && boostedPeak <= 0.95, "Expected boosted peak ~0.36, got: \(boostedPeak)")

        let silence = [Float](repeating: 0.0001, count: 3200)
        let untouchedSilence = AudioRecorder.normalizeSpeechAudio(silence)
        let silencePeak = untouchedSilence.map { abs($0) }.max() ?? 1
        check(silencePeak < 0.001, "Expected silence untouched, got: \(silencePeak)")

        // 12. Kenney UI audio assets bundled for all distinct UI events & presets
        for event in AppUISoundEvent.allCases {
            check(
                SoundEffectManager.shared.bundledSoundExists(named: event.defaultResourceFileName),
                "Missing bundled Kenney sound for \(event): \(event.defaultResourceFileName)"
            )
        }
        for preset in SoundChoice.kenneyPresets {
            let file = preset.name.replacingOccurrences(of: "kenney:", with: "")
            check(SoundEffectManager.shared.bundledSoundExists(named: file), "Missing Kenney preset: \(file)")
        }

        // 13. Custom UI sound override & reset
        let prevOverrides = settings.uiSoundOverrides
        defer { settings.uiSoundOverrides = prevOverrides }
        settings.setSoundChoice("Pop", for: .buttonTap)
        check(settings.soundChoice(for: .buttonTap) == "Pop", "Override failed")
        settings.resetUISoundChoices()
        check(settings.soundChoice(for: .buttonTap) == AppUISoundEvent.buttonTap.defaultChoice, "Reset failed")

        // 14. Live stream mid-speech typing disabled by default & LLM fidelity guard blocks prompt-answering / truncation
        check(settings.liveStreamInsertion == false, "liveStreamInsertion must remain disabled")

        let promptOrig = "List all type of skills to animate a website or resume"
        let answered = "Skills to animate a website include:\n1. HTML/CSS\n2. JavaScript\n3. GSAP\n4. WebGL"
        check(
            TextProcessor.validatePolishedTranscript(original: promptOrig, candidate: answered) == nil,
            "Fidelity guard failed to block AI answer expansion"
        )
        let truncated = TextProcessor.validatePolishedTranscript(
            original: "And one more thing keep the folder structure clean",
            candidate: "Keep the folder clean"
        )
        check(truncated == nil, "Fidelity guard failed to block truncated opening words")
        let validEdit = TextProcessor.validatePolishedTranscript(
            original: "and one more thing keep the folder structure clean",
            candidate: "And one more thing, keep the folder structure clean."
        )
        check(validEdit == "And one more thing, keep the folder structure clean.", "Valid edit rejected")

        // 15. Audio normalization boosts quiet voice even with a mechanical click transient
        var clickPlusVoice = (0..<6400).map { i -> Float in
            sin(2.0 * Float.pi * 250.0 * Float(i) / 16000.0) * 0.025 + 0.01 // includes DC offset
        }
        clickPlusVoice[500] = 0.78 // simulated single-sample key click
        let cleanedAudio = AudioRecorder.normalizeSpeechAudio(clickPlusVoice)
        var voiceRmsSum: Float = 0
        for s in cleanedAudio.suffix(3200) { voiceRmsSum += s * s }
        let cleanedVoiceRMS = sqrt(voiceRmsSum / 3200.0)
        check(cleanedVoiceRMS > 0.08 && cleanedVoiceRMS < 0.45, "Expected boosted voice RMS, got: \(cleanedVoiceRMS)")

        // 16. Official Large v3 Turbo mapping & strict CoreML bundle integrity check
        check(
            WhisperModelVariant.largeV3Turbo.rawValue == "openai_whisper-large-v3-v20240930",
            "Expected official v20240930 Large v3 Turbo variant, got: \(WhisperModelVariant.largeV3Turbo.rawValue)"
        )

        let tmpModelRoot = FileManager.default.temporaryDirectory.appendingPathComponent("voxly-model-test-\(UUID().uuidString)")
        let mockBundle = tmpModelRoot.appendingPathComponent("openai_whisper-large-v3-v20240930")
        let mockCache = tmpModelRoot.appendingPathComponent("cache")
        defer { try? FileManager.default.removeItem(at: tmpModelRoot) }

        let fm = FileManager.default
        let requiredRelPaths = [
            "config.json",
            "generation_config.json",
            "MelSpectrogram.mlmodelc/coremldata.bin",
            "MelSpectrogram.mlmodelc/model.mil",
            "AudioEncoder.mlmodelc/coremldata.bin",
            "AudioEncoder.mlmodelc/model.mil",
            "AudioEncoder.mlmodelc/weights/weight.bin",
            "TextDecoder.mlmodelc/coremldata.bin",
            "TextDecoder.mlmodelc/model.mil",
            "TextDecoder.mlmodelc/weights/weight.bin"
        ]
        for rel in requiredRelPaths {
            let fileURL = mockBundle.appendingPathComponent(rel)
            try fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("ok".utf8).write(to: fileURL)
        }
        check(
            TranscriptionService.isCompleteModelBundle(at: mockBundle, cacheDownloadDir: mockCache) == true,
            "Complete mock model bundle should pass integrity check"
        )

        // Any .incomplete cache file must reject bundle as incomplete
        let incompleteMarker = mockCache.appendingPathComponent("TextDecoder.mlmodelc/weights/weight.bin.incomplete")
        try fm.createDirectory(at: incompleteMarker.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: incompleteMarker)
        check(
            TranscriptionService.isCompleteModelBundle(at: mockBundle, cacheDownloadDir: mockCache) == false,
            "Bundle with .incomplete marker must fail integrity check"
        )
        try fm.removeItem(at: incompleteMarker)

        // Missing MelSpectrogram.mlmodelc/model.mil must fail integrity check even when AudioEncoder exists
        try fm.removeItem(at: mockBundle.appendingPathComponent("MelSpectrogram.mlmodelc/model.mil"))
        check(
            TranscriptionService.isCompleteModelBundle(at: mockBundle, cacheDownloadDir: mockCache) == false,
            "Bundle missing MelSpectrogram/model.mil must fail integrity check"
        )

        // 17. Urdu/Arabic script detection catches Urdu detections & Hinglish tech loanwords resolve cleanly
        check(
            TranscriptionService.isArabicOrUrduDetection(languageCode: "ur", text: "یہ کیسے کرنا ہے") == true,
            "Expected Urdu language code to trigger Hindi recovery"
        )
        check(
            TranscriptionService.isArabicOrUrduDetection(languageCode: "auto", text: "اور اس کا آسان") == true,
            "Expected Arabic script text to trigger Hindi recovery"
        )
        check(
            TranscriptionService.isArabicOrUrduDetection(languageCode: "en", text: "Hello world") == false,
            "Plain English must not trigger Arabic/Urdu recovery"
        )
        let techHinglish = TextProcessor.transliterateDevanagariToHinglish("डोमेन और सबडोमेन होस्टिंग का आसान तरीका")
        check(
            techHinglish == "domain aur subdomain hosting ka aasan tareeka",
            "Tech Hinglish failed: \(techHinglish)"
        )

        // 18. Semantic version comparison for in-app update checks
        check(AppVersion.isNewerVersion("1.0.1", than: "1.0.0") == true, "1.0.1 should be newer than 1.0.0")
        check(AppVersion.isNewerVersion("1.1.0", than: "1.0.9") == true, "1.1.0 should be newer than 1.0.9")
        check(AppVersion.isNewerVersion("2.0.0", than: "1.9.9") == true, "2.0.0 should be newer than 1.9.9")
        check(AppVersion.isNewerVersion("1.0.0", than: "1.0.0") == false, "Equal version must not be newer")
        check(AppVersion.isNewerVersion("1.0.0", than: "1.2.0") == false, "Older version must not be newer")

        // 19. Analytics setup & telemetry privacy toggle work safely in headless test runs
        Analytics.setup(enabled: false)
        let prevTelemetry = settings.telemetryEnabled
        defer { settings.telemetryEnabled = prevTelemetry }
        settings.telemetryEnabled = false
        check(settings.telemetryEnabled == false, "Telemetry opt-out failed")
        settings.telemetryEnabled = true
        check(settings.telemetryEnabled == true, "Telemetry opt-in failed")

        // 20. Cloud LLM URL validation blocks plaintext remote HTTP and non-HTTP schemes
        check(
            TextProcessor.isAllowedEndpointURL(URL(string: "https://api.groq.com/openai/v1/chat/completions")!) == true,
            "HTTPS endpoint must be allowed"
        )
        check(
            TextProcessor.isAllowedEndpointURL(URL(string: "http://localhost:11434/v1/chat/completions")!) == true,
            "Localhost loopback HTTP endpoint must be allowed"
        )
        check(
            TextProcessor.isAllowedEndpointURL(URL(string: "http://example.com/v1/chat/completions")!) == false,
            "Plaintext remote HTTP endpoint must be rejected"
        )
        check(
            TextProcessor.isAllowedEndpointURL(URL(string: "file:///etc/passwd")!) == false,
            "file:// URL scheme must be rejected"
        )

        // 21. In-app updater SHA-512 / SHA-1 integrity & archive path safety checks
        let sampleBytes = Data("voxly-update-payload".utf8)
        let sha512Str = "sha512-" + Data(SHA512.hash(data: sampleBytes)).base64EncodedString()
        let sha1Hex = Insecure.SHA1.hash(data: sampleBytes).map { String(format: "%02x", $0) }.joined()
        check(
            AppVersion.verifyIntegrity(data: sampleBytes, integrity: sha512Str, shasum: "") == true,
            "SHA-512 integrity check failed"
        )
        check(
            AppVersion.verifyIntegrity(data: Data("tampered".utf8), integrity: sha512Str, shasum: "") == false,
            "Tampered SHA-512 data must fail"
        )
        check(
            AppVersion.verifyIntegrity(data: sampleBytes, integrity: nil, shasum: sha1Hex) == true,
            "SHA-1 fallback integrity check failed"
        )
        check(
            AppVersion.isSafeTarListing("Voxly.app/\nVoxly.app/Contents/MacOS/Voxly\n", allowedRootPrefix: "Voxly.app") == true,
            "Clean Voxly.app tar listing rejected"
        )
        check(
            AppVersion.isSafeTarListing("Voxly.app/\n../evil\n", allowedRootPrefix: "Voxly.app") == false,
            "Path traversal tar entry must be rejected"
        )
        check(
            AppVersion.isSafeTarListing("/Applications/Voxly.app\n", allowedRootPrefix: "Voxly.app") == false,
            "Absolute tar entry must be rejected"
        )

        // 22. Speech chunk splitter finds pause boundaries cleanly & detects active speech vs silence
        let shortTone = [Float](repeating: 0.2, count: 16000 * 3)
        check(
            AudioRecorder.findBestSplitIndex(in: shortTone, minChunkSamples: 16000 * 5, maxChunkSamples: 16000 * 12) == nil,
            "Clips shorter than minChunkSamples must not split early"
        )

        var speechWithPause = [Float]()
        speechWithPause.reserveCapacity(16000 * 8)
        for i in 0..<(16000 * 5 + 3200) {
            speechWithPause.append(sin(2.0 * Float.pi * 240.0 * Float(i) / 16000.0) * 0.25)
        }
        let pauseStart = speechWithPause.count
        speechWithPause.append(contentsOf: [Float](repeating: 0.0, count: 4800)) // 300ms silence
        let pauseEnd = speechWithPause.count
        for i in 0..<(16000 * 2) {
            speechWithPause.append(sin(2.0 * Float.pi * 240.0 * Float(i) / 16000.0) * 0.25)
        }
        let splitIdx = AudioRecorder.findBestSplitIndex(
            in: speechWithPause,
            minChunkSamples: 16000 * 5,
            maxChunkSamples: 16000 * 12
        )
        check(
            splitIdx != nil && splitIdx! >= pauseStart && splitIdx! <= pauseEnd,
            "Expected split index inside silence pause [\(pauseStart)...\(pauseEnd)], got: \(String(describing: splitIdx))"
        )

        check(AudioRecorder.hasActiveSpeech(in: [Float](repeating: 0.0002, count: 3200)) == false, "Silence must report no active speech")
        check(AudioRecorder.hasActiveSpeech(in: [Float](repeating: 0.2, count: 3200)) == false, "Pure DC offset must not count as active speech")
        let activeSine = (0..<3200).map { i -> Float in
            sin(2.0 * Float.pi * 240.0 * Float(i) / 16000.0) * 0.2
        }
        check(AudioRecorder.hasActiveSpeech(in: activeSine) == true, "Active sine wave must report active speech")

        // 23. Fast decoding options avoid multi-temperature retry storms & keep KV prefill cache active
        let fastOpts = TranscriptionService.makeFastDecodingOptions(
            language: nil,
            detectLanguage: true,
            promptTokens: nil
        )
        check(fastOpts.temperatureFallbackCount == 1, "Expected fast temperatureFallbackCount == 1")
        check(fastOpts.usePrefillCache == true, "Expected prefill KV cache enabled when no custom promptTokens")

        // 24. Ed25519 manifest canonical payload & forged signature rejection
        let sampleArtifact = AppVersion.ManifestArtifact(
            filename: "Voxly-macos-arm64.tar.gz",
            url: "https://github.com/pankaj-q/Voxly/releases/download/v1.0.5/Voxly-macos-arm64.tar.gz",
            sha256: String(repeating: "a", count: 64),
            size: 3_800_000
        )
        let forgedManifest = AppVersion.ManifestPayload(
            schemaVersion: 2,
            packageName: "voxly",
            version: "1.0.5",
            buildNumber: "10005",
            tarballSha256: nil,
            keyId: AppVersion.trustedManifestKeyId,
            signature: Data(repeating: 0, count: 64).base64EncodedString(),
            artifacts: ["darwin-arm64": sampleArtifact]
        )
        check(
            AppVersion.verifySignedManifest(forgedManifest, expectedVersion: "1.0.5") == false,
            "Forged Ed25519 manifest signature must be rejected"
        )
        let unpinnedArtifact = AppVersion.ManifestArtifact(
            filename: "Voxly-macos-arm64.tar.gz",
            url: "https://github.com/pankaj-q/Voxly/releases/latest/download/Voxly-macos-arm64.tar.gz",
            sha256: String(repeating: "a", count: 64),
            size: 3_800_000
        )
        let unpinnedManifest = AppVersion.ManifestPayload(
            schemaVersion: 2,
            packageName: "voxly",
            version: "1.0.5",
            buildNumber: "10005",
            tarballSha256: nil,
            keyId: AppVersion.trustedManifestKeyId,
            signature: Data(repeating: 0, count: 64).base64EncodedString(),
            artifacts: ["darwin-arm64": unpinnedArtifact]
        )
        check(
            AppVersion.verifySignedManifest(unpinnedManifest, expectedVersion: "1.0.5") == false,
            "Unpinned manifest download URL must be rejected"
        )

        // 25. Settings backup export/import preserves preferences & excludes API secrets
        let prevGroq = settings.groqAPIKey
        settings.groqAPIKey = "gsk_super_secret_test"
        defer { settings.groqAPIKey = prevGroq }
        let exported = settings.exportSettingsBackupJSON()
        check(exported != nil, "Backup export failed")
        if let exported, let exportedStr = String(data: exported, encoding: .utf8) {
            check(!exportedStr.contains("gsk_super_secret_test"), "Backup export must never include API secrets")
            try settings.importSettingsBackupJSON(exported)
        }

        print("All 26 VoxlySelfTest checks passed!")

        if CommandLine.arguments.contains("--test-hinglish-en") {
            let wavURL = URL(fileURLWithPath: "/tmp/wf_en_test.wav")
            let data = try Data(contentsOf: wavURL)
            let pcmData = data.dropFirst(44)
            var floats: [Float] = []
            floats.reserveCapacity(pcmData.count / 2)
            pcmData.withUnsafeBytes { raw in
                let int16s = raw.bindMemory(to: Int16.self)
                for s in int16s {
                    floats.append(Float(Int16(littleEndian: s)) / Float(Int16.max))
                }
            }
            let service = TranscriptionService()
            let prevModel = settings.whisperModel
            let prevBackend = settings.backend
            settings.backend = .whisperKit
            settings.whisperModel = .baseMulti
            settings.languageCode = "hinglish"
            defer {
                settings.whisperModel = prevModel
                settings.backend = prevBackend
            }
            let rawOut = try await service.transcribe(samples: floats, settings: settings)
            let finalOut = await processor.process(rawText: rawOut, targetAppName: "ChatGPT", settings: settings)
            print("Hinglish-mode English speech -> raw: [\(rawOut)] final: [\(finalOut)]")
        }

        if CommandLine.arguments.contains("--test-ai") {
            print("Apple Intelligence available: \(TextProcessor.isAppleIntelligenceAvailable)")
            let settings = AppSettings.shared
            let prev = settings.cleanupMode
            settings.cleanupMode = .appleIntelligence
            defer { settings.cleanupMode = prev }
            let t0 = Date()
            let out = await processor.process(
                rawText: "um please fix the bug in login actually in signup flow",
                targetAppName: "Claude",
                settings: settings
            )
            print("AI cleanup in \(String(format: "%.2f", Date().timeIntervalSince(t0)))s: [\(out)]")
        }
    }
}
