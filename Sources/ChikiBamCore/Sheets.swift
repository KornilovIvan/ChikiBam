import Foundation

/// Вкладка окна контекста (эталон: `context-tab-write` / `context-tab-preview`).
public enum ContextPane: String, CaseIterable, Sendable {
    case write
    case preview
}

/// Окно контекста чата (эталон: `#context-modal` + `openContext`/`saveContext`/`indentContext`).
public enum ContextSheet {
    /// Заголовок, когда у чата нет своего имени (эталон: `chat.title !== 'New chat'`).
    public static let defaultTitle = "Context for this chat"
    public static let note = "Markdown is saved as written, including code fences. "
        + "Later answers rely on it. Under 4,000 characters keeps replies quick."
    public static let placeholder = "Role, stack, notes. Paste code inside a ``` fence."
    /// Что показывается в Preview, если текста нет.
    public static let emptyPreview = "Nothing to preview."
    /// Шаг отступа по Tab (эталон: `field.setRangeText('  ')`).
    public static let indentStep = "  "

    /// Заголовок окна: имя чата, иначе «Context for this chat».
    public static func title(chatTitle: String) -> String {
        let trimmed = chatTitle.trimmed
        guard !trimmed.isEmpty, trimmed != Chats.defaultTitle else { return defaultTitle }
        return trimmed
    }

    /// Обрезка по лимиту символов в UTF-16 (эталон: `String.slice(0, limit)`).
    public static func clamped(_ text: String, limit: Int) -> String {
        guard limit > 0 else { return "" }
        let utf16 = text.utf16
        guard utf16.count > limit else { return text }
        return String(decoding: utf16.prefix(limit), as: UTF16.self)
    }

    /// Что уйдёт в чат при Save: обрезка пробелов и лимит (эталон: `.trim().slice(0, limit)`).
    public static func savedText(_ raw: String, limit: Int) -> String {
        clamped(raw.trimmed, limit: limit)
    }

    /// Счётчик «0 / 16,000» (единицы UTF-16, как `String.length` в JS).
    public static func counter(text: String, limit: Int) -> ContextCounter {
        ContextCounter(text: clamped(text, limit: limit), limit: Endpoints.contextLimit(limit))
    }

    /// Влезет ли вставка/замена в лимит (аналог `maxlength` у `textarea`).
    public static func canReplace(currentLength: Int, rangeLength: Int, replacementLength: Int, limit: Int) -> Bool {
        let next = currentLength - rangeLength + replacementLength
        return next <= max(0, limit)
    }

    /// Tab / Shift-Tab по выделенным строкам (эталон: `indentContext`).
    /// Вправо — два пробела к каждой строке; влево — снять таб или до двух пробелов.
    public static func indenting(_ block: String, shift: Bool) -> String {
        block.split(separator: "\n", omittingEmptySubsequences: false)
            .map { raw in
                let line = String(raw)
                if shift {
                    if line.hasPrefix("\t") { return String(line.dropFirst()) }
                    if line.hasPrefix("  ") { return String(line.dropFirst(2)) }
                    if line.hasPrefix(" ") { return String(line.dropFirst()) }
                    return line
                }
                return indentStep + line
            }
            .joined(separator: "\n")
    }
}

/// Окно вопросов интервьюера (эталон: `#questions-modal` + `openQuestions`/`copyQuestions`).
public enum QuestionsSheet {
    public static let defaultTitle = "Interviewer questions"
    public static let emptyMessage = "No interviewer questions in this chat yet."

    /// «Interviewer questions (N)», а при пустом списке — без числа.
    public static func title(count: Int) -> String {
        count > 0 ? "\(defaultTitle) (\(count))" : defaultTitle
    }

    /// Список вопросов чата (сообщения пользователя + реплики памяти, без повторов).
    public static func items(messages: [ChatMessage], turns: [ChatTurn]) -> [String] {
        TranscriptModel.interviewerQuestions(messages: messages, turns: turns)
    }

    /// Текст для буфера обмена: «1. …» с переводом строки.
    public static func copyText(_ questions: [String]) -> String {
        TranscriptModel.questionsPlain(questions)
    }

    /// Уведомление после копирования (или пустого списка).
    public static func copyNotice(count: Int) -> String {
        switch count {
        case 0: return emptyMessage
        case 1: return "Copied 1 question"
        default: return "Copied \(count) questions"
        }
    }
}

/// Строка подсказки: клавиши (чипы) и описание (эталон: `.hint dl`).
public struct HintRow: Equatable, Sendable {
    public var keys: [String]
    public var text: String

    public init(keys: [String], text: String) {
        self.keys = keys
        self.text = text
    }
}

/// Подсказка на пустом экране (эталон: `.hint` в `#output`, пока в чате нет сообщений).
public enum Hint {
    public static let title = "Ready when you are"

    /// Строки подсказки; комбинации берутся из биндингов (по умолчанию — `HotkeyDefaults`).
    public static func rows(bindings: [HotkeyAction: HotkeySpec] = HotkeyDefaults.bindings) -> [HintRow] {
        func keys(_ actions: HotkeyAction...) -> [String] {
            actions.compactMap { bindings[$0]?.displayString }.filter { !$0.isEmpty }
        }
        return [
            HintRow(keys: keys(.live), text: "Live listen to the interviewer, then answer"),
            HintRow(keys: keys(.recordNow), text: "Record once, then answer"),
            HintRow(keys: keys(.screenshot), text: "Read the screen and answer"),
            HintRow(keys: keys(.focusInput), text: "Type a question, then Send or Enter"),
            HintRow(keys: keys(.clear), text: "Clear this chat"),
            HintRow(keys: keys(.clickThrough, .opacityDown, .opacityUp), text: "Click-through · opacity"),
            HintRow(keys: keys(.toggleOverlay, .quit), text: "Show / hide · quit"),
        ]
    }
}
