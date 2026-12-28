import Foundation

/// Откуда пришёл вопрос (для UI и лога).
public enum UserKind: String, Equatable, Sendable {
    /// Напечатал пользователь.
    case question
    /// Вопрос по скриншоту.
    case screen
    /// Услышано в Live.
    case live
}

/// Ответ ассистента в транскрипте.
public struct BotAnswer: Equatable, Sendable {
    public enum State: String, Equatable, Sendable {
        case streaming
        case done
        case failed
    }

    public var id: Int
    /// Текст вопроса (для Retry); у загруженных из чата — пустой.
    public var question: String
    /// Сырой текст ответа, включая `<<<SOLUTION>>>` (как в `chat.messages`).
    public var raw: String
    public var state: State
    /// Можно предложить Retry (стрим оборвался).
    public var retryable: Bool

    public init(id: Int, question: String = "", raw: String = "", state: State = .streaming, retryable: Bool = false) {
        self.id = id
        self.question = question
        self.raw = raw
        self.state = state
        self.retryable = retryable
    }

    /// Разрезка на «скажи вслух» и решение (по `<<<SOLUTION>>>`).
    public var parts: AnswerSplit.Parts { AnswerSplit.split(raw) }
    public var say: String { parts.say }
    public var solution: String { parts.solution }

    /// Текст для колонки ответа (как `paintChat`/`paintLive` эталона).
    public var displayText: String {
        let split = parts
        if !split.say.isEmpty { return split.say }
        if !split.solution.isEmpty { return TranscriptModel.solutionPlaceholder }
        return raw
    }
}

/// Элемент транскрипта.
public enum TranscriptItem: Equatable, Sendable {
    case user(text: String, kind: UserKind)
    case bot(BotAnswer)
    case skipped(text: String, reason: String)
    case held(text: String)
    /// Ошибка; `retryQuestion` — вопрос, который можно повторить (если есть).
    case error(text: String, retryQuestion: String?)
    case status(text: String)
}

/// Что нужно добавить в сохраняемый чат (`chat.messages`).
public struct ChatAppend: Equatable, Sendable {
    public var kind: ChatMessage.Kind
    public var text: String

    public init(kind: ChatMessage.Kind, text: String) {
        self.kind = kind
        self.text = text
    }
}

/// Счётчик символов контекста для `ContextSheet` (`5,120 / 16,000`).
public struct ContextCounter: Equatable, Sendable {
    public static let longThreshold = 4000

    public let count: Int
    public let limit: Int

    /// `text.count` — в единицах UTF-16, как `String.length` в JS эталона.
    public init(text: String, limit: Int) {
        count = text.utf16.count
        self.limit = limit
    }

    /// Слишком длинный контекст (подсветка счётчика, как в эталоне: > 4000).
    public var isLong: Bool { count > Self.longThreshold }

    public var label: String { "\(Self.grouped(count)) / \(Self.grouped(limit))" }

    static func grouped(_ value: Int) -> String {
        let digits = String(abs(value))
        var result = ""
        for (offset, character) in digits.enumerated() {
            if offset > 0, (digits.count - offset) % 3 == 0 {
                result.append(",")
            }
            result.append(character)
        }
        return value < 0 ? "-" + result : result
    }
}

/// Модель транскрипта панели: сообщения, стрим ответа, held/skipped/статусы
/// (порт `renderer.js`: `addMessage`, `run`, `finalizeBot`, `paintChat`).
public struct TranscriptModel: Equatable, Sendable {
    /// Заглушка, когда в ответе есть только решение (как в эталоне).
    public static let solutionPlaceholder = "The solution is in the panel."
    public static let screenLabel = "Reading screen…"
    public static let titleLimit = 42

    public private(set) var items: [TranscriptItem] = []
    private var answerSerial = 0
    public private(set) var streamingID: Int?

    public init() {}

    // MARK: - Вопросы и ответы

    /// Добавить вопрос пользователя. Пустой текст игнорируется (как `askText`).
    @discardableResult
    public mutating func ask(_ text: String, kind: UserKind = .question) -> ChatAppend? {
        let shown = Self.shownAsk(text).trimmed
        if shown.isEmpty { return nil }
        items.append(.user(text: shown, kind: kind))
        return ChatAppend(kind: .user, text: shown)
    }

    /// Начался стрим ответа с номером `id` (как `run`: bot-сообщение с точками).
    public mutating func answerStarted(id: Int, question: String) {
        answerSerial = max(answerSerial, id)
        streamingID = id
        let shown = Self.shownAsk(question).trimmed
        let answer = BotAnswer(id: id, question: shown)
        if let index = botIndex(id) {
            items[index] = .bot(answer)
        } else {
            items.append(.bot(answer))
        }
    }

    /// Порция ответа (`answer-chunk`). Чужие id игнорируются.
    @discardableResult
    public mutating func delta(id: Int, text: String) -> Bool {
        guard !text.isEmpty, let index = botIndex(id), case .bot(var answer) = items[index] else {
            return false
        }
        answer.raw += text
        items[index] = .bot(answer)
        return true
    }

    /// Стрим завершён. Возвращает, что записать в чат (сырой текст с маркером).
    @discardableResult
    public mutating func completed(id: Int, text: String? = nil) -> ChatAppend? {
        guard let index = botIndex(id), case .bot(var answer) = items[index] else { return nil }
        if let text { answer.raw = text }
        answer.state = .done
        answer.retryable = false
        items[index] = .bot(answer)
        if streamingID == id { streamingID = nil }
        guard !answer.raw.isEmpty else { return nil }
        return ChatAppend(kind: .bot, text: answer.raw)
    }

    /// Ошибка запроса.
    ///
    /// Как в эталоне: если стрим оборвался (`retryable`), а часть ответа уже
    /// есть — сообщение остаётся с `state == .failed` и Retry, а часть
    /// записывается в чат. Иначе сообщение убирается и добавляется ошибка
    /// (с вопросом для Retry, если `retryable`).
    @discardableResult
    public mutating func failed(id: Int, message: String, retryable: Bool = false) -> ChatAppend? {
        defer {
            if streamingID == id { streamingID = nil }
        }
        guard let index = botIndex(id), case .bot(var answer) = items[index] else {
            items.append(.error(text: message, retryQuestion: nil))
            return ChatAppend(kind: .error, text: message)
        }
        if retryable && !answer.raw.isEmpty {
            answer.state = .failed
            answer.retryable = true
            items[index] = .bot(answer)
            return ChatAppend(kind: .bot, text: answer.raw)
        }
        items.remove(at: index)
        items.append(.error(text: message, retryQuestion: retryable ? answer.question : nil))
        return ChatAppend(kind: .error, text: message)
    }

    /// Вопрос, который нужно повторить для элемента `id` (Retry).
    public func retry(id: Int) -> String? {
        guard let answer = botAnswer(id: id), !answer.question.isEmpty else { return nil }
        return answer.question
    }

    /// Снять пометку Retry у ответа (эталон убирает кнопку после нажатия).
    public mutating func dismissRetry(id: Int) {
        guard let index = botIndex(id), case .bot(var answer) = items[index] else { return }
        answer.retryable = false
        items[index] = .bot(answer)
    }

    /// Снять вопрос для Retry у элемента-ошибки (эталон убирает кнопку после нажатия).
    public mutating func dismissRetry(question: String) {
        for index in items.indices {
            if case .error(let text, let retryQuestion) = items[index], retryQuestion == question {
                items[index] = .error(text: text, retryQuestion: nil)
            }
        }
    }

    /// Очистить транскрипт (⌘⇧K); нумерация ответов продолжается.
    public mutating func clear() {
        items.removeAll()
        streamingID = nil
    }

    /// Добавить готовую ошибку (например, ошибка распознавания из Live).
    @discardableResult
    public mutating func addError(_ text: String) -> ChatAppend {
        items.append(.error(text: text, retryQuestion: nil))
        return ChatAppend(kind: .error, text: text)
    }

    // MARK: - Live: held, skipped, статусы

    /// Отложенная реплика («Waiting for the rest…»); одна на транскрипт.
    public mutating func hold(_ text: String) {
        let shown = Self.shownAsk(text).trimmed
        if let index = items.firstIndex(where: { if case .held = $0 { return true }; return false }) {
            items[index] = .held(text: shown)
        } else {
            items.append(.held(text: shown))
        }
    }

    /// Убрать отложенную реплику (её забрал новый сегмент или тишина).
    public mutating func clearHeld() {
        items.removeAll { if case .held = $0 { return true }; return false }
    }

    /// Реплика без ответа (`No answer needed` / `A newer line came in`).
    @discardableResult
    public mutating func skip(_ text: String, reason: String) -> ChatAppend {
        let shown = Self.shownAsk(text).trimmed
        items.append(.skipped(text: shown, reason: reason))
        return ChatAppend(kind: .user, text: shown)
    }

    /// Служебный статус («Thinking…», «Groq free limit reached — retrying in 12s…»);
    /// `nil` или пустая строка — убрать.
    public mutating func setStatus(_ text: String?) {
        items.removeAll { if case .status = $0 { return true }; return false }
        let value = text?.trimmed ?? ""
        if !value.isEmpty {
            items.append(.status(text: value))
        }
    }

    // MARK: - Загрузка чата

    /// Восстановить транскрипт из сохранённого чата (как `paintChat`).
    /// Ответы получают отрицательные id и не предлагают Retry.
    public mutating func load(chat: Chat) {
        items = []
        streamingID = nil
        var restoredID = 0
        for message in chat.messages {
            switch message.kind {
            case .user:
                items.append(.user(text: Self.shownAsk(message.text), kind: .question))
            case .bot:
                restoredID -= 1
                items.append(.bot(BotAnswer(id: restoredID, question: "", raw: message.text, state: .done)))
            case .error:
                items.append(.error(text: message.text, retryQuestion: nil))
            }
        }
    }

    // MARK: - Производные

    /// Текущий статус (последний `.status`).
    public var currentStatus: String? {
        for item in items.reversed() {
            if case .status(let text) = item { return text }
        }
        return nil
    }

    /// Текст отложенной реплики, если она есть.
    public var heldText: String? {
        for item in items.reversed() {
            if case .held(let text) = item { return text }
        }
        return nil
    }

    /// Решение последнего ответа с `<<<SOLUTION>>>` (для панели Solution).
    public var lastSolution: String? {
        for item in items.reversed() {
            if case .bot(let answer) = item, !answer.solution.isEmpty {
                return answer.solution
            }
        }
        return nil
    }

    public func botAnswer(id: Int) -> BotAnswer? {
        guard let index = botIndex(id) else { return nil }
        if case .bot(let answer) = items[index] { return answer }
        return nil
    }

    private func botIndex(_ id: Int) -> Int? {
        items.firstIndex { item in
            if case .bot(let answer) = item { return answer.id == id }
            return false
        }
    }

    // MARK: - Чистые помощники (эталон: shownAsk/titleFrom/interviewerQuestions)

    /// Снять служебные эмодзи и «битые» символы из начала вопроса
    /// (`shownAsk` эталона).
    public static func shownAsk(_ text: String) -> String {
        let scalars = Array(text.unicodeScalars)
        var index = 0

        // 1. 🎧 / 🎤 / 🖥 (+ VS16) в начале.
        while index < scalars.count, isDeviceEmoji(scalars[index]) {
            index += 1
            if index < scalars.count, scalars[index].value == 0xFE0F { index += 1 }
        }
        // 2. Пробелы и VS16 после них.
        while index < scalars.count, isSpaceOrVS16(scalars[index]) {
            index += 1
        }
        // 3. Любые ведущие эмодзи (астральные) и U+FFFD.
        while index < scalars.count, scalars[index].value > 0xFFFF || scalars[index].value == 0xFFFD {
            index += 1
        }
        // 4. Пробелы после них.
        while index < scalars.count, scalars[index].properties.isWhitespace {
            index += 1
        }
        return String(String.UnicodeScalarView(scalars[index...]))
    }

    private static func isDeviceEmoji(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x1F3A7, 0x1F3A4, 0x1F5A5: return true
        default: return false
        }
    }

    private static func isSpaceOrVS16(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value == 0xFE0F || scalar.properties.isWhitespace
    }

    /// Заголовок чата из первого вопроса (как `titleFrom`: 42 символа + «…»).
    public static func titleFrom(_ text: String) -> String {
        let collapsed = collapseSpaces(shownAsk(text))
        if collapsed.isEmpty || collapsed == screenLabel { return "" }
        if collapsed.count > titleLimit {
            return String(collapsed.prefix(titleLimit)) + "…"
        }
        return collapsed
    }

    /// Список вопросов собеседника: пользовательские сообщения чата, затем
    /// реплики памяти (`interviewerQuestions` эталона). Без повторов
    /// (регистр не важен).
    public static func interviewerQuestions(messages: [ChatMessage], turns: [ChatTurn]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        func add(_ raw: String) {
            let text = collapseSpaces(shownAsk(raw))
            if text.isEmpty || text == screenLabel { return }
            let key = text.lowercased()
            if seen.contains(key) { return }
            seen.insert(key)
            result.append(text)
        }
        for message in messages where message.kind == .user {
            add(message.text)
        }
        for turn in turns where turn.role != "me" {
            add(turn.text)
        }
        return result
    }

    /// Текст для копирования списка вопросов (`1. …`).
    public static func questionsPlain(_ questions: [String]) -> String {
        questions.enumerated()
            .map { "\($0.offset + 1). \($0.element)" }
            .joined(separator: "\n")
    }

    private static func collapseSpaces(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
