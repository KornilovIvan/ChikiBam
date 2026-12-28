import Foundation

/// Ответ модели на вопрос гейта Live («ответить / подождать / пропустить»).
public enum GateReply: String, Equatable, Sendable {
    case answer
    case wait
    case skip
}

/// Содержимое пользовательского сообщения: текст или части (текст + картинка).
public enum UserContent: Equatable, Sendable {
    case text(String)
    case parts([Part])

    public enum Part: Equatable, Sendable {
        case text(String)
        /// Картинка как data-URI (`data:image/jpeg;base64,…`).
        case image(base64DataURI: String)
    }

    /// Склеенный текст (части через `\n`, как в эталоне).
    public var text: String {
        switch self {
        case .text(let value):
            return value
        case .parts(let parts):
            return parts.compactMap { part -> String? in
                if case .text(let value) = part { return value }
                return nil
            }.joined(separator: "\n")
        }
    }

    /// Есть ли в сообщении картинка (скриншот).
    public var hasImage: Bool {
        guard case .parts(let parts) = self else { return false }
        return parts.contains { part in
            if case .image = part { return true }
            return false
        }
    }

    /// Тело `content` для OpenAI-совместимого API: строка или массив частей.
    public var jsonContent: Any {
        switch self {
        case .text(let value):
            return value
        case .parts(let parts):
            return parts.map { part -> [String: Any] in
                switch part {
                case .text(let value):
                    return ["type": "text", "text": value]
                case .image(let uri):
                    return ["type": "image_url", "image_url": ["url": uri]]
                }
            }
        }
    }
}

/// Сообщение запроса к LLM (system/user), как его ждёт OpenAI-совместимый API.
public struct ChatPromptMessage: Equatable, Sendable {
    public enum Role: String, Equatable, Sendable {
        case system
        case user
    }

    public var role: Role
    public var content: UserContent

    public init(role: Role, content: UserContent) {
        self.role = role
        self.content = content
    }

    public static func text(role: Role, _ text: String) -> ChatPromptMessage {
        ChatPromptMessage(role: role, content: .text(text))
    }

    /// JSON-вид сообщения: `{role, content}`.
    public var jsonObject: [String: Any] {
        ["role": role.rawValue, "content": content.jsonContent]
    }
}

/// Доп. поля тела запроса, зависящие от провайдера/модели.
public struct ReasoningOptions: Equatable, Sendable {
    public var reasoningEffort: String?
    public var includeReasoning: Bool?
    public var thinkingDisabled: Bool

    public init(reasoningEffort: String? = nil, includeReasoning: Bool? = nil, thinkingDisabled: Bool = false) {
        self.reasoningEffort = reasoningEffort
        self.includeReasoning = includeReasoning
        self.thinkingDisabled = thinkingDisabled
    }

    public var isEmpty: Bool {
        reasoningEffort == nil && includeReasoning == nil && !thinkingDisabled
    }
}

/// Правила запроса к LLM: бюджеты, опции провайдера, тексты ошибок
/// (порт `lib/chat-request.js`).
public enum ChatRequest {
    public static let defaultRetryMs: Double = 12000

    private static let retryHintPattern = #"try again in ([\d.]+)\s*s"#
    private static let codeRoomPattern =
        #"\b(write|implement|debug)\b.{0,48}\b(function|class|method|program|algorithm|solution|code)\b|\b(leetcode|coding (problem|task|question)|system design)\b|\bdesign( a| the)? (system|service|architecture)\b|напиш\p{L}{0,6}\s+(код|функц|класс|программ|алгоритм)|реализуй|реализуйте|исправ\p{L}{0,4}\s+код|спроектир"#
    private static let otpmPattern = #"output tokens per minute|OTPM"#
    private static let tooLargePattern = #"request too large"#
    private static let blockedPagePattern =
        #"<!doctype|<html|cloudflare|attention required|you have been blocked|just a moment"#
    private static let gateReplyPattern = #"\b(ANSWER|WAIT|SKIP)\b"#

    private static let codeRoom = try! NSRegularExpression(pattern: codeRoomPattern, options: [.caseInsensitive])
    private static let otpm = try! NSRegularExpression(pattern: otpmPattern, options: [.caseInsensitive])
    private static let tooLarge = try! NSRegularExpression(pattern: tooLargePattern, options: [.caseInsensitive])
    private static let blockedPage = try! NSRegularExpression(pattern: blockedPagePattern, options: [.caseInsensitive])
    private static let gateReply = try! NSRegularExpression(pattern: gateReplyPattern, options: [.caseInsensitive])

    // MARK: - Задержка повтора

    /// Пауза из тела ошибки Groq («try again in 13.02s» → 13420 мс), иначе 12 с.
    public static func retryDelay(_ body: String) -> Double {
        retryHint(body) ?? defaultRetryMs
    }

    /// Пауза с учётом заголовка `Retry-After` (секунды или HTTP-дата).
    /// Берётся максимум из заголовка и подсказки в теле; без них — 12 с;
    /// всё ограничено 60 с.
    public static func retryDelay(body: String, retryAfter: String?, now: Date = Date()) -> Double {
        let header = parseRetryAfter(retryAfter, now: now)
        let hint = retryHint(body)
        let base = max(header ?? 0, hint ?? 0)
        guard base > 0 else { return defaultRetryMs }
        return min(60_000, base)
    }

    /// `Retry-After` → миллисекунды (`"12"` → 12000, HTTP-дата → до неё).
    public static func parseRetryAfter(_ value: String?, now: Date = Date()) -> Double? {
        guard let raw = value?.trimmed, !raw.isEmpty else { return nil }
        if let seconds = Double(raw), seconds.isFinite {
            return max(0, seconds * 1000)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let date = formatter.date(from: raw) else { return nil }
        return max(0, date.timeIntervalSince(now) * 1000)
    }

    /// Подсказка о паузе из тела (`try again in 13.02s` → 13420 мс, max 25 с).
    static func retryHint(_ body: String) -> Double? {
        guard let range = body.range(of: retryHintPattern, options: [.regularExpression, .caseInsensitive]) else {
            return nil
        }
        let hint = String(body[range])
        let digits = hint.replacingOccurrences(of: #"[^\d.]"#, with: "", options: .regularExpression)
        guard let seconds = Double(digits) else { return nil }
        return min(25000, (seconds * 1000).rounded(.up) + 400)
    }

    /// 429, который ожиданием не исправить («Request too large»).
    public static func isRequestTooLarge(_ body: String) -> Bool {
        matches(tooLarge, body)
    }

    // MARK: - Сообщения для LLM

    /// Системное сообщение (системный промпт + опционально блок DIALOGUE) и вопрос.
    public static func buildMessages(
        content: UserContent,
        settings: AppSettings,
        dialogue: Bool = false
    ) -> [ChatPromptMessage] {
        var system = Prompts.systemPrompt(language: settings.language)
        if dialogue {
            system += "\n\n" + Prompts.dialogueSuffix
        }
        return [
            .text(role: .system, system),
            ChatPromptMessage(role: .user, content: content),
        ]
    }

    /// Сообщения гейта Live: последняя реплика (до 1200 с) + до 3 предыдущих (до 300 с).
    public static func gateMessages(line: String, before: [String] = []) -> [ChatPromptMessage] {
        let last = String(line.trimmed.prefix(1200))
        let earlier = before.suffix(3)
            .map { "Interviewer: " + String($0.trimmed.prefix(300)) }
            .joined(separator: "\n")
        let user = (earlier.isEmpty ? "" : "Earlier lines:\n\(earlier)\n\n")
            + "LAST interviewer line:\n\(last)"
        return [
            .text(role: .system, Prompts.gatePrompt),
            .text(role: .user, user),
        ]
    }

    /// Сообщения сжатия реплик собеседника в короткую память (до 120 слов).
    public static func summarizeMessages(summary: String, turns: [ChatTurn]) -> [ChatPromptMessage] {
        let body = turns
            .filter { $0.role != "me" }
            .map { $0.text.trimmed }
            .filter { !$0.isEmpty }
            .map { "Interviewer: \($0)" }
            .joined(separator: "\n")
        let prior = summary.trimmed
        let user = (prior.isEmpty ? "" : "Earlier summary:\n\(prior)\n\n") + "New lines:\n\(body)"
        return [
            .text(role: .system, Prompts.summarizePrompt),
            .text(role: .user, user),
        ]
    }

    // MARK: - Бюджет ответа

    /// Просит ли сообщение лишнего места (код или скриншот в хвосте).
    public static func needsCodeRoom(_ content: UserContent) -> Bool {
        if content.hasImage { return true }
        let tail = String(content.text.suffix(800))
        return matches(codeRoom, tail)
    }

    /// `max_tokens` по настройкам, языку и модели.
    public static func maxTokens(for settings: AppSettings, model: String, roomy: Bool) -> Int {
        if let override = settings.maxTokens, override >= 50 {
            return override
        }
        var budget = roomy ? 5000 : 1600
        let language = settings.language.lowercased()
        if language == "hi" || language == "ru" || language == "auto" {
            budget = max(budget, 2000)
        }
        if model.lowercased().contains("gpt-oss") {
            budget += 2500
        }
        return budget
    }

    /// Поля reasoning для Groq (gpt-oss и qwen).
    public static func reasoningOptions(model: String, roomy: Bool) -> ReasoningOptions {
        let id = model.lowercased()
        if id.contains("gpt-oss") {
            return ReasoningOptions(reasoningEffort: "low", includeReasoning: false)
        }
        if id.contains("qwen") {
            return ReasoningOptions(reasoningEffort: roomy ? "low" : "none")
        }
        return ReasoningOptions()
    }

    /// Поля, зависящие от провайдера эндпоинта.
    public static func providerOptions(model: String, endpoint: Endpoint, roomy: Bool) -> ReasoningOptions {
        if endpoint.isGroq {
            return reasoningOptions(model: model, roomy: roomy)
        }
        if endpoint.isDeepSeek {
            return ReasoningOptions(thinkingDisabled: true)
        }
        return ReasoningOptions()
    }

    /// Остаток бюджета вывода из тела ошибки OTPM; 0 — если места мало.
    public static func outputBudgetLeft(body: String, current: Int) -> Int {
        guard matches(otpm, body) else { return 0 }
        guard let limit = firstInt(in: body, pattern: #"Limit (\d+)"#), limit > 0 else { return 0 }
        let used = firstInt(in: body, pattern: #"Used (\d+)"#) ?? 0
        let room = min(limit - used - 20, current - 1)
        return room >= 200 ? room : 0
    }

    // MARK: - Тексты для пользователя

    /// Человеческое сообщение об отказе API.
    public static func friendlyError(status: Int, body: String, groq: Bool = true) -> String {
        let text = body
        if status == 429 {
            if !groq {
                let wait = retryDelay(text)
                return "Rate limit reached. " + (wait > 0 ? "Wait about \(Int((wait / 1000).rounded(.up))) seconds and try again." : "Wait a minute and try again.")
            }
            if matches(otpm, text) {
                return "Groq free limit reached (1,000 answer tokens per minute). Wait about a minute and try again."
            }
            if matches(tooLarge, text) {
                return "That question is too big for the Groq free tier. Shorten your background text in ⚙ and try again."
            }
            let wait = retryDelay(text)
            let waitLine = wait > 0 ? "Wait about \(Int((wait / 1000).rounded(.up))) seconds and try again. " : "Wait a minute and try again. "
            return "Groq free limit reached (8,000 input tokens per minute). " + waitLine
                + "Screen questions cost the most, so use them less often, or shorten your background text in ⚙."
        }
        if status == 401 {
            return "That API key was rejected. Check the key for this request in ⚙ Settings."
        }
        if status == 413 {
            return "That request was too large. Try a smaller screenshot or a shorter background text."
        }
        if let message = apiErrorMessage(in: text, allowTopLevel: false) {
            return "API error \(status): \(message)"
        }
        return "API error \(status): \(String(text.prefix(300)))"
    }

    /// Диагностика при проверке ключа в настройках.
    public static func describeKeyFail(status: Int, body: String) -> String {
        let text = String(body.prefix(500))
        let apiMsg = apiErrorMessage(in: text, allowTopLevel: true) ?? ""
        if status == 401 {
            return apiMsg.isEmpty
                ? "Key rejected (401 — this key is not valid for that URL)"
                : "Key rejected (401): \(apiMsg)"
        }
        if status == 403 && matches(blockedPage, text) {
            return "Blocked (403 page) — this host refused the client, not the key."
        }
        if status == 403 && !apiMsg.isEmpty {
            return "Key rejected (403): \(apiMsg)"
        }
        if status == 403 {
            return "Key rejected (403)"
        }
        return apiMsg.isEmpty ? "Server said \(status)" : "Server said \(status): \(apiMsg)"
    }

    /// Подпись отсутствующего ключа для канала.
    public static func missingKey(_ kind: EndpointKind) -> String {
        let name: String
        switch kind {
        case .speech: name = "speech"
        case .text: name = "text"
        case .vision: name = "image"
        }
        return "Add the \(name) API key in Settings (⚙)."
    }

    // MARK: - Прочее

    /// Текст вопроса из payload (в эталоне — строка или `{ text }`).
    public static func readAsk(_ text: String?) -> String {
        text ?? ""
    }

    /// Разбор ответа гейта: первое слово ANSWER/WAIT/SKIP, иначе `.answer`.
    public static func parseGateReply(_ reply: String) -> GateReply {
        guard let range = reply.range(of: gateReplyPattern, options: [.regularExpression, .caseInsensitive]) else {
            return .answer
        }
        return GateReply(rawValue: reply[range].lowercased()) ?? .answer
    }

    // MARK: - Внутреннее

    private static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    private static func firstInt(in text: String, pattern: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return Int(text[range])
    }

    private static func apiErrorMessage(in text: String, allowTopLevel: Bool) -> String? {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        if let error = json["error"] as? [String: Any],
           let message = error["message"] as? String,
           !message.isEmpty {
            return message
        }
        if allowTopLevel, let message = json["message"] as? String, !message.isEmpty {
            return message
        }
        return nil
    }
}
