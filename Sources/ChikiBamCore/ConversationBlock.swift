import Foundation

/// Блок транскрипта для отрисовки (порт DOM-сообщений эталона: `.msg.user`
/// с `Q:`, `.msg.bot` с `A:`, `.msg.error`, `.skipped`, `.held`).
public enum ConversationBlock: Equatable, Sendable {
    /// Вопрос пользователя (`Q:` + пузырь).
    case user(text: String, kind: UserKind)
    /// Реплика без ответа (`No answer needed` / `A newer line came in` / `Live stopped`).
    case skipped(text: String, reason: String)
    /// Отложенная реплика («Waiting for the rest…»).
    case held(text: String)
    /// Ответ бота: сырой текст (включая `<<<SOLUTION>>>`), состояние и Retry.
    case bot(id: Int, raw: String, state: BotAnswer.State, retryable: Bool)
    /// Ошибка запроса (`error`-карточка); `retryQuestion` — вопрос для «Answer».
    case error(text: String, retryQuestion: String?)
    /// Служебный статус («Thinking…», ретраи 429) — отдельная строка.
    case status(text: String)
}

/// Действие по чипу в сообщении («Answer», «Copy», «Solution», Retry).
public enum ConversationAction: Equatable, Sendable {
    /// «Answer» у пропущенной реплики или ошибки — повторить вопрос.
    case answer(question: String)
    /// «Answer» у оборванного ответа — `AppController.retry(id:)`.
    case retry(id: Int)
    /// «Copy» — скопировать текст сообщения в буфер.
    case copy(text: String)
    /// «Solution» — открыть панель решения на этом сообщении.
    case solution(text: String)
}

/// Ссылки-чипы внутри текста транскрипта: `chikibam://…` (перехватываются
/// `ConversationView`, наружу не уходят).
public enum ConversationLink {
    public static let scheme = "chikibam"

    public static func url(for action: ConversationAction) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        switch action {
        case .retry(let id):
            components.host = "retry"
            components.path = "/\(id)"
        case .answer(let question):
            components.host = "answer"
            components.queryItems = [URLQueryItem(name: "q", value: question)]
        case .copy(let text):
            components.host = "copy"
            components.queryItems = [URLQueryItem(name: "t", value: text)]
        case .solution(let text):
            components.host = "solution"
            components.queryItems = [URLQueryItem(name: "s", value: text)]
        }
        return components.url
    }

    public static func action(from url: URL) -> ConversationAction? {
        guard url.scheme == scheme, let host = url.host else { return nil }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        switch host {
        case "retry":
            let digits = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard let id = Int(digits) else { return nil }
            return .retry(id: id)
        case "answer":
            guard let question = items.first(where: { $0.name == "q" })?.value else { return nil }
            return .answer(question: question)
        case "copy":
            guard let text = items.first(where: { $0.name == "t" })?.value else { return nil }
            return .copy(text: text)
        case "solution":
            guard let text = items.first(where: { $0.name == "s" })?.value else { return nil }
            return .solution(text: text)
        default:
            return nil
        }
    }
}

public extension ConversationBlock {
    /// Текст для «Copy»: у ответа — то, что видно в talk-части (без маркера
    /// и решения), иначе сырой текст. У служебных строк копировать нечего.
    var copyText: String? {
        switch self {
        case .user(let text, _):
            return text
        case .skipped(let text, _):
            return text
        case .held(let text):
            return text
        case .bot(_, let raw, _, _):
            let parts = AnswerSplit.split(raw)
            if !parts.say.isEmpty { return parts.say }
            if !parts.solution.isEmpty { return parts.solution }
            return raw.isEmpty ? nil : raw
        case .error(let text, _):
            return text
        case .status:
            return nil
        }
    }

    /// Кнопка «Answer» у пропущенной реплики / ошибки с вопросом.
    var answerAction: ConversationAction? {
        switch self {
        case .skipped(let text, _):
            return .answer(question: text)
        case .error(_, let retryQuestion):
            return retryQuestion.map { .answer(question: $0) }
        default:
            return nil
        }
    }

    /// Кнопка «Answer» у оборванного ответа (стрим прервался, часть текста есть).
    var retryAction: ConversationAction? {
        if case .bot(let id, _, let state, let retryable) = self, state == .failed, retryable {
            return .retry(id: id)
        }
        return nil
    }

    /// Решение из ответа (после `<<<SOLUTION>>>`), если оно есть.
    var solutionText: String? {
        guard case .bot(_, let raw, _, _) = self else { return nil }
        let solution = AnswerSplit.split(raw).solution
        return solution.isEmpty ? nil : solution
    }

    /// Чип «Solution»: только у завершённого (или оборванного) ответа с решением.
    var solutionAction: ConversationAction? {
        guard case .bot(_, _, let state, _) = self, state != .streaming else { return nil }
        guard let solution = solutionText else { return nil }
        return .solution(text: solution)
    }
}

public extension TranscriptModel {
    /// Блоки для отрисовки: по одному на элемент транскрипта.
    var conversationBlocks: [ConversationBlock] {
        items.map { item in
            switch item {
            case .user(let text, let kind):
                return .user(text: text, kind: kind)
            case .bot(let answer):
                return .bot(id: answer.id, raw: answer.raw, state: answer.state, retryable: answer.retryable)
            case .skipped(let text, let reason):
                return .skipped(text: text, reason: reason)
            case .held(let text):
                return .held(text: text)
            case .error(let text, let retryQuestion):
                return .error(text: text, retryQuestion: retryQuestion)
            case .status(let text):
                return .status(text: text)
            }
        }
    }
}

/// План обновления текста: перерисовать хвост начиная с блока `start`
/// (0 — весь текст). Стрим дописывает только последний блок.
public enum ConversationDiff {
    /// - Returns: индекс первого изменившегося блока или `nil`, если блоки совпадают.
    public static func tailStart(previous: [ConversationBlock], current: [ConversationBlock]) -> Int? {
        if previous == current { return nil }
        var common = 0
        while common < previous.count, common < current.count, previous[common] == current[common] {
            common += 1
        }
        return common
    }
}
