import Foundation
import Testing
@testable import ChikiBamCore

@Suite("TranscriptModel")
struct TranscriptModelTests {

    // MARK: - Вопрос и ответ

    @Test("ask добавляет вопрос и возвращает запись для чата")
    func askAddsUser() {
        var model = TranscriptModel()
        let append = model.ask("  What is TCP?  ")
        #expect(append == ChatAppend(kind: .user, text: "What is TCP?"))
        #expect(model.items == [.user(text: "What is TCP?", kind: .question)])
        #expect(model.ask("   ").value == nil)
        #expect(model.items.count == 1)
        #expect(model.ask("look", kind: .screen) == ChatAppend(kind: .user, text: "look"))
        #expect(model.items.last == .user(text: "look", kind: .screen))
    }

    @Test("ask снимает служебные эмодзи через shownAsk")
    func askStripsDeviceEmoji() {
        var model = TranscriptModel()
        #expect(model.ask("🎧 What is TCP?")?.text == "What is TCP?")
        #expect(model.ask("🎤\u{FE0F} Как дела?", kind: .live)?.text == "Как дела?")
    }

    @Test("answerStarted → delta → completed: полный цикл стрима")
    func streamLifecycle() {
        var model = TranscriptModel()
        model.ask("What is TCP?")
        model.answerStarted(id: 1, question: "What is TCP?")

        #expect(model.streamingID == 1)
        guard case .bot(let started) = model.items.last else {
            Issue.record("expected bot item")
            return
        }
        #expect(started.state == .streaming)
        #expect(started.raw.isEmpty)
        #expect(started.displayText == "")
        #expect(started.question == "What is TCP?")

        #expect(model.delta(id: 1, text: "TCP is ") == true)
        #expect(model.delta(id: 1, text: "a protocol.") == true)
        #expect(model.delta(id: 99, text: "ghost") == false)   // чужой id
        #expect(model.delta(id: 1, text: "") == false)

        guard case .bot(let streaming) = model.items.last else {
            Issue.record("expected bot item")
            return
        }
        #expect(streaming.raw == "TCP is a protocol.")
        #expect(streaming.displayText == "TCP is a protocol.")
        #expect(streaming.state == .streaming)

        let append = model.completed(id: 1)
        #expect(append == ChatAppend(kind: .bot, text: "TCP is a protocol."))
        #expect(model.streamingID == nil)
        guard case .bot(let done) = model.items.last else {
            Issue.record("expected bot item")
            return
        }
        #expect(done.state == .done)
        #expect(done.retryable == false)
    }

    @Test("completed: пустой ответ не попадает в чат")
    func completedEmpty() {
        var model = TranscriptModel()
        model.answerStarted(id: 1, question: "Q")
        #expect(model.completed(id: 1) == nil)
        guard case .bot(let answer) = model.items.last else {
            Issue.record("expected bot item")
            return
        }
        #expect(answer.state == .done)
        #expect(model.completed(id: 42) == nil)
    }

    @Test("completed с финальным текстом перетирает накопленное")
    func completedWithFinalText() {
        var model = TranscriptModel()
        model.answerStarted(id: 1, question: "Q")
        model.delta(id: 1, text: "part")
        let append = model.completed(id: 1, text: "part and rest")
        #expect(append == ChatAppend(kind: .bot, text: "part and rest"))
        #expect(model.botAnswer(id: 1)?.raw == "part and rest")
    }

    @Test("solution отделяется от say и отдаётся lastSolution")
    func solutionSplit() {
        var model = TranscriptModel()
        model.answerStarted(id: 1, question: "Напишите функцию")
        model.delta(id: 1, text: "План: проверяем входы.\n\n<<<SOLUT")
        #expect(model.lastSolution == nil)
        model.delta(id: 1, text: "ION>>>\nfunc f() {}")
        #expect(model.completed(id: 1) == ChatAppend(kind: .bot, text: "План: проверяем входы.\n\n<<<SOLUTION>>>\nfunc f() {}"))

        let answer = model.botAnswer(id: 1)
        #expect(answer?.say == "План: проверяем входы.")
        #expect(answer?.solution == "func f() {}")
        #expect(answer?.displayText == "План: проверяем входы.")
        #expect(model.lastSolution == "func f() {}")
    }

    @Test("Только решение: displayText — заглушка эталона")
    func solutionOnlyPlaceholder() {
        var model = TranscriptModel()
        model.answerStarted(id: 1, question: "Q")
        model.delta(id: 1, text: "<<<SOLUTION>>>\ncode()")
        let answer = model.botAnswer(id: 1)
        #expect(answer?.say == "")
        #expect(answer?.displayText == TranscriptModel.solutionPlaceholder)
        #expect(model.lastSolution == "code()")
    }

    // MARK: - Ошибки и Retry

    @Test("Оборванный стрим с частью текста: сообщение остаётся с Retry")
    func failedWithPartial() {
        var model = TranscriptModel()
        model.answerStarted(id: 1, question: "What is TCP?")
        model.delta(id: 1, text: "TCP is")
        let append = model.failed(id: 1, message: "Couldn't finish this answer", retryable: true)

        #expect(append == ChatAppend(kind: .bot, text: "TCP is"))
        #expect(model.streamingID == nil)
        guard case .bot(let answer) = model.items.last else {
            Issue.record("expected bot item")
            return
        }
        #expect(answer.state == .failed)
        #expect(answer.retryable == true)
        #expect(answer.raw == "TCP is")
        #expect(model.retry(id: 1) == "What is TCP?")
    }

    @Test("Ошибка до первого текста: сообщение убирается, ошибка с вопросом для Retry")
    func failedBeforeStart() {
        var model = TranscriptModel()
        model.ask("What is TCP?")
        model.answerStarted(id: 1, question: "What is TCP?")
        let append = model.failed(id: 1, message: "The answer didn't start in time. Try again.", retryable: true)

        #expect(append == ChatAppend(kind: .error, text: "The answer didn't start in time. Try again."))
        #expect(model.items.count == 2)
        #expect(model.items[1] == .error(text: "The answer didn't start in time. Try again.", retryQuestion: "What is TCP?"))
        #expect(model.botAnswer(id: 1) == nil)
        #expect(model.retry(id: 1) == nil)
        #expect(model.streamingID == nil)
    }

    @Test("Не retryable ошибка: error без Retry; неизвестный id — просто ошибка")
    func failedNotRetryable() {
        var model = TranscriptModel()
        model.answerStarted(id: 1, question: "Q")
        model.delta(id: 1, text: "part")
        let append = model.failed(id: 1, message: "That API key was rejected.", retryable: false)
        #expect(append == ChatAppend(kind: .error, text: "That API key was rejected."))
        #expect(model.botAnswer(id: 1) == nil)
        #expect(model.items == [.error(text: "That API key was rejected.", retryQuestion: nil)])

        let unknown = model.failed(id: 77, message: "boom")
        #expect(unknown == ChatAppend(kind: .error, text: "boom"))
        #expect(model.items.last == .error(text: "boom", retryQuestion: nil))
    }

    @Test("retry возвращает вопрос только у bot-элементов")
    func retryLookup() {
        var model = TranscriptModel()
        #expect(model.retry(id: 1) == nil)
        model.answerStarted(id: 1, question: "  Walk me through a time you  ")
        #expect(model.retry(id: 1) == "Walk me through a time you")
        model.delta(id: 1, text: "ok")
        model.completed(id: 1)
        #expect(model.retry(id: 1) == "Walk me through a time you")
    }

    @Test("Два параллельных ответа: дельты идут по своим id")
    func concurrentAnswers() {
        var model = TranscriptModel()
        model.answerStarted(id: 1, question: "first")
        model.answerStarted(id: 2, question: "second")
        model.delta(id: 1, text: "A")
        model.delta(id: 2, text: "B")
        model.completed(id: 1)
        model.delta(id: 2, text: "C")
        model.completed(id: 2)
        #expect(model.botAnswer(id: 1)?.raw == "A")
        #expect(model.botAnswer(id: 2)?.raw == "BC")
        #expect(model.streamingID == nil)
    }

    // MARK: - Жизненный цикл

    @Test("clear очищает транскрипт, нумерация продолжается")
    func clearKeepsSerial() {
        var model = TranscriptModel()
        model.ask("Q")
        model.answerStarted(id: 5, question: "Q")
        model.delta(id: 5, text: "x")
        model.completed(id: 5)
        model.setStatus("Thinking…")
        model.clear()
        #expect(model.items.isEmpty)
        #expect(model.streamingID == nil)
        #expect(model.currentStatus == nil)
        #expect(model.lastSolution == nil)
    }

    @Test("load(chat:) восстанавливает сообщения, заголовок решения и куски решения")
    func loadChat() {
        let chat = Chat(
            id: "c1",
            messages: [
                ChatMessage(kind: .user, text: "🎧 What is TCP?"),
                ChatMessage(kind: .bot, text: "TCP — протокол."),
                ChatMessage(kind: .user, text: "Напишите функцию"),
                ChatMessage(kind: .bot, text: "План.\n\n<<<SOLUTION>>>\nfunc f() {}"),
                ChatMessage(kind: .error, text: "That API key was rejected."),
            ]
        )
        var model = TranscriptModel()
        model.load(chat: chat)

        #expect(model.items.count == 5)
        #expect(model.items[0] == .user(text: "What is TCP?", kind: .question))
        guard case .bot(let first) = model.items[1] else {
            Issue.record("expected bot")
            return
        }
        #expect(first.state == .done)
        #expect(first.id < 0)
        #expect(first.question == "")
        #expect(first.retryable == false)
        #expect(first.displayText == "TCP — протокол.")
        #expect(first.solution == "")

        guard case .bot(let second) = model.items[3] else {
            Issue.record("expected bot")
            return
        }
        #expect(second.say == "План.")
        #expect(second.solution == "func f() {}")
        #expect(model.items[4] == .error(text: "That API key was rejected.", retryQuestion: nil))
        #expect(model.lastSolution == "func f() {}")
        #expect(model.streamingID == nil)
        #expect(model.retry(id: first.id) == nil)   // у восстановленных Retry нет
    }

    @Test("load(chat:) без решения — lastSolution nil; повторная загрузка заменяет")
    func loadResetsState() {
        var model = TranscriptModel()
        model.setStatus("old")
        model.hold("held")
        var chat = Chat(id: "c", messages: [ChatMessage(kind: .user, text: "Q1")])
        model.load(chat: chat)
        #expect(model.items.count == 1)
        #expect(model.currentStatus == nil)
        #expect(model.heldText == nil)

        chat.messages = [ChatMessage(kind: .bot, text: "<<<SOLUTION>>>\nonly code")]
        model.load(chat: chat)
        guard case .bot(let answer) = model.items[0] else {
            Issue.record("expected bot")
            return
        }
        #expect(answer.displayText == TranscriptModel.solutionPlaceholder)
        #expect(model.lastSolution == "only code")
    }

    // MARK: - Live: held, skipped, статусы

    @Test("held заменяется на месте и снимается")
    func heldFlow() {
        var model = TranscriptModel()
        model.ask("Что такое mutex?", kind: .live)
        model.hold("So walk me through")
        #expect(model.heldText == "So walk me through")
        #expect(model.items.last == .held(text: "So walk me through"))

        model.hold("So walk me through a time you")
        #expect(model.heldText == "So walk me through a time you")
        #expect(model.items.filter { if case .held = $0 { return true }; return false }.count == 1)

        model.clearHeld()
        #expect(model.heldText == nil)
        model.clearHeld()   // повторно — не ошибка
        #expect(model.items == [.user(text: "Что такое mutex?", kind: .live)])
    }

    @Test("skip добавляет реплику без ответа и запись в чат")
    func skipAddsItem() {
        var model = TranscriptModel()
        let append = model.skip("🎧 We are a big company", reason: "No answer needed")
        #expect(append == ChatAppend(kind: .user, text: "We are a big company"))
        #expect(model.items == [.skipped(text: "We are a big company", reason: "No answer needed")])
    }

    @Test("Статус один: заменяется и убирается")
    func statusFlow() {
        var model = TranscriptModel()
        #expect(model.currentStatus == nil)
        model.setStatus("Thinking…")
        #expect(model.currentStatus == "Thinking…")
        model.setStatus("  Groq free limit reached — retrying in 5s…  ")
        #expect(model.currentStatus == "Groq free limit reached — retrying in 5s…")
        #expect(model.items.count == 1)
        model.setStatus("   ")
        #expect(model.currentStatus == nil)
        #expect(model.items.isEmpty)
        model.setStatus("a")
        model.setStatus(nil)
        #expect(model.items.isEmpty)
    }

    @Test("Статус не мешает ответу и держится в конце")
    func statusWithAnswer() {
        var model = TranscriptModel()
        model.ask("Q")
        model.answerStarted(id: 1, question: "Q")
        model.setStatus("Thinking…")
        model.delta(id: 1, text: "ok")
        #expect(model.completed(id: 1) == ChatAppend(kind: .bot, text: "ok"))
        model.setStatus(nil)
        #expect(model.items.count == 2)
        #expect(model.currentStatus == nil)
    }

    // MARK: - shownAsk / titleFrom

    @Test("shownAsk снимает служебные и любые ведущие эмодзи")
    func shownAskVariants() {
        #expect(TranscriptModel.shownAsk("What is TCP?") == "What is TCP?")
        #expect(TranscriptModel.shownAsk("🎧 What is TCP?") == "What is TCP?")
        #expect(TranscriptModel.shownAsk("🎤\u{FE0F}  Hello") == "Hello")
        #expect(TranscriptModel.shownAsk("🖥️Read the screen") == "Read the screen")
        #expect(TranscriptModel.shownAsk("🎧🎤🖥 mixed") == "mixed")
        #expect(TranscriptModel.shownAsk("😀 Привет") == "Привет")
        #expect(TranscriptModel.shownAsk("\u{FFFD} broken half") == "broken half")
        #expect(TranscriptModel.shownAsk("🎧") == "")
        #expect(TranscriptModel.shownAsk("") == "")
        // Эмодзи в середине не трогаем.
        #expect(TranscriptModel.shownAsk("hi 😀 there") == "hi 😀 there")
    }

    @Test("titleFrom: 42 символа, схлопнутые пробелы, заглушки")
    func titleFrom() {
        #expect(TranscriptModel.titleFrom("What is TCP?") == "What is TCP?")
        #expect(TranscriptModel.titleFrom("  What\n is\tTCP?  ") == "What is TCP?")
        #expect(TranscriptModel.titleFrom("🎧 What is TCP?") == "What is TCP?")
        #expect(TranscriptModel.titleFrom("") == "")
        #expect(TranscriptModel.titleFrom("   ") == "")
        #expect(TranscriptModel.titleFrom("Reading screen…") == "")
        #expect(TranscriptModel.titleFrom("🎧 Reading screen…") == "")

        let long = String(repeating: "a", count: 60)
        let title = TranscriptModel.titleFrom(long)
        #expect(title == String(repeating: "a", count: 42) + "…")
        #expect(title.count == 43)

        let exactly = String(repeating: "b", count: 42)
        #expect(TranscriptModel.titleFrom(exactly) == exactly)
        #expect(TranscriptModel.titleFrom(exactly + "c") == exactly + "…")
    }

    // MARK: - interviewerQuestions / questionsPlain / ContextCounter

    @Test("interviewerQuestions: сообщения чата, затем реплики памяти, без повторов")
    func interviewerQuestions() {
        let messages: [ChatMessage] = [
            ChatMessage(kind: .user, text: "🎧 What is TCP?"),
            ChatMessage(kind: .bot, text: "TCP is a protocol."),
            ChatMessage(kind: .user, text: "  What is   TCP?  "),     // дубль (пробелы/регистр)
            ChatMessage(kind: .user, text: "Reading screen…"),
            ChatMessage(kind: .user, text: "Что такое mutex?"),
        ]
        let turns: [ChatTurn] = [
            ChatTurn(role: "me", text: "my own question"),
            ChatTurn(role: "interviewer", text: "WHAT IS TCP?"),       // дубль иной регистр
            ChatTurn(role: "interviewer", text: "А что такое каналы?"),
        ]
        let questions = TranscriptModel.interviewerQuestions(messages: messages, turns: turns)
        #expect(questions == ["What is TCP?", "Что такое mutex?", "А что такое каналы?"])
    }

    @Test("interviewerQuestions: пусто и только пробелы пропускаются")
    func interviewerQuestionsEmpty() {
        let messages: [ChatMessage] = [
            ChatMessage(kind: .user, text: "   "),
            ChatMessage(kind: .user, text: "Reading screen…"),
            ChatMessage(kind: .error, text: "error line"),
        ]
        #expect(TranscriptModel.interviewerQuestions(messages: messages, turns: []).isEmpty)
        #expect(TranscriptModel.interviewerQuestions(messages: [], turns: [ChatTurn(role: "me", text: "x")]).isEmpty)
    }

    @Test("questionsPlain нумерует с единицы")
    func questionsPlain() {
        #expect(TranscriptModel.questionsPlain([]) == "")
        #expect(TranscriptModel.questionsPlain(["a", "b"]) == "1. a\n2. b")
        #expect(TranscriptModel.questionsPlain(["один"]) == "1. один")
    }

    @Test("ContextCounter: счёт, формат en-US, порог длинного, эмодзи как в JS")
    func contextCounter() {
        let short = ContextCounter(text: "hello", limit: 16000)
        #expect(short.count == 5)
        #expect(short.limit == 16000)
        #expect(short.label == "5 / 16,000")
        #expect(short.isLong == false)

        let long = ContextCounter(text: String(repeating: "x", count: 4001), limit: 4_000_000)
        #expect(long.isLong == true)
        #expect(long.label == "4,001 / 4,000,000")

        // Ровно 4000 — ещё не длинный (строгое >, как в эталоне).
        #expect(ContextCounter(text: String(repeating: "x", count: 4000), limit: 16000).isLong == false)

        // Эмодзи = 2 единицы UTF-16 (как String.length в JS).
        #expect(ContextCounter(text: "😀", limit: 16000).count == 2)
        #expect(ContextCounter(text: "", limit: 500).label == "0 / 500")

        #expect(ContextCounter.grouped(0) == "0")
        #expect(ContextCounter.grouped(999) == "999")
        #expect(ContextCounter.grouped(1000) == "1,000")
        #expect(ContextCounter.grouped(1234567) == "1,234,567")
    }

    @Test("dismissRetry снимает кнопку у ответа и у ошибки")
    func dismissRetry() {
        var model = TranscriptModel()
        model.answerStarted(id: 1, question: "What is TCP?")
        model.delta(id: 1, text: "partial")
        model.failed(id: 1, message: "Couldn't finish this answer", retryable: true)
        #expect(model.botAnswer(id: 1)?.retryable == true)
        #expect(model.retry(id: 1) == "What is TCP?")

        model.dismissRetry(id: 1)
        #expect(model.botAnswer(id: 1)?.retryable == false)
        #expect(model.botAnswer(id: 1)?.state == .failed)
        #expect(model.botAnswer(id: 1)?.raw == "partial")
        // Вопрос для повтора сохраняется.
        #expect(model.retry(id: 1) == "What is TCP?")

        model.answerStarted(id: 2, question: "And UDP?")
        model.failed(id: 2, message: "The answer didn't start in time. Try again.", retryable: true)
        #expect(model.items.contains { if case .error(_, let retry) = $0 { return retry == "And UDP?" }; return false })

        model.dismissRetry(question: "And UDP?")
        #expect(!model.items.contains { if case .error(_, let retry) = $0 { return retry == "And UDP?" }; return false })
        #expect(model.items.contains { if case .error(let text, _) = $0 { return text.contains("didn't start in time") }; return false })
    }
}

private extension Optional {
    /// Хелпер для читаемых проверок `nil` в #expect.
    var value: Wrapped? { self }
}
