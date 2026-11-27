import Foundation
@testable import WhisperFlowCore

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
            DictionaryEntry(spoken: "whisper flow", replacement: "WhisperFlow", isSnippet: false)
        ]

        let snippetOut = await processor.process(rawText: "My email.", targetAppName: "Mail", settings: settings)
        check(snippetOut == "pankaj@example.com", "Snippet failed: \(snippetOut)")

        let dictOut = await processor.process(
            rawText: "I am building whisper flow for mac",
            targetAppName: "Notes",
            settings: settings
        )
        check(dictOut == "I am building WhisperFlow for mac", "Dictionary failed: \(dictOut)")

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

        print("All 5 WhisperFlowSelfTest checks passed!")

        if CommandLine.arguments.contains("--test-whisper") {
            let wavURL = URL(fileURLWithPath: "/tmp/wf_test_speech.wav")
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
            let settings = AppSettings.shared
            let prevBackend = settings.backend
            let prevModel = settings.whisperModel
            settings.backend = .whisperKit
            settings.whisperModel = .smallEn
            defer {
                settings.backend = prevBackend
                settings.whisperModel = prevModel
            }
            let t0 = Date()
            let text1 = try await service.transcribe(samples: floats, settings: settings)
            let dt1 = Date().timeIntervalSince(t0)
            print("WhisperKit call 1 in \(String(format: "%.2f", dt1))s: [\(text1)]")
            let t1 = Date()
            let text2 = try await service.transcribe(samples: floats, settings: settings)
            let dt2 = Date().timeIntervalSince(t1)
            print("WhisperKit call 2 in \(String(format: "%.2f", dt2))s: [\(text2)]")
        }
    }
}
