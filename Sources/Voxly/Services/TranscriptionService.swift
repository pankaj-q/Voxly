import AVFoundation
import Foundation
import Observation
import Speech
import WhisperKit

enum WhisperModelStatus: Equatable {
    case idle
    case downloading(progress: Double)
    case loading
    case ready(variant: WhisperModelVariant)
    case failed(message: String)
}

@MainActor
@Observable
final class TranscriptionService {
    var whisperStatus: WhisperModelStatus = .idle
    private(set) var loadedVariant: WhisperModelVariant?

    private var whisperKit: WhisperKit?
    private var activeLoadTask: Task<WhisperKit, Error>?
    private var activeLoadingVariant: WhisperModelVariant?

    func isModelCachedLocally(_ variant: WhisperModelVariant, modelsDir: URL) -> Bool {
        localModelFolderURL(for: variant, modelsDir: modelsDir) != nil
    }

    private func repoBaseDir(in modelsDir: URL) -> URL {
        modelsDir
            .appendingPathComponent("models", isDirectory: true)
            .appendingPathComponent("argmaxinc", isDirectory: true)
            .appendingPathComponent("whisperkit-coreml", isDirectory: true)
    }

    private func downloadCacheDir(for variantRawValue: String, modelsDir: URL) -> URL {
        repoBaseDir(in: modelsDir)
            .appendingPathComponent(".cache", isDirectory: true)
            .appendingPathComponent("huggingface", isDirectory: true)
            .appendingPathComponent("download", isDirectory: true)
            .appendingPathComponent(variantRawValue, isDirectory: true)
    }

    static func isCompleteModelBundle(at folderURL: URL, cacheDownloadDir: URL? = nil) -> Bool {
        let fm = FileManager.default
        let requiredFiles = [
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

        for relative in requiredFiles {
            let fileURL = folderURL.appendingPathComponent(relative)
            guard fm.fileExists(atPath: fileURL.path) else {
                return false
            }
            if relative.hasSuffix("weight.bin") {
                let attrs = try? fm.attributesOfItem(atPath: fileURL.path)
                let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
                if size <= 0 {
                    return false
                }
            }
        }

        if let cacheDownloadDir, fm.fileExists(atPath: cacheDownloadDir.path),
           let enumerator = fm.enumerator(at: cacheDownloadDir, includingPropertiesForKeys: nil) {
            while let item = enumerator.nextObject() as? URL {
                if item.pathExtension == "incomplete" {
                    return false
                }
            }
        }

        return true
    }

    func localModelFolderURL(for variant: WhisperModelVariant, modelsDir: URL) -> URL? {
        let fm = FileManager.default
        let repoDir = repoBaseDir(in: modelsDir)
        let exactFolder = repoDir.appendingPathComponent(variant.rawValue, isDirectory: true)
        guard fm.fileExists(atPath: exactFolder.path) else {
            return nil
        }
        let cacheDir = downloadCacheDir(for: variant.rawValue, modelsDir: modelsDir)
        guard Self.isCompleteModelBundle(at: exactFolder, cacheDownloadDir: cacheDir) else {
            return nil
        }
        return exactFolder
    }

    func prepareWhisperModel(_ variant: WhisperModelVariant, modelsDir: URL) {
        if loadedVariant == variant, whisperKit != nil, case .ready = whisperStatus {
            return
        }
        Task { [weak self] in
            guard let self else { return }
            _ = try? await self.ensureWhisperLoaded(variant: variant, modelsDir: modelsDir)
        }
    }

    func deleteCachedModel(_ variant: WhisperModelVariant, modelsDir: URL) {
        if activeLoadingVariant == variant {
            activeLoadTask?.cancel()
            activeLoadTask = nil
            activeLoadingVariant = nil
        }
        if loadedVariant == variant {
            whisperKit = nil
            loadedVariant = nil
            whisperStatus = .idle
        }
        purgeModelFiles(variantRawValue: variant.rawValue, modelsDir: modelsDir)
    }

    private func purgeModelFiles(variantRawValue: String, modelsDir: URL) {
        let fm = FileManager.default
        let folder = repoBaseDir(in: modelsDir).appendingPathComponent(variantRawValue, isDirectory: true)
        let cacheDir = downloadCacheDir(for: variantRawValue, modelsDir: modelsDir)
        try? fm.removeItem(at: folder)
        try? fm.removeItem(at: cacheDir)
    }

    func transcribe(
        samples rawSamples: [Float],
        settings: AppSettings
    ) async throws -> String {
        guard rawSamples.count > 1600 else {
            return ""
        }
        let samples = AudioRecorder.normalizeSpeechAudio(rawSamples)
        guard samples.count > 1600 else {
            return ""
        }

        switch settings.backend {
        case .whisperKit:
            let kit = try await ensureWhisperLoaded(
                variant: settings.whisperModel,
                modelsDir: settings.modelsDirectoryURL
            )
            return try await transcribeWithWhisperKit(kit: kit, samples: samples, settings: settings)

        case .appleSpeech:
            return try await transcribeWithAppleSpeech(samples: samples, languageCode: settings.languageCode)

        case .groq:
            let key = settings.groqAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else {
                throw NSError(
                    domain: "Voxly.Transcription",
                    code: -2,
                    userInfo: [NSLocalizedDescriptionKey: "Groq API key is missing. Add it in Settings → Engine."]
                )
            }
            let wavData = try Self.makeWAVData(from: samples)
            let apiLanguage: String?
            switch settings.languageCode {
            case "auto", "hinglish": apiLanguage = nil
            default: apiLanguage = settings.languageCode
            }
            return try await transcribeWithOpenAICompatibleAPI(
                wavData: wavData,
                endpoint: URL(string: "https://api.groq.com/openai/v1/audio/transcriptions")!,
                apiKey: key,
                model: "whisper-large-v3-turbo",
                language: apiLanguage
            )

        case .openAI:
            let key = settings.openAIAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else {
                throw NSError(
                    domain: "Voxly.Transcription",
                    code: -3,
                    userInfo: [NSLocalizedDescriptionKey: "OpenAI API key is missing. Add it in Settings → Engine."]
                )
            }
            let wavData = try Self.makeWAVData(from: samples)
            let apiLanguage: String?
            switch settings.languageCode {
            case "auto", "hinglish": apiLanguage = nil
            default: apiLanguage = settings.languageCode
            }
            return try await transcribeWithOpenAICompatibleAPI(
                wavData: wavData,
                endpoint: URL(string: "https://api.openai.com/v1/audio/transcriptions")!,
                apiKey: key,
                model: "gpt-4o-mini-transcribe",
                language: apiLanguage
            )
        }
    }

    // MARK: - WhisperKit Loader (Serialized & GPU-accelerated)

    private func ensureWhisperLoaded(variant: WhisperModelVariant, modelsDir: URL) async throws -> WhisperKit {
        if loadedVariant == variant, let existing = whisperKit {
            whisperStatus = .ready(variant: variant)
            return existing
        }

        if let activeTask = activeLoadTask, activeLoadingVariant == variant {
            return try await activeTask.value
        }

        activeLoadTask?.cancel()
        activeLoadingVariant = variant

        let task = Task<WhisperKit, Error> { [weak self] in
            guard let self else {
                throw CancellationError()
            }
            return try await self.loadOrDownloadWhisper(variant: variant, modelsDir: modelsDir)
        }
        activeLoadTask = task

        do {
            let kit = try await task.value
            if activeLoadingVariant == variant {
                activeLoadTask = nil
                activeLoadingVariant = nil
            }
            return kit
        } catch {
            if activeLoadingVariant == variant {
                activeLoadTask = nil
                activeLoadingVariant = nil
            }
            if !(error is CancellationError) {
                whisperStatus = .failed(message: error.localizedDescription)
            }
            throw error
        }
    }

    private func loadOrDownloadWhisper(variant: WhisperModelVariant, modelsDir: URL) async throws -> WhisperKit {
        // Purge legacy partial/incorrect openai_whisper-large-v3_turbo folder if left over from an earlier version
        if variant == .largeV3Turbo {
            let legacyFolder = repoBaseDir(in: modelsDir).appendingPathComponent("openai_whisper-large-v3_turbo", isDirectory: true)
            let legacyCache = downloadCacheDir(for: "openai_whisper-large-v3_turbo", modelsDir: modelsDir)
            if FileManager.default.fileExists(atPath: legacyFolder.path) || FileManager.default.fileExists(atPath: legacyCache.path) {
                purgeModelFiles(variantRawValue: "openai_whisper-large-v3_turbo", modelsDir: modelsDir)
            }
        }

        // Use cpuAndGPU compute units so macOS does not stall for minutes compiling ANE graphs
        let compute = ModelComputeOptions(
            melCompute: .cpuAndGPU,
            audioEncoderCompute: .cpuAndGPU,
            textDecoderCompute: .cpuAndGPU,
            prefillCompute: .cpuAndGPU
        )

        var didPurgeAndRetry = false
        while true {
            try Task.checkCancellation()

            let folderURL: URL
            if let existing = localModelFolderURL(for: variant, modelsDir: modelsDir) {
                folderURL = existing
            } else {
                whisperStatus = .downloading(progress: 0.0)
                let downloadedFolder = try await WhisperKit.download(
                    variant: variant.rawValue,
                    downloadBase: modelsDir,
                    from: "argmaxinc/whisperkit-coreml"
                ) { [weak self] progress in
                    Task { @MainActor [weak self] in
                        self?.whisperStatus = .downloading(progress: progress.fractionCompleted)
                    }
                }
                let cacheDir = downloadCacheDir(for: variant.rawValue, modelsDir: modelsDir)
                if !Self.isCompleteModelBundle(at: downloadedFolder, cacheDownloadDir: cacheDir) {
                    if !didPurgeAndRetry {
                        didPurgeAndRetry = true
                        purgeModelFiles(variantRawValue: variant.rawValue, modelsDir: modelsDir)
                        continue
                    }
                    throw NSError(
                        domain: "Voxly.Model",
                        code: -10,
                        userInfo: [NSLocalizedDescriptionKey: "Downloaded \(variant.shortLabel) model files were incomplete. Please retry Download."]
                    )
                }
                folderURL = downloadedFolder
            }

            try Task.checkCancellation()
            whisperStatus = .loading

            let config = WhisperKitConfig(
                modelFolder: folderURL.path,
                tokenizerFolder: modelsDir,
                computeOptions: compute,
                verbose: false,
                logLevel: .error,
                prewarm: false,
                load: true,
                download: false
            )

            do {
                let kit = try await WhisperKit(config)
                try Task.checkCancellation()

                self.whisperKit = kit
                self.loadedVariant = variant
                self.whisperStatus = .ready(variant: variant)
                return kit
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Auto-heal corrupted or partially written .mlmodelc bundles once by re-downloading cleanly
                if !didPurgeAndRetry {
                    didPurgeAndRetry = true
                    purgeModelFiles(variantRawValue: variant.rawValue, modelsDir: modelsDir)
                    continue
                }
                throw error
            }
        }
    }

    private func transcribeWithWhisperKit(
        kit: WhisperKit,
        samples: [Float],
        settings: AppSettings
    ) async throws -> String {
        let isAutoOrHinglish = (settings.languageCode == "auto" || settings.languageCode == "hinglish")
        let explicitLanguage: String?
        let shouldDetectLanguage: Bool

        if settings.whisperModel.isMultilingual {
            if isAutoOrHinglish {
                explicitLanguage = nil
                shouldDetectLanguage = true
            } else {
                explicitLanguage = settings.languageCode
                shouldDetectLanguage = false
            }
        } else {
            explicitLanguage = "en"
            shouldDetectLanguage = false
        }

        let explicitPromptTokens = shouldDetectLanguage ? nil : buildPromptTokens(kit: kit, settings: settings)
        let primaryOptions = makeDecodingOptions(
            language: explicitLanguage,
            detectLanguage: shouldDetectLanguage,
            promptTokens: explicitPromptTokens
        )

        var bestResults = try await kit.transcribe(audioArray: samples, decodeOptions: primaryOptions)
        var bestText = extractVerifiedText(bestResults)
        let detectedLang = bestResults.first?.language ?? ""

        // Guard against misdetected languages on short or Indian-accented speech when using auto/hinglish
        if settings.whisperModel.isMultilingual && shouldDetectLanguage {
            let bestLogProb = meanLogProb(bestResults)

            if settings.languageCode == "hinglish" {
                // Hinglish only permits English ("en") or Hindi ("hi")
                let needsRecovery = (detectedLang != "en" && detectedLang != "hi")
                    || Self.containsArabicScript(bestText)
                    || bestText.isEmpty
                    || bestLogProb < -0.60

                if needsRecovery {
                    let enResults = try await kit.transcribe(
                        audioArray: samples,
                        decodeOptions: makeDecodingOptions(
                            language: "en",
                            detectLanguage: false,
                            promptTokens: buildPromptTokens(kit: kit, settings: settings)
                        )
                    )
                    let enText = extractVerifiedText(enResults)
                    let enScore = meanLogProb(enResults)

                    var chosenResults = enResults
                    var chosenText = enText
                    var chosenScore = enScore

                    let checkHindi = Self.containsArabicScript(bestText)
                        || ["hi", "ur", "mr", "ne", "pa", "ar"].contains(detectedLang)
                        || detectedLang != "en"
                    if checkHindi {
                        let hiResults = try await kit.transcribe(
                            audioArray: samples,
                            decodeOptions: makeDecodingOptions(
                                language: "hi",
                                detectLanguage: false,
                                promptTokens: buildPromptTokens(kit: kit, settings: settings)
                            )
                        )
                        let hiText = extractVerifiedText(hiResults)
                        let hiScore = meanLogProb(hiResults)
                        if !hiText.isEmpty && !Self.containsArabicScript(hiText) &&
                            (chosenText.isEmpty || hiScore > chosenScore + 0.05) {
                            chosenResults = hiResults
                            chosenText = hiText
                            chosenScore = hiScore
                        }
                    }

                    if !chosenText.isEmpty &&
                        (detectedLang != "en" && detectedLang != "hi" || Self.containsArabicScript(bestText) || bestText.isEmpty || chosenScore > bestLogProb + 0.10) {
                        bestResults = chosenResults
                        bestText = chosenText
                    }
                }
            } else if settings.languageCode == "auto" {
                // Common short/accented English false-positive languages in Whisper
                let falsePositiveLangs: Set<String> = [
                    "nl", "cy", "nn", "la", "mi", "haw", "jw", "su", "yo", "sn", "so", "tg", "af", "fy", "lb", "br", "gd", "mt"
                ]
                let isShortClip = samples.count < 16_000 * 4
                let suspiciousLang = falsePositiveLangs.contains(detectedLang) || (isShortClip && bestLogProb < -0.55)
                if suspiciousLang && detectedLang != "en" {
                    let enResults = try await kit.transcribe(
                        audioArray: samples,
                        decodeOptions: makeDecodingOptions(
                            language: "en",
                            detectLanguage: false,
                            promptTokens: buildPromptTokens(kit: kit, settings: settings)
                        )
                    )
                    let enText = extractVerifiedText(enResults)
                    let enScore = meanLogProb(enResults)
                    if !enText.isEmpty && (falsePositiveLangs.contains(detectedLang) || enScore >= bestLogProb - 0.08) {
                        bestResults = enResults
                        bestText = enText
                    }
                }
            }
        }

        return stripWhisperArtifacts(bestText, results: bestResults)
    }

    private func makeDecodingOptions(
        language: String?,
        detectLanguage: Bool,
        promptTokens: [Int]?
    ) -> DecodingOptions {
        DecodingOptions(
            verbose: false,
            task: .transcribe,
            language: language,
            temperature: 0.0,
            temperatureIncrementOnFallback: 0.2,
            temperatureFallbackCount: 3,
            usePrefillPrompt: true,
            usePrefillCache: promptTokens == nil && !detectLanguage,
            detectLanguage: detectLanguage,
            skipSpecialTokens: true,
            withoutTimestamps: true,
            promptTokens: promptTokens,
            suppressBlank: true,
            compressionRatioThreshold: 2.2,
            logProbThreshold: -1.0,
            firstTokenLogProbThreshold: -1.5,
            noSpeechThreshold: 0.6
        )
    }

    private func buildPromptTokens(kit: WhisperKit, settings: AppSettings) -> [Int]? {
        guard let tokenizer = kit.tokenizer else { return nil }
        let terms = settings.dictionaryEntries
            .filter { !$0.isSnippet }
            .map { $0.replacement.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !terms.isEmpty else { return nil }
        let hint = Array(Set(terms)).prefix(16).joined(separator: ", ")
        let encoded = tokenizer.encode(text: " " + hint)
        return encoded.isEmpty ? nil : encoded
    }

    private func extractVerifiedText(_ results: [TranscriptionResult]) -> String {
        let validTexts = results.flatMap { result -> [String] in
            if result.segments.isEmpty {
                return [result.text]
            }
            return result.segments.compactMap { seg in
                // Drop Whisper phantom segments produced over background noise / silence
                if seg.noSpeechProb > 0.72 && seg.avgLogprob < -0.85 {
                    return nil
                }
                return seg.text
            }
        }
        return validTexts
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func meanLogProb(_ results: [TranscriptionResult]) -> Float {
        let segs = results.flatMap(\.segments)
        guard !segs.isEmpty else { return -1.0 }
        let sum = segs.reduce(Float(0)) { $0 + $1.avgLogprob }
        return sum / Float(segs.count)
    }

    private func stripWhisperArtifacts(_ text: String, results: [TranscriptionResult] = []) -> String {
        let patterns = [
            "\\[BLANK_AUDIO\\]",
            "\\[INAUDIBLE\\]",
            "\\[MUSIC\\]",
            "\\(music\\)",
            "\\(silence\\)",
            "\\[silence\\]",
            "\\[Sound\\]",
            "\\(clicking\\)",
            "\\[Pause\\]"
        ]
        var cleaned = text
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let range = NSRange(cleaned.startIndex..., in: cleaned)
                cleaned = regex.stringByReplacingMatches(in: cleaned, range: range, withTemplate: "")
            }
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)

        // Filter out classic Whisper empty-audio phantom hallucinations only when segments indicate high no-speech probability
        let segs = results.flatMap(\.segments)
        if !segs.isEmpty {
            let avgNoSpeech = segs.reduce(Float(0)) { $0 + $1.noSpeechProb } / Float(segs.count)
            let normalized = cleaned.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines))
            let phantoms: Set<String> = ["thank you", "thanks for watching", "you", "bye", "mbc", "amara org", "subtitles by"]
            if avgNoSpeech > 0.55 && phantoms.contains(normalized) {
                return ""
            }
        }
        return cleaned
    }

    private static func containsArabicScript(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) }
    }

    // MARK: - Apple Speech Fallback

    private func transcribeWithAppleSpeech(samples: [Float], languageCode: String) async throws -> String {
        let status = SFSpeechRecognizer.authorizationStatus()
        if status != .authorized {
            let granted = await PermissionManager.shared.requestSpeechRecognition()
            guard granted else {
                throw NSError(
                    domain: "Voxly.AppleSpeech",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "Speech Recognition permission is required for Apple Speech."]
                )
            }
        }

        let locale: Locale
        switch languageCode {
        case "auto": locale = Locale.current
        case "hinglish": locale = Locale(identifier: "hi-IN")
        default: locale = Locale(identifier: languageCode)
        }
        guard let recognizer = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer() else {
            throw NSError(
                domain: "Voxly.AppleSpeech",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey: "Apple Speech recognizer is unavailable for this locale."]
            )
        }

        let wavData = try Self.makeWAVData(from: samples)
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("wf-\(UUID().uuidString).wav")
        try wavData.write(to: tempURL)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let request = SFSpeechURLRecognitionRequest(url: tempURL)
        request.shouldReportPartialResults = false
        request.addsPunctuation = true

        return try await withCheckedThrowingContinuation { continuation in
            var didResume = false
            recognizer.recognitionTask(with: request) { result, error in
                if didResume { return }
                if let error {
                    didResume = true
                    continuation.resume(throwing: error)
                    return
                }
                if let result, result.isFinal {
                    didResume = true
                    continuation.resume(returning: result.bestTranscription.formattedString)
                }
            }
        }
    }

    // MARK: - Cloud Whisper API

    private func transcribeWithOpenAICompatibleAPI(
        wavData: Data,
        endpoint: URL,
        apiKey: String,
        model: String,
        language: String?
    ) async throws -> String {
        let boundary = "Boundary-\(UUID().uuidString)"
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 30

        var body = Data()
        func appendField(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(value)\r\n".data(using: .utf8)!)
        }

        appendField("model", model)
        if let language, !language.isEmpty {
            appendField("language", language)
        }

        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: audio/wav\r\n\r\n".data(using: .utf8)!)
        body.append(wavData)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)

        request.httpBody = body

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        guard (200..<300).contains(http.statusCode) else {
            let msg = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
            throw NSError(
                domain: "Voxly.CloudAPI",
                code: http.statusCode,
                userInfo: [NSLocalizedDescriptionKey: "API error (\(http.statusCode)): \(msg)"]
            )
        }

        struct WhisperResponse: Decodable {
            let text: String
        }
        let decoded = try JSONDecoder().decode(WhisperResponse.self, from: data)
        return decoded.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - In-Memory WAV Encoder (16kHz Mono 16-bit PCM)

    static func makeWAVData(from samples: [Float], sampleRate: Int = 16000) throws -> Data {
        let numChannels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate = UInt32(sampleRate) * UInt32(numChannels) * UInt32(bitsPerSample / 8)
        let blockAlign = numChannels * (bitsPerSample / 8)
        let dataSize = UInt32(samples.count * 2)
        let chunkSize = 36 + dataSize

        var data = Data(capacity: Int(44 + dataSize))
        data.append("RIFF".data(using: .ascii)!)
        data.append(contentsOf: withUnsafeBytes(of: chunkSize.littleEndian) { Array($0) })
        data.append("WAVE".data(using: .ascii)!)
        data.append("fmt ".data(using: .ascii)!)
        data.append(contentsOf: withUnsafeBytes(of: UInt32(16).littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: UInt16(1).littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: numChannels.littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: UInt32(sampleRate).littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: byteRate.littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: blockAlign.littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: bitsPerSample.littleEndian) { Array($0) })
        data.append("data".data(using: .ascii)!)
        data.append(contentsOf: withUnsafeBytes(of: dataSize.littleEndian) { Array($0) })

        for sample in samples {
            let clamped = max(-1.0, min(1.0, sample))
            let int16 = Int16(clamped * Float(Int16.max))
            data.append(contentsOf: withUnsafeBytes(of: int16.littleEndian) { Array($0) })
        }
        return data
    }
}
