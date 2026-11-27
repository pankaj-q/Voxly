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

    func localModelFolderURL(for variant: WhisperModelVariant, modelsDir: URL) -> URL? {
        let fm = FileManager.default
        let repoDir = modelsDir
            .appendingPathComponent("models", isDirectory: true)
            .appendingPathComponent("argmaxinc", isDirectory: true)
            .appendingPathComponent("whisperkit-coreml", isDirectory: true)
        guard let contents = try? fm.contentsOfDirectory(at: repoDir, includingPropertiesForKeys: nil) else {
            return nil
        }
        return contents.first { url in
            let name = url.lastPathComponent
            // Match exact variant folder or prefixed folder without matching "-small.en" when asking for "-small"
            let matchesName = name == variant.rawValue || name.hasSuffix("/\(variant.rawValue)")
            let matchesPrefix = !variant.rawValue.hasSuffix(".en")
                ? (name.contains(variant.rawValue) && !name.contains(".en"))
                : name.contains(variant.rawValue)
            let hasEncoder = fm.fileExists(atPath: url.appendingPathComponent("AudioEncoder.mlmodelc").path)
            return (matchesName || matchesPrefix) && hasEncoder
        }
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
        if let folder = localModelFolderURL(for: variant, modelsDir: modelsDir) {
            try? FileManager.default.removeItem(at: folder)
        }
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

            let isAutoOrHinglish = (settings.languageCode == "auto" || settings.languageCode == "hinglish")
            let language: String?
            let shouldDetectLanguage: Bool
            if settings.whisperModel.isMultilingual {
                if isAutoOrHinglish {
                    language = nil
                    shouldDetectLanguage = true
                } else {
                    language = settings.languageCode
                    shouldDetectLanguage = false
                }
            } else {
                language = "en"
                shouldDetectLanguage = false
            }

            let options = DecodingOptions(
                verbose: false,
                task: .transcribe,
                language: language,
                temperature: 0.0,
                usePrefillPrompt: true,
                usePrefillCache: true,
                detectLanguage: shouldDetectLanguage,
                skipSpecialTokens: true,
                withoutTimestamps: true,
                suppressBlank: true
            )

            var results = try await kit.transcribe(audioArray: samples, decodeOptions: options)
            var joined = results
                .map(\.text)
                .joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            // If Hinglish mode detected Urdu/Arabic script for spoken Hindi, re-decode forced as Hindi
            if settings.languageCode == "hinglish",
               settings.whisperModel.isMultilingual,
               (results.first?.language == "ur" || Self.containsArabicScript(joined)) {
                let hiOptions = DecodingOptions(
                    verbose: false,
                    task: .transcribe,
                    language: "hi",
                    temperature: 0.0,
                    usePrefillPrompt: true,
                    usePrefillCache: true,
                    detectLanguage: false,
                    skipSpecialTokens: true,
                    withoutTimestamps: true,
                    suppressBlank: true
                )
                results = try await kit.transcribe(audioArray: samples, decodeOptions: hiOptions)
                joined = results
                    .map(\.text)
                    .joined(separator: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }

            return stripWhisperArtifacts(joined)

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
        let folderURL: URL
        if let existing = localModelFolderURL(for: variant, modelsDir: modelsDir) {
            folderURL = existing
        } else {
            whisperStatus = .downloading(progress: 0.0)
            folderURL = try await WhisperKit.download(
                variant: variant.rawValue,
                downloadBase: modelsDir,
                from: "argmaxinc/whisperkit-coreml"
            ) { [weak self] progress in
                Task { @MainActor [weak self] in
                    self?.whisperStatus = .downloading(progress: progress.fractionCompleted)
                }
            }
        }

        try Task.checkCancellation()
        whisperStatus = .loading

        // Use cpuAndGPU compute units so macOS does not stall for minutes compiling ANE graphs
        let compute = ModelComputeOptions(
            melCompute: .cpuAndGPU,
            audioEncoderCompute: .cpuAndGPU,
            textDecoderCompute: .cpuAndGPU,
            prefillCompute: .cpuAndGPU
        )

        let config = WhisperKitConfig(
            modelFolder: folderURL.path,
            computeOptions: compute,
            verbose: false,
            logLevel: .error,
            prewarm: false,
            load: true,
            download: false
        )
        let kit = try await WhisperKit(config)
        try Task.checkCancellation()

        self.whisperKit = kit
        self.loadedVariant = variant
        self.whisperStatus = .ready(variant: variant)
        return kit
    }

    private func stripWhisperArtifacts(_ text: String) -> String {
        let patterns = [
            "\\[BLANK_AUDIO\\]",
            "\\[INAUDIBLE\\]",
            "\\[MUSIC\\]",
            "\\(music\\)",
            "\\(silence\\)",
            "\\[silence\\]",
            "\\[Sound\\]",
            "\\(clicking\\)"
        ]
        var cleaned = text
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let range = NSRange(cleaned.startIndex..., in: cleaned)
                cleaned = regex.stringByReplacingMatches(in: cleaned, range: range, withTemplate: "")
            }
        }
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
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
