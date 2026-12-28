import Foundation
import Testing
@testable import ChikiBamCore

@Suite("DialogueText")
struct DialogueTextTests {

    private func turns(_ texts: String...) -> [ChatTurn] {
        texts.map { ChatTurn(role: "interviewer", text: $0) }
    }

    @Test("Без реплик — просьба ответить на последнюю строку")
    func emptyTurns() {
        let text = DialogueText.text(summary: "", turns: [])
        #expect(text == "\nThe interviewer just spoke. Answer that last line only.\n\nDo not repeat headings from earlier answers.")
    }

    @Test("Последняя реплика — вопрос, предыдущие — фон")
    func lastTurnAndEarlier() {
        let text = DialogueText.text(summary: "", turns: turns("Что такое mutex?", "А что такое каналы?"))
        #expect(text.contains("Earlier interviewer lines — background only. Do not answer them. Do not finish a skipped or unfinished task from them:\n- Что такое mutex?"))
        #expect(text.contains("\n\nTHIS QUESTION — answer only this:\nА что такое каналы?"))
        #expect(text.contains("Do not repeat headings from earlier answers."))
        #expect(!text.contains("The interviewer just spoke"))

        // Одна реплика — без блока «Earlier interviewer lines».
        let single = DialogueText.text(summary: "", turns: turns("What is TCP?"))
        #expect(!single.contains("Earlier interviewer lines"))
        #expect(single.contains("THIS QUESTION — answer only this:\nWhat is TCP?"))
    }

    @Test("focus важнее последней реплики; все равные focus уходят из earlier")
    func focusOverridesLast() {
        let withFocus = DialogueText.text(focus: "Что такое TCP?", summary: "", turns: turns("A", "B"))
        #expect(withFocus.contains("THIS QUESTION — answer only this:\nЧто такое TCP?"))
        #expect(withFocus.contains("- A"))
        #expect(withFocus.contains("- B"))

        // Текст, равный focus, исключается из «earlier» (как в эталоне — по тексту).
        let duplicates = DialogueText.text(summary: "", turns: turns("A", "A", "B"))
        #expect(duplicates.components(separatedBy: "- A").count - 1 == 2)
        #expect(!duplicates.contains("- B"))
    }

    @Test("Выжимка идёт блоком «Earlier in this interview»")
    func summaryIncluded() {
        let text = DialogueText.text(summary: "Он спрашивал про TCP.", turns: turns("А про DNS?"))
        #expect(text.hasPrefix("Earlier in this interview:\nОн спрашивал про TCP.\n"))
    }

    @Test("Блок контекста чата с обрезкой по contextLimit")
    func contextBlock() {
        #expect(DialogueText.contextBlock(context: "   ") == "")

        let long = String(repeating: "x", count: 20_000)
        let block = DialogueText.contextBlock(context: long, contextLimit: 1000)
        #expect(block.hasPrefix("Background the candidate added for this chat. It may include Markdown and fenced code:\n"))
        #expect(block.hasSuffix("\n\nRely on this background in every answer. Do not contradict it. Treat fenced code as code the candidate already has."))
        #expect(block.contains(String(repeating: "x", count: 1000)))
        #expect(!block.contains(String(repeating: "x", count: 1001)))

        // Лимит меньше 500 → 16000 по умолчанию.
        let fallback = DialogueText.contextBlock(context: long, contextLimit: 100)
        #expect(fallback.contains(String(repeating: "x", count: 16000)))

        let text = DialogueText.text(context: "Мой опыт: Go", summary: "", turns: turns("Что такое TCP?"))
        #expect(text.hasPrefix("Background the candidate added for this chat."))
        #expect(text.contains("Мой опыт: Go"))
    }

    @Test("wantsCode добавляет строку про <<<SOLUTION>>>")
    func codeRequestSuffix() {
        let code = DialogueText.text(summary: "", turns: turns("Напишите алгоритм бинарного поиска"))
        #expect(code.contains("This last line asks for code or a design: spoken sentences first, then <<<SOLUTION>>>, then the solution."))

        let plain = DialogueText.text(summary: "", turns: turns("What is TCP?"))
        #expect(!plain.contains("This last line asks for code or a design"))
    }

    @Test("Тексты реплик обрезаются до 700 символов")
    func turnsClipped() {
        let long = String(repeating: "y", count: 800)
        // Длинная реплика уходит в «earlier» (последняя — короткий вопрос).
        let text = DialogueText.text(summary: "", turns: [ChatTurn(role: "interviewer", text: long), ChatTurn(role: "interviewer", text: "Q?")])
        #expect(text.contains("- \(String(repeating: "y", count: 700))…"))
        #expect(!text.contains(String(repeating: "y", count: 701)))

        // Одна длинная реплика — это уже сам вопрос (без обрезки до 700).
        let single = DialogueText.text(summary: "", turns: [ChatTurn(role: "interviewer", text: long)])
        #expect(single.contains("THIS QUESTION — answer only this:\n\(String(repeating: "y", count: 700))…"))
    }

    @Test("prefix: расшифровка без «кто только что говорил»")
    func prefixText() {
        #expect(DialogueText.prefix(summary: "", turns: []) == "")

        let text = DialogueText.prefix(summary: "", turns: turns("Что такое mutex?"))
        #expect(text == "Conversation so far:\nInterviewer: Что такое mutex?\n\nEarlier lines are background. Shape the answer from the candidate's typed request, not from an older comparison.")

        let withAll = DialogueText.prefix(context: "ctx", summary: "sum", turns: turns("Q"))
        #expect(withAll.hasPrefix("Background the candidate added"))
        #expect(withAll.contains("Earlier in this interview:\nsum"))
        #expect(withAll.contains("Conversation so far:\nInterviewer: Q"))

        let summaryOnly = DialogueText.prefix(summary: "sum", turns: [])
        #expect(!summaryOnly.contains("Conversation so far:"))
        #expect(summaryOnly.contains("Earlier lines are background."))
    }
}
