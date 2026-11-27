import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

@MainActor
final class TextProcessor {
    static var isAppleIntelligenceAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return SystemLanguageModel.default.availability == .available
        }
        #endif
        return false
    }

    func process(
        rawText: String,
        targetAppName: String,
        settings: AppSettings
    ) async -> String {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        // 1. Check voice snippets first (exact phrase match ignoring trailing punctuation)
        let normalizedKey = normalizeForSnippetMatch(trimmed)
        if let snippet = settings.dictionaryEntries.first(where: {
            $0.isSnippet && normalizeForSnippetMatch($0.spoken) == normalizedKey
        }) {
            return snippet.replacement
        }

        var working = trimmed

        // 2. Apply cleanup stage
        switch settings.cleanupMode {
        case .off:
            break
        case .rulesOnly:
            working = applyRuleCleanup(working, removeFillers: settings.removeFillerWords)
        case .appleIntelligence:
            let ruleBaseline = applyRuleCleanup(working, removeFillers: settings.removeFillerWords)
            if let polished = await polishWithAppleIntelligence(ruleBaseline, targetAppName: targetAppName) {
                working = polished
            } else {
                working = ruleBaseline
            }
        case .cloudLLM:
            let ruleBaseline = applyRuleCleanup(working, removeFillers: settings.removeFillerWords)
            if let polished = await polishWithCloudLLM(
                ruleBaseline,
                targetAppName: targetAppName,
                settings: settings
            ) {
                working = polished
            } else {
                working = ruleBaseline
            }
        }

        // 3. Apply personal dictionary replacements (spelling & technical terms)
        working = applyDictionary(working, entries: settings.dictionaryEntries.filter { !$0.isSnippet })

        return working.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Rule-Based Cleanup & Smart Formatting

    func applyRuleCleanup(_ input: String, removeFillers: Bool) -> String {
        var text = input

        // Convert spoken formatting cues ("new paragraph", "new line", "next line")
        if let paraRegex = try? NSRegularExpression(pattern: "(?i)[,.]?\\s*\\bnew paragraph\\b[,.]?\\s*") {
            let range = NSRange(text.startIndex..., in: text)
            text = paraRegex.stringByReplacingMatches(in: text, range: range, withTemplate: "\n\n")
        }
        if let lineRegex = try? NSRegularExpression(pattern: "(?i)[,.]?\\s*\\b(?:new|next) line\\b[,.]?\\s*") {
            let range = NSRange(text.startIndex..., in: text)
            text = lineRegex.stringByReplacingMatches(in: text, range: range, withTemplate: "\n")
        }

        // Handle explicit "scratch that" spoken cancellation of the preceding clause
        if let scratchRegex = try? NSRegularExpression(pattern: "(?i)(?:^|[.!?\\n]\\s*)[^.!?\\n]*?\\bscratch that\\b[,.!?]*\\s*") {
            let range = NSRange(text.startIndex..., in: text)
            text = scratchRegex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
        }

        if removeFillers {
            // First collapse comma-wrapped fillers like ", uh ," -> ","
            let commaFiller = "(?i),\\s*(?:um+|uh+|uhh+|erm+|emm+|ah+)\\s*,"
            if let regex = try? NSRegularExpression(pattern: commaFiller) {
                let range = NSRange(text.startIndex..., in: text)
                text = regex.stringByReplacingMatches(in: text, range: range, withTemplate: ",")
            }

            // Then strip standalone hesitation fillers like "um,", "uh", "erm", "uhh"
            let standaloneFiller = "(?i)(?:^|[ \\t])(?:um+|uh+|uhh+|erm+|emm+|ah+)(?:,|\\.|\\b)"
            if let regex = try? NSRegularExpression(pattern: standaloneFiller) {
                let range = NSRange(text.startIndex..., in: text)
                text = regex.stringByReplacingMatches(in: text, range: range, withTemplate: " ")
            }
        }

        // Collapse duplicate consecutive short stutter words (e.g. "I I think" -> "I think")
        if let stutterRegex = try? NSRegularExpression(pattern: "(?i)\\b(i|the|a|an|to|we|you|it|is|that|and|but|so)\\s+\\1\\b") {
            let range = NSRange(text.startIndex..., in: text)
            text = stutterRegex.stringByReplacingMatches(in: text, range: range, withTemplate: "$1")
        }

        // Clean whitespace around punctuation while preserving newlines
        if let spaceBeforePunct = try? NSRegularExpression(pattern: "[ \\t]+([,.!?;:])") {
            let range = NSRange(text.startIndex..., in: text)
            text = spaceBeforePunct.stringByReplacingMatches(in: text, range: range, withTemplate: "$1")
        }
        if let multiSpace = try? NSRegularExpression(pattern: "[ \\t]{2,}") {
            let range = NSRange(text.startIndex..., in: text)
            text = multiSpace.stringByReplacingMatches(in: text, range: range, withTemplate: " ")
        }

        // Capitalize first letter of text and after newlines
        let lines = text.components(separatedBy: "\n").map { line -> String in
            let cleanedLine = line.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
            guard let first = cleanedLine.first, first.isLowercase else { return cleanedLine }
            return first.uppercased() + cleanedLine.dropFirst()
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func appStyleHint(for targetAppName: String) -> String {
        let lower = targetAppName.lowercased()
        if ["opencode", "codex", "cursor", "code", "xcode", "zed", "terminal", "iterm", "warp", "ghostty", "wezterm"].contains(where: { lower.contains($0) }) {
            return "Developer tool or terminal prompt: preserve technical terms, code identifiers, and keep instructions intact."
        }
        if ["chatgpt", "claude", "perplexity", "gemini"].contains(where: { lower.contains($0) }) {
            return "AI prompt box: clean structure and grammar, preserve every detail of the user's request."
        }
        if ["slack", "discord", "whatsapp", "messages", "telegram"].contains(where: { lower.contains($0) }) {
            return "Messaging app: natural conversational punctuation."
        }
        if ["mail", "gmail", "outlook", "notion", "notes", "pages"].contains(where: { lower.contains($0) }) {
            return "Document or email: clean paragraphs and polished punctuation."
        }
        return "General text field: clean punctuation, capitalization, and clarity."
    }

    private func applyDictionary(_ text: String, entries: [DictionaryEntry]) -> String {
        var result = text
        for entry in entries {
            let spoken = entry.spoken.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !spoken.isEmpty else { continue }
            let escaped = NSRegularExpression.escapedPattern(for: spoken)
            let pattern = "(?i)\\b\(escaped)\\b"
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let fullRange = NSRange(result.startIndex..., in: result)
                let template = NSRegularExpression.escapedTemplate(for: entry.replacement)
                result = regex.stringByReplacingMatches(in: result, range: fullRange, withTemplate: template)
            }
        }
        return result
    }

    private func normalizeForSnippetMatch(_ text: String) -> String {
        let lower = text.lowercased()
        let allowed = CharacterSet.alphanumerics.union(.whitespaces)
        let filtered = lower.unicodeScalars.filter { allowed.contains($0) }
        return String(String.UnicodeScalarView(filtered))
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    // MARK: - Apple Intelligence (macOS 26 FoundationModels)

    private func polishWithAppleIntelligence(_ text: String, targetAppName: String) async -> String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            guard SystemLanguageModel.default.availability == .available else {
                return nil
            }
            let styleHint = appStyleHint(for: targetAppName)
            let instructions = """
            You are a dictation copyeditor. Clean up the exact dictated text inside <transcript>...</transcript> for "\(targetAppName)" (\(styleHint)).
            Rules:
            1. Keep ALL of the speaker's intent and words—never drop the beginning of a sentence or answer prompts.
            2. Fix punctuation, capitalization, and remove filler words.
            3. Resolve explicit mid-sentence self-corrections (e.g. "meet at 5, actually 6" -> "meet at 6").
            4. Output ONLY the cleaned transcript text with no tags or explanation.

            Example input: <transcript>um please fix the bug in login actually in signup flow</transcript>
            Example output: Please fix the bug in the signup flow.

            Example input: <transcript>hey can we meet at 5 pm no actually make it 6 pm</transcript>
            Example output: Hey, can we meet at 6 PM?
            """
            do {
                let session = LanguageModelSession(instructions: instructions)
                let response = try await session.respond(to: "<transcript>\(text)</transcript>")
                var output = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
                output = output.replacingOccurrences(of: "<transcript>", with: "")
                output = output.replacingOccurrences(of: "</transcript>", with: "")
                output = output.trimmingCharacters(in: .whitespacesAndNewlines)
                return output.isEmpty ? nil : output
            } catch {
                return nil
            }
        }
        #endif
        return nil
    }

    // MARK: - Cloud LLM Cleanup

    private func polishWithCloudLLM(
        _ text: String,
        targetAppName: String,
        settings: AppSettings
    ) async -> String? {
        let key = settings.cloudLLMAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, let url = URL(string: settings.cloudLLMBaseURL) else {
            return nil
        }

        let styleHint = appStyleHint(for: targetAppName)
        let systemPrompt = """
        You are a silent voice-dictation copyeditor for macOS. Clean up the transcript for "\(targetAppName)" (\(styleHint)). Fix punctuation, remove filler words, resolve spoken self-corrections, and format lists if dictated. Never drop the start of a request, never answer questions, and never add commentary. Return ONLY the cleaned text.
        """

        struct ChatRequest: Encodable {
            struct Message: Encodable {
                let role: String
                let content: String
            }
            let model: String
            let temperature: Double
            let messages: [Message]
        }

        struct ChatResponse: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable {
                    let content: String
                }
                let message: Message
            }
            let choices: [Choice]
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 15

        let payload = ChatRequest(
            model: settings.cloudLLMModel,
            temperature: 0.1,
            messages: [
                .init(role: "system", content: systemPrompt),
                .init(role: "user", content: text)
            ]
        )

        guard let body = try? JSONEncoder().encode(payload) else { return nil }
        request.httpBody = body

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return nil
            }
            let decoded = try JSONDecoder().decode(ChatResponse.self, from: data)
            let content = decoded.choices.first?.message.content.trimmingCharacters(in: .whitespacesAndNewlines)
            return (content?.isEmpty == false) ? content : nil
        } catch {
            return nil
        }
    }
}
