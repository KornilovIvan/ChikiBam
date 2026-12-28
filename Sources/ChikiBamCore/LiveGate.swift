import Foundation

/// Решение по реплике собеседника в Live-режиме.
public enum GateDecision: String, Equatable, Sendable {
    case drop
    case answer
    case check
}

/// Фильтры галлюцинаций/шума и классификация реплик (порт `lib/live-gate.js`).
public enum LiveGate {
    private static let hallucinationPattern =
        #"^(thank you|thanks( for watching)?|bye|♪+|субтитры.*|редактор субтитров.*|продолжение следует|धन्यवाद|शुक्रिया|dhanyavaad|shukriya)[.!?।…\s]*$"#
    private static let noisePattern =
        #"^(thank you|thanks( for watching)?|you|bye|okay|ok|ок|uh+|um+|hmm+|\.+|♪+|धन्यवाद|शुक्रिया|dhanyavaad|shukriya|ji|haan|спасибо( за просмотр)?|субтитры.*|редактор субтитров.*|продолжение следует|угу|ага|эм+|мм+)[.!?।…\s]*$"#
    private static let questionEndPattern = #"[?؟]["»”)]?\s*$"#
    private static let wantsCodePattern =
        #"напиш|реализу|исправ|спроектир|алгоритм|implement|debug|\bwrite\b|\bfix\b|complete the|design a system"#

    private static let hallucination = try! NSRegularExpression(pattern: hallucinationPattern, options: [.caseInsensitive])
    private static let noise = try! NSRegularExpression(pattern: noisePattern, options: [.caseInsensitive])
    private static let questionEnd = try! NSRegularExpression(pattern: questionEndPattern, options: [.caseInsensitive])
    private static let wantsCodeRegex = try! NSRegularExpression(pattern: wantsCodePattern, options: [.caseInsensitive])

    /// Пустая строка, галлюцинация Whisper или шумовой токен.
    public static func isNoise(_ text: String) -> Bool {
        let value = text.trimmed
        if value.isEmpty { return true }
        if matches(hallucination, value) { return true }
        return matches(noise, value)
    }

    /// Классификация реплики: выкинуть, отвечать сразу или проверить гейтом.
    public static func classify(_ transcript: String, force: Bool = false) -> GateDecision {
        let text = transcript.trimmed
        if text.isEmpty || isNoise(text) { return .drop }
        if force { return .answer }
        if matches(questionEnd, text) { return .answer }
        return .check
    }

    /// Просит ли собеседник написать код/алгоритм.
    public static func wantsCode(_ line: String) -> Bool {
        matches(wantsCodeRegex, line)
    }

    /// Обрезка длинной реплики с многоточием.
    public static func clip(_ text: String, max: Int = 700) -> String {
        guard text.count > max else { return text }
        return String(text.prefix(max)) + "…"
    }

    private static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}
