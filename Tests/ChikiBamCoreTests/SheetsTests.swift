import Foundation
import Testing
@testable import ChikiBamCore

@Suite("ContextSheet")
struct ContextSheetTests {
    @Test("Заголовок: имя чата или «Context for this chat»")
    func title() {
        #expect(ContextSheet.title(chatTitle: "What is TCP?") == "What is TCP?")
        #expect(ContextSheet.title(chatTitle: "  What is TCP? ") == "What is TCP?")
        #expect(ContextSheet.title(chatTitle: "New chat") == ContextSheet.defaultTitle)
        #expect(ContextSheet.title(chatTitle: "") == ContextSheet.defaultTitle)
        #expect(ContextSheet.title(chatTitle: "   ") == ContextSheet.defaultTitle)
        #expect(ContextSheet.defaultTitle == "Context for this chat")
    }

    @Test("clamped: обрезка по UTF-16, как slice(0, limit)")
    func clamped() {
        #expect(ContextSheet.clamped("abcdef", limit: 4) == "abcd")
        #expect(ContextSheet.clamped("abc", limit: 10) == "abc")
        #expect(ContextSheet.clamped("abc", limit: 0) == "")
        #expect(ContextSheet.clamped("", limit: 5) == "")

        // Эмодзи — два UTF-16 юнита: предел 3 режет второй пополам (как JS).
        let cut = ContextSheet.clamped("ab😀c", limit: 3)
        #expect(cut.utf16.count == 3)
        #expect(cut.hasPrefix("ab"))
        #expect(ContextSheet.clamped("ab😀c", limit: 4) == "ab😀")
    }

    @Test("savedText: trim + лимит")
    func savedText() {
        #expect(ContextSheet.savedText("  role: iOS dev \n", limit: 16000) == "role: iOS dev")
        #expect(ContextSheet.savedText("  abcdef  ", limit: 4) == "abcd")
        #expect(ContextSheet.savedText("   ", limit: 16000) == "")
    }

    @Test("Счётчик: формат 0 / 16,000, UTF-16, порог 4000")
    func counter() {
        let empty = ContextSheet.counter(text: "", limit: 16000)
        #expect(empty.label == "0 / 16,000")
        #expect(!empty.isLong)

        let emoji = ContextSheet.counter(text: "😀", limit: 16000)
        #expect(emoji.count == 2)
        #expect(emoji.label == "2 / 16,000")

        let long = ContextSheet.counter(text: String(repeating: "a", count: 4001), limit: 16000)
        #expect(long.isLong)
        #expect(long.label == "4,001 / 16,000")

        let exact = ContextSheet.counter(text: String(repeating: "a", count: 4000), limit: 16000)
        #expect(!exact.isLong)

        // Лимит берётся из настроек и клампится (500…4 000 000).
        #expect(ContextSheet.counter(text: "abc", limit: 8000).label == "3 / 8,000")
        #expect(ContextSheet.counter(text: "abc", limit: 10).label == "3 / 500")
    }

    @Test("canReplace: лимит как maxlength")
    func canReplace() {
        #expect(ContextSheet.canReplace(currentLength: 10, rangeLength: 0, replacementLength: 5, limit: 16))
        #expect(!ContextSheet.canReplace(currentLength: 14, rangeLength: 0, replacementLength: 5, limit: 16))
        // Замена выделения не выходит за предел.
        #expect(ContextSheet.canReplace(currentLength: 16, rangeLength: 4, replacementLength: 4, limit: 16))
    }

    @Test("Табы: вправо — два пробела, влево — снять таб или до двух пробелов")
    func indent() {
        #expect(ContextSheet.indenting("a\nb", shift: false) == "  a\n  b")
        #expect(ContextSheet.indenting("a", shift: false) == "  a")
        #expect(ContextSheet.indenting("  a\n\tb\n c\n    d\ne", shift: true) == "a\nb\nc\n  d\ne")
        #expect(ContextSheet.indenting("", shift: true) == "")
        #expect(ContextSheet.indenting("a\n\nb", shift: false) == "  a\n  \n  b")
        #expect(ContextSheet.indentStep == "  ")
        #expect(ContextSheet.placeholder == "Role, stack, notes. Paste code inside a ``` fence.")
        #expect(ContextSheet.emptyPreview == "Nothing to preview.")
    }
}

@Suite("QuestionsSheet")
struct QuestionsSheetTests {
    @Test("Заголовок и уведомления")
    func texts() {
        #expect(QuestionsSheet.title(count: 0) == "Interviewer questions")
        #expect(QuestionsSheet.title(count: 3) == "Interviewer questions (3)")
        #expect(QuestionsSheet.title(count: 1) == "Interviewer questions (1)")
        #expect(QuestionsSheet.copyNotice(count: 0) == "No interviewer questions in this chat yet.")
        #expect(QuestionsSheet.copyNotice(count: 1) == "Copied 1 question")
        #expect(QuestionsSheet.copyNotice(count: 4) == "Copied 4 questions")
        #expect(QuestionsSheet.emptyMessage == "No interviewer questions in this chat yet.")
    }

    @Test("Список: вопросы из сообщений и памяти, без повторов")
    func items() {
        let messages = [
            ChatMessage(kind: .user, text: "What is TCP?"),
            ChatMessage(kind: .bot, text: "A transport protocol."),
            ChatMessage(kind: .error, text: "boom"),
            ChatMessage(kind: .user, text: "🎧 What is TCP?"),
            ChatMessage(kind: .user, text: "Walk me through a time you disagreed"),
            ChatMessage(kind: .user, text: "Reading screen…"),
        ]
        let turns = [
            ChatTurn(role: "me", text: "my line"),
            ChatTurn(role: "other", text: "Tell me about SQL indexes"),
            ChatTurn(role: "other", text: "tell me about sql indexes"),
        ]
        let list = QuestionsSheet.items(messages: messages, turns: turns)
        #expect(list == [
            "What is TCP?",
            "Walk me through a time you disagreed",
            "Tell me about SQL indexes",
        ])
        #expect(QuestionsSheet.copyText(list) == "1. What is TCP?\n2. Walk me through a time you disagreed\n3. Tell me about SQL indexes")
        #expect(QuestionsSheet.items(messages: [], turns: []).isEmpty)
        #expect(QuestionsSheet.copyText([]).isEmpty)
    }
}

@Suite("Hint")
struct HintTests {
    @Test("Строки подсказки: наши хоткеи и тексты эталона")
    func rows() {
        let rows = Hint.rows()
        #expect(Hint.title == "Ready when you are")
        #expect(rows.count == 7)
        #expect(rows.map(\.keys) == [
            ["⌃⌥⌘L"],
            ["⌃⌥⌘R"],
            ["⌃⌥⌘S"],
            ["⌃⌥⌘I"],
            ["⌃⌥⌘K"],
            ["⌃⌥⌘T", "⌃⌥⌘[", "⌃⌥⌘]"],
            ["⌃⌥⌘Space", "⌃⌥⌘Q"],
        ])
        #expect(rows.map(\.text) == [
            "Live listen to the interviewer, then answer",
            "Record once, then answer",
            "Read the screen and answer",
            "Type a question, then Send or Enter",
            "Clear this chat",
            "Click-through · opacity",
            "Show / hide · quit",
        ])
    }

    @Test("Подсказка следует за переопределёнными биндингами")
    func customBindings() {
        var bindings = HotkeyDefaults.bindings
        let custom = HotkeySpec(displayString: "⌘⇧L")!
        bindings[.live] = custom
        bindings[.quit] = nil
        let rows = Hint.rows(bindings: bindings)
        #expect(rows[0].keys == ["⇧⌘L"])
        #expect(rows[6].keys == ["⌃⌥⌘Space"])
    }
}
