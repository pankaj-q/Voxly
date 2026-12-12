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

        // Convert Devanagari / Hindi script into Roman Hinglish when Hinglish mode is active
        let isHinglish = settings.languageCode == "hinglish"
        if isHinglish {
            working = Self.transliterateDevanagariToHinglish(working)
        }

        // 2. Apply cleanup stage
        switch settings.cleanupMode {
        case .off:
            break
        case .rulesOnly:
            working = applyRuleCleanup(working, removeFillers: settings.removeFillerWords)
        case .appleIntelligence:
            let ruleBaseline = applyRuleCleanup(working, removeFillers: settings.removeFillerWords)
            if let polished = await polishWithAppleIntelligence(
                ruleBaseline,
                targetAppName: targetAppName,
                isHinglish: isHinglish
            ), let validated = Self.validatePolishedTranscript(original: ruleBaseline, candidate: polished) {
                working = validated
            } else {
                working = ruleBaseline
            }
        case .cloudLLM:
            let ruleBaseline = applyRuleCleanup(working, removeFillers: settings.removeFillerWords)
            if let polished = await polishWithCloudLLM(
                ruleBaseline,
                targetAppName: targetAppName,
                isHinglish: isHinglish,
                settings: settings
            ), let validated = Self.validatePolishedTranscript(original: ruleBaseline, candidate: polished) {
                working = validated
            } else {
                working = ruleBaseline
            }
        }

        if isHinglish {
            // Ensure any stray Devanagari from AI/dictionary is also Romanized
            working = Self.transliterateDevanagariToHinglish(working)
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

    // MARK: - Devanagari -> Hinglish (Roman Hindi) Transliterator

    static func transliterateDevanagariToHinglish(_ input: String) -> String {
        guard input.unicodeScalars.contains(where: isDevanagari) else {
            return input
        }

        var output = ""
        var currentWordScalars: [UnicodeScalar] = []

        func flushWord() {
            guard !currentWordScalars.isEmpty else { return }
            let word = String(String.UnicodeScalarView(currentWordScalars))
            output.append(transliterateDevanagariWord(word))
            currentWordScalars.removeAll(keepingCapacity: true)
        }

        for scalar in input.unicodeScalars {
            if isDevanagariWordChar(scalar) {
                currentWordScalars.append(scalar)
            } else {
                flushWord()
                if scalar.value == 0x0964 || scalar.value == 0x0965 { // । ॥
                    output.append(".")
                } else if (0x0966...0x096F).contains(scalar.value) { // Devanagari digits ०-९
                    output.append(String(scalar.value - 0x0966))
                } else {
                    output.unicodeScalars.append(scalar)
                }
            }
        }
        flushWord()
        return output
    }

    private static func isDevanagari(_ scalar: UnicodeScalar) -> Bool {
        (0x0900...0x097F).contains(scalar.value)
    }

    private static func isDevanagariWordChar(_ scalar: UnicodeScalar) -> Bool {
        isDevanagari(scalar) && scalar.value != 0x0964 && scalar.value != 0x0965 && !(0x0966...0x096F).contains(scalar.value)
    }

    private static let commonHinglishWords: [String: String] = [
        "मैं": "main", "में": "mein", "है": "hai", "हैं": "hain",
        "हूँ": "hoon", "हूं": "hoon", "हो": "ho", "था": "tha", "थे": "the", "थी": "thi",
        "नहीं": "nahi", "नही": "nahi", "ना": "na", "न": "na",
        "क्या": "kya", "क्यों": "kyon", "क्योंकि": "kyunki", "कैसे": "kaise",
        "कौन": "kaun", "कहाँ": "kahan", "कहां": "kahan", "यहाँ": "yahan", "यहां": "yahan",
        "वहाँ": "wahan", "वहां": "wahan", "जहाँ": "jahan", "जहां": "jahan",
        "वह": "wo", "वो": "wo", "यह": "ye", "ये": "ye", "वे": "wo",
        "अभी": "abhi", "तभी": "tabhi", "कभी": "kabhi", "सभी": "sabhi",
        "सब": "sab", "कुछ": "kuch", "बहुत": "bahut", "ज़्यादा": "zyada", "ज्यादा": "zyada",
        "अच्छा": "achha", "अच्छे": "achhe", "अच्छी": "achhi", "ठीक": "theek",
        "भाई": "bhai", "यार": "yaar", "दोस्त": "dost",
        "और": "aur", "या": "ya", "तो": "to", "भी": "bhi", "ही": "hi",
        "अगर": "agar", "मगर": "magar", "लेकिन": "lekin", "पर": "par", "कि": "ki",
        "का": "ka", "की": "ki", "के": "ke", "को": "ko", "से": "se", "ने": "ne",
        "कर": "kar", "करो": "karo", "करना": "karna", "करनी": "karni", "करने": "karne",
        "किया": "kiya", "दिया": "diya", "लिया": "liya", "होगा": "hoga", "होगी": "hogi", "होंगे": "honge",
        "रहा": "raha", "रही": "rahi", "रहे": "rahe",
        "वाला": "wala", "वाली": "wali", "वाले": "wale",
        "मुझे": "mujhe", "तुझे": "tujhe", "उसे": "use", "हमें": "hamein", "तुम्हें": "tumhein",
        "मेरा": "mera", "मेरी": "meri", "मेरे": "mere",
        "तेरा": "tera", "तेरी": "teri", "तेरे": "tere",
        "हमारा": "hamara", "तुम्हारा": "tumhara", "अपना": "apna", "अपनी": "apni", "अपने": "apne",
        "साथ": "saath", "पास": "paas", "बाद": "baad", "पहले": "pehle",
        "काम": "kaam", "नाम": "naam", "बात": "baat", "समय": "samay", "आज": "aaj", "कल": "kal",
        "समझ": "samajh", "बोल": "bol", "बोलो": "bolo", "लिख": "likh", "लिखो": "likho",
        "देख": "dekh", "देखो": "dekho", "सुन": "sun", "सुनो": "suno",
        "सिर्फ": "sirf", "बस": "bas", "पता": "pata", "चाहिए": "chahiye",
        "सकता": "sakta", "सकती": "sakti", "सकते": "sakte",
        "जाएगा": "jayega", "पड़ेगा": "padega", "होता": "hota", "होती": "hoti", "होते": "hote",
        "गया": "gaya", "गई": "gayi", "गए": "gaye", "आया": "aaya", "आए": "aaye", "आई": "aayi",
        "हुआ": "hua", "हुई": "hui", "हुए": "hue", "हिंदी": "hindi", "हिन्दी": "hindi",
        "चाहता": "chahta", "चाहती": "chahti", "चाहते": "chahte",
        "सही": "sahi", "दो": "do", "देना": "dena", "लेना": "lena", "जाना": "jana", "आना": "aana",
        // Common English words Whisper sometimes writes in Devanagari during Hindi utterances
        "प्लीज": "please", "फिक्स": "fix", "कोड": "code", "बग": "bug", "प्रॉम्प्ट": "prompt",
        "टेस्ट": "test", "ऐप": "app", "फाइल": "file", "बटन": "button", "साउंड": "sound",
        "चैटजीपीटी": "ChatGPT", "क्लॉड": "Claude", "लॉगिन": "login", "साइनअप": "signup",
        "सेंड": "send", "पेस्ट": "paste", "डिलीट": "delete", "कॉपी": "copy", "एंटर": "enter",
        "शॉर्टकट": "shortcut", "रिकॉर्ड": "record", "रिकॉर्डिंग": "recording",
        "हेल्लो": "hello", "हेलो": "hello", "ओके": "okay", "सॉरी": "sorry",
        "मैसेज": "message", "ईमेल": "email", "मीटिंग": "meeting", "प्रोजेक्ट": "project",
        "सर्वर": "server", "डेटाबेस": "database", "द": "the", "इन": "in", "एंड": "and",
        "डोमेन": "domain", "सबडोमेन": "subdomain", "होस्टिंग": "hosting", "सीक्रेट": "secret",
        "सीक्रेट्स": "secrets", "ऑप्शन": "option", "ऑप्शंस": "options", "प्रॉब्लम": "problem",
        "सिस्टम": "system", "मॉडल": "model", "इंस्टॉल": "install", "अकाउंट": "account",
        "पासवर्ड": "password", "वेबसाइट": "website", "ब्राउज़र": "browser", "टर्मिनल": "terminal",
        "एडमिन": "admin", "यूजर": "user", "एपीआई": "API", "डेटा": "data",
        "मतलब": "matlab", "तरीका": "tareeka", "आसान": "aasan", "पूछना": "poochhna"
    ]

    private static let independentVowels: [UInt32: String] = [
        0x0905: "a", 0x0906: "aa", 0x0907: "i", 0x0908: "ee",
        0x0909: "u", 0x090A: "oo", 0x090B: "ri",
        0x090F: "e", 0x0910: "ai", 0x0913: "o", 0x0914: "au",
        0x090D: "e", 0x0911: "o"
    ]

    private static let matras: [UInt32: String] = [
        0x093E: "aa", 0x093F: "i", 0x0940: "ee",
        0x0941: "u", 0x0942: "oo", 0x0943: "ri",
        0x0947: "e", 0x0948: "ai", 0x094B: "o", 0x094C: "au",
        0x0945: "e", 0x0949: "o"
    ]

    private static let consonants: [UInt32: String] = [
        0x0915: "k", 0x0916: "kh", 0x0917: "g", 0x0918: "gh", 0x0919: "ng",
        0x091A: "ch", 0x091B: "chh", 0x091C: "j", 0x091D: "jh", 0x091E: "ny",
        0x091F: "t", 0x0920: "th", 0x0921: "d", 0x0922: "dh", 0x0923: "n",
        0x0924: "t", 0x0925: "th", 0x0926: "d", 0x0927: "dh", 0x0928: "n",
        0x092A: "p", 0x092B: "ph", 0x092C: "b", 0x092D: "bh", 0x092E: "m",
        0x092F: "y", 0x0930: "r", 0x0932: "l", 0x0935: "v",
        0x0936: "sh", 0x0937: "sh", 0x0938: "s", 0x0939: "h",
        0x0958: "q", 0x0959: "kh", 0x095A: "gh", 0x095B: "z",
        0x095C: "d", 0x095D: "dh", 0x095E: "f", 0x095F: "y"
    ]

    private static let nuktaReplacements: [UInt32: String] = [
        0x0915: "q", 0x0916: "kh", 0x0917: "gh",
        0x091C: "z", 0x0921: "d", 0x0922: "dh", 0x092B: "f"
    ]

    private static func transliterateDevanagariWord(_ word: String) -> String {
        if let known = commonHinglishWords[word] {
            return known
        }

        let scalars = Array(word.unicodeScalars)
        var result = ""
        var i = 0
        let count = scalars.count

        while i < count {
            let v = scalars[i].value

            // Special conjuncts: क्ष, त्र, ज्ञ
            if i + 2 < count && scalars[i + 1].value == 0x094D {
                let c1 = scalars[i].value
                let c2 = scalars[i + 2].value
                var conjunct: String?
                if c1 == 0x0915 && c2 == 0x0937 { conjunct = "ksh" }
                else if c1 == 0x0924 && c2 == 0x0930 { conjunct = "tr" }
                else if c1 == 0x091C && c2 == 0x091E { conjunct = "gy" }
                if let conjunct {
                    result.append(conjunct)
                    i += 3
                    if i < count, let matra = matras[scalars[i].value] {
                        let atWordEnd = (i == count - 1)
                        result.append(adjustWordEndMatra(matra, atWordEnd: atWordEnd))
                        i += 1
                    } else if i < count && scalars[i].value == 0x094D {
                        i += 1
                    } else if i < count {
                        result.append("a")
                    }
                    continue
                }
            }

            if let vowel = independentVowels[v] {
                if v == 0x0908 && i == count - 1 {
                    result.append("i")
                } else {
                    result.append(vowel)
                }
                i += 1
                continue
            }

            if var baseConsonant = consonants[v] {
                i += 1
                // Check nukta (0x093C)
                if i < count && scalars[i].value == 0x093C {
                    if let nuktaBase = nuktaReplacements[v] {
                        baseConsonant = nuktaBase
                    }
                    i += 1
                }
                result.append(baseConsonant)

                if i < count {
                    let nextVal = scalars[i].value
                    if nextVal == 0x094D {
                        // Halant suppresses inherent 'a'
                        i += 1
                    } else if let matra = matras[nextVal] {
                        let atWordEnd = (i == count - 1) || (i == count - 2 && (scalars[i + 1].value == 0x0902 || scalars[i + 1].value == 0x0901))
                        result.append(adjustWordEndMatra(matra, atWordEnd: atWordEnd))
                        i += 1
                    } else if nextVal == 0x0902 || nextVal == 0x0901 {
                        // Anusvara/chandrabindu directly on consonant (e.g. बंद, रंग, पसंद)
                        result.append("a")
                    } else if shouldInsertInherentSchwa(scalars: scalars, nextIndex: i) {
                        result.append("a")
                    }
                } else if result.count <= 2 && count == 1 {
                    // Single consonant word
                    result.append("a")
                }
                continue
            }

            if v == 0x0902 || v == 0x0901 { // Anusvara / Chandrabindu
                let nextCons = (i + 1 < count) ? scalars[i + 1].value : 0
                let isLabial = [0x092A, 0x092B, 0x092C, 0x092D, 0x092E].contains(nextCons)
                result.append(isLabial ? "m" : "n")
                i += 1
                continue
            }

            if v == 0x0903 { // Visarga
                result.append("h")
                i += 1
                continue
            }

            // Fallback: skip unknown combining marks cleanly
            i += 1
        }

        return result
    }

    private static func adjustWordEndMatra(_ matra: String, atWordEnd: Bool) -> String {
        guard atWordEnd else { return matra }
        switch matra {
        case "aa": return "a"
        case "ee": return "i"
        case "oo": return "u"
        default: return matra
        }
    }

    private static func shouldInsertInherentSchwa(scalars: [UnicodeScalar], nextIndex: Int) -> Bool {
        // Look ahead: if the next character is a consonant that itself carries a matra (e.g. करना, चलना, बोलना),
        // Hindi drops the preceding schwa unless we are at the very first syllable (nextIndex == 1).
        let nextIsConsonant = consonants[scalars[nextIndex].value] != nil
        guard nextIsConsonant else { return false }

        if nextIndex == 1 {
            // Keep first syllable vowel unless followed by a consonant with a matra AND more syllables,
            // Wait: in करना (क-र-ना), index 0 (क) -> nextIndex 1 gets 'a' -> 'ka', index 1 (र) -> nextIndex 2 (ना) drops 'a'!
            return true
        }

        let afterNextIndex = nextIndex + 1
        if afterNextIndex < scalars.count {
            let afterVal = scalars[afterNextIndex].value
            if matras[afterVal] != nil {
                // e.g. 'र' before 'ना' in 'करना' -> suppress schwa ('r', not 'ra')
                return false
            }
        }
        return true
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

    // MARK: - LLM Transcript Fidelity Guard

    static func validatePolishedTranscript(original: String, candidate: String) -> String? {
        let trimmedOrig = original.trimmingCharacters(in: .whitespacesAndNewlines)
        var cleaned = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned = cleaned.replacingOccurrences(of: "<transcript>", with: "")
        cleaned = cleaned.replacingOccurrences(of: "</transcript>", with: "")
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, !trimmedOrig.isEmpty else { return nil }

        let origWords = trimmedOrig.split(whereSeparator: \.isWhitespace)
        let candWords = cleaned.split(whereSeparator: \.isWhitespace)
        guard !candWords.isEmpty else { return nil }

        // Block AI assistants from answering questions/prompts or hallucinating extra sentences
        let maxAllowedWords = max(origWords.count + 4, Int(Double(origWords.count) * 1.35))
        if candWords.count > maxAllowedWords {
            return nil
        }

        // Block AI from truncating/dropping opening clauses unless the user explicitly spoke "scratch that"
        let hasScratch = trimmedOrig.localizedCaseInsensitiveContains("scratch that")
        if !hasScratch && origWords.count >= 3 {
            let minAllowedWords = max(2, Int(ceil(Double(origWords.count) * 0.72)))
            if candWords.count < minAllowedWords {
                return nil
            }
        }

        // Block unrequested numbered/bulleted AI answer formatting
        if !trimmedOrig.contains("\n") && (cleaned.contains("\n1.") || cleaned.contains("\n- ")) {
            return nil
        }

        return cleaned
    }

    // MARK: - Apple Intelligence (macOS 26 FoundationModels)

    private func polishWithAppleIntelligence(
        _ text: String,
        targetAppName: String,
        isHinglish: Bool
    ) async -> String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            guard SystemLanguageModel.default.availability == .available else {
                return nil
            }
            let styleHint = appStyleHint(for: targetAppName)
            let hinglishRule = isHinglish
                ? "6. If the text is English, keep it in clean English. If it contains Hindi/Hinglish, output natural Roman-script Hinglish (e.g. \"bhai\", \"kar do\", \"samajh nahi aaya\") with English terms in English and never Devanagari."
                : ""
            let instructions = """
            You are a strict punctuation & capitalization copyeditor for voice dictation inside "\(targetAppName)" (\(styleHint)).
            CRITICAL RULES:
            1. NEVER answer questions, NEVER fulfill requests, NEVER explain topics, and NEVER generate lists unless dictated verbatim.
            2. Keep ALL words and opening phrases (e.g. "So,", "And one more thing") intact — never paraphrase or invent new words.
            3. Only fix punctuation, capitalization, remove filler words (um/uh), and resolve explicit mid-sentence "actually / scratch that" self-corrections.
            4. If the transcript sounds odd or unclear, return it lightly punctuated as-is — never guess a different meaning.
            5. Output ONLY the edited transcript text with no tags, labels, or commentary.
            \(hinglishRule)

            Example input: <transcript>list all types of skills to animate a website or resume</transcript>
            Example output: List all types of skills to animate a website or resume.

            Example input: <transcript>and one more thing keep the folder structure clean</transcript>
            Example output: And one more thing, keep the folder structure clean.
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

    static func isAllowedEndpointURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased(), !host.isEmpty else {
            return false
        }
        if scheme == "https" {
            return true
        }
        // Only permit plaintext HTTP for local loopback endpoints (e.g. Ollama / LM Studio)
        return scheme == "http" && (host == "localhost" || host == "127.0.0.1" || host == "::1")
    }

    // MARK: - Cloud LLM Cleanup

    private func polishWithCloudLLM(
        _ text: String,
        targetAppName: String,
        isHinglish: Bool,
        settings: AppSettings
    ) async -> String? {
        let key = settings.cloudLLMAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty,
              let url = URL(string: settings.cloudLLMBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              Self.isAllowedEndpointURL(url) else {
            return nil
        }

        let styleHint = appStyleHint(for: targetAppName)
        let hinglishExtra = isHinglish
            ? " Ensure the output is written in natural Roman-script Hinglish (Hindi in Latin letters + English words, no Devanagari)."
            : ""
        let systemPrompt = """
        You are a silent voice-dictation copyeditor for macOS. Clean up the transcript for "\(targetAppName)" (\(styleHint)). Fix punctuation, remove filler words, resolve spoken self-corrections, and format lists if dictated. Never drop the start of a request, never answer questions, and never add commentary.\(hinglishExtra) Return ONLY the cleaned text.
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
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  data.count <= 1_000_000 else {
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
