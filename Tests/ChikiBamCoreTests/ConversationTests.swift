import Foundation
import Testing
@testable import ChikiBamCore

@Suite("Conversation")
struct ConversationTests {
    // MARK: - Блоки из модели

    @Test("Блоки: по одному на элемент транскрипта, все виды")
    func blocksFromModel() {
        var model = TranscriptModel()
        #expect(model.conversationBlocks.isEmpty)

        model.ask("What is TCP?")
        #expect(model.conversationBlocks == [.user(text: "What is TCP?", kind: .question)])

        model.answerStarted(id: 1, question: "What is TCP?")
        #expect(model.conversationBlocks.count == 2)
        #expect(model.conversationBlocks[1] == .bot(id: 1, raw: "", state: .streaming, retryable: false))

        model.delta(id: 1, text: "TCP is a protocol.")
        #expect(model.conversationBlocks[1] == .bot(id: 1, raw: "TCP is a protocol.", state: .streaming, retryable: false))

        model.completed(id: 1)
        #expect(model.conversationBlocks[1] == .bot(id: 1, raw: "TCP is a protocol.", state: .done, retryable: false))

        model.hold("So tell me about")
        #expect(model.conversationBlocks.last == .held(text: "So tell me about"))

        model.clearHeld()
        model.skip("We are a big company", reason: "No answer needed")
        #expect(model.conversationBlocks.last == .skipped(text: "We are a big company", reason: "No answer needed"))

        model.answerStarted(id: 2, question: "And UDP?")
        model.failed(id: 2, message: "The answer didn't start in time. Try again.", retryable: true)
        #expect(model.conversationBlocks.last == .error(text: "The answer didn't start in time. Try again.", retryQuestion: "And UDP?"))

        model.setStatus("Thinking…")
        #expect(model.conversationBlocks.last == .status(text: "Thinking…"))
    }

    @Test("Блоки: вопрос со скриншота сохраняет вид, оборванный ответ — retryable")
    func blocksKeepFlags() {
        var model = TranscriptModel()
        model.ask("Reading screen…", kind: .screen)
        #expect(model.conversationBlocks == [.user(text: "Reading screen…", kind: .screen)])

        model.answerStarted(id: 1, question: "Explain closures")
        model.delta(id: 1, text: "A closure captures")
        model.failed(id: 1, message: "Couldn't finish this answer", retryable: true)
        #expect(model.conversationBlocks.last == .bot(
            id: 1,
            raw: "A closure captures",
            state: .failed,
            retryable: true
        ))
    }

    // MARK: - Дифф хвоста

    @Test("tailStart: без изменений → nil")
    func diffNoChange() {
        let blocks: [ConversationBlock] = [
            .user(text: "Q", kind: .question),
            .bot(id: 1, raw: "A", state: .done, retryable: false),
        ]
        #expect(ConversationDiff.tailStart(previous: blocks, current: blocks) == nil)
        #expect(ConversationDiff.tailStart(previous: [], current: []) == nil)
    }

    @Test("tailStart: стрим меняет только последний блок")
    func diffStreaming() {
        let user: ConversationBlock = .user(text: "What is TCP?", kind: .question)
        let streaming = ConversationDiff.tailStart(
            previous: [user, .bot(id: 1, raw: "TCP is", state: .streaming, retryable: false)],
            current: [user, .bot(id: 1, raw: "TCP is a protocol.", state: .streaming, retryable: false)]
        )
        #expect(streaming == 1)

        // Первый блок не сдвигается даже при появлении второго вопроса.
        let appended = ConversationDiff.tailStart(
            previous: [user, .bot(id: 1, raw: "A", state: .done, retryable: false)],
            current: [
                user,
                .bot(id: 1, raw: "A", state: .done, retryable: false),
                .user(text: "And UDP?", kind: .question),
            ]
        )
        #expect(appended == 2)
    }

    @Test("tailStart: статус добавился/убрался — перерисовывается только хвост")
    func diffStatus() {
        let bot: ConversationBlock = .bot(id: 1, raw: "TCP", state: .streaming, retryable: false)
        let added = ConversationDiff.tailStart(
            previous: [bot],
            current: [bot, .status(text: "Thinking…")]
        )
        #expect(added == 1)

        let removed = ConversationDiff.tailStart(
            previous: [bot, .status(text: "Thinking…")],
            current: [bot]
        )
        #expect(removed == 1)

        // Смена статуса — тот же индекс.
        let changed = ConversationDiff.tailStart(
            previous: [bot, .status(text: "Thinking…")],
            current: [bot, .status(text: "Groq free limit reached — retrying in 12s…")]
        )
        #expect(changed == 1)
    }

    @Test("tailStart: полная смена (другой чат, очистка) → 0")
    func diffFull() {
        let first: [ConversationBlock] = [
            .user(text: "Old question", kind: .question),
            .bot(id: 1, raw: "Old answer", state: .done, retryable: false),
        ]
        let other: [ConversationBlock] = [
            .user(text: "New question", kind: .question),
        ]
        #expect(ConversationDiff.tailStart(previous: first, current: other) == 0)
        #expect(ConversationDiff.tailStart(previous: first, current: []) == 0)
        #expect(ConversationDiff.tailStart(previous: [], current: first) == 0)
    }

    // MARK: - Тексты и действия блоков

    @Test("copyText: ответ копирует talk-часть, частичный маркер не попадает")
    func copyText() {
        #expect(ConversationBlock.user(text: "What is TCP?", kind: .question).copyText == "What is TCP?")
        #expect(ConversationBlock.skipped(text: "line", reason: "No answer needed").copyText == "line")
        #expect(ConversationBlock.held(text: "So tell me").copyText == "So tell me")
        #expect(ConversationBlock.error(text: "boom", retryQuestion: nil).copyText == "boom")
        #expect(ConversationBlock.status(text: "Thinking…").copyText == nil)

        let done = ConversationBlock.bot(id: 1, raw: "Say this.\n<<<SOLUTION>>>\ncode here", state: .done, retryable: false)
        #expect(done.copyText == "Say this.")

        // Недосказанный маркер прячется (`AnswerSplit.stripPartialMark`).
        let partial = ConversationBlock.bot(id: 1, raw: "hello <<<SOLUT", state: .streaming, retryable: false)
        #expect(partial.copyText == "hello")

        // Только решение — копируем решение, пустой ответ — нечего копировать.
        let solutionOnly = ConversationBlock.bot(id: 1, raw: "<<<SOLUTION>>>\nlet x = 1", state: .done, retryable: false)
        #expect(solutionOnly.copyText == "let x = 1")
        let empty = ConversationBlock.bot(id: 1, raw: "", state: .streaming, retryable: false)
        #expect(empty.copyText == nil)
    }

    @Test("answerAction: «Answer» только у skipped и ошибки с вопросом")
    func answerActions() {
        #expect(ConversationBlock.skipped(text: "We are a big company", reason: "No answer needed").answerAction
            == .answer(question: "We are a big company"))
        #expect(ConversationBlock.error(text: "timeout", retryQuestion: "And UDP?").answerAction
            == .answer(question: "And UDP?"))
        #expect(ConversationBlock.error(text: "timeout", retryQuestion: nil).answerAction == nil)
        #expect(ConversationBlock.held(text: "So tell me").answerAction == nil)
        #expect(ConversationBlock.user(text: "Q", kind: .question).answerAction == nil)
        #expect(ConversationBlock.bot(id: 1, raw: "A", state: .failed, retryable: true).answerAction == nil)
    }

    @Test("retryAction: «Answer» у оборванного ответа с частью текста")
    func retryActions() {
        #expect(ConversationBlock.bot(id: 7, raw: "part", state: .failed, retryable: true).retryAction
            == .retry(id: 7))
        #expect(ConversationBlock.bot(id: 7, raw: "part", state: .failed, retryable: false).retryAction == nil)
        #expect(ConversationBlock.bot(id: 7, raw: "full", state: .done, retryable: true).retryAction == nil)
        #expect(ConversationBlock.bot(id: 7, raw: "", state: .streaming, retryable: false).retryAction == nil)
    }

    // MARK: - Ссылки-чипы

    @Test("Ссылки: round-trip retry/answer/copy")
    func linkRoundTrip() {
        let actions: [ConversationAction] = [
            .retry(id: 7),
            .answer(question: "Walk me through a time you had a conflict."),
            .answer(question: "Что такое TCP? & «кавычки» / 100% + emoji 🙂"),
            .copy(text: "TCP is a protocol.\n\n- point one\n- point two"),
        ]
        for action in actions {
            guard let url = ConversationLink.url(for: action) else {
                Issue.record("Нет URL для \(action)")
                continue
            }
            #expect(url.scheme == "chikibam")
            #expect(ConversationLink.action(from: url) == action)
        }

        let retry = ConversationLink.url(for: .retry(id: 42))
        #expect(retry?.absoluteString == "chikibam://retry/42")
    }

    @Test("Ссылки: чужие и битые URL не разбираются")
    func linkRejects() {
        #expect(ConversationLink.action(from: URL(string: "https://example.com/retry/1")!) == nil)
        #expect(ConversationLink.action(from: URL(string: "chikibam://unknown/1")!) == nil)
        #expect(ConversationLink.action(from: URL(string: "chikibam://retry/abc")!) == nil)
        #expect(ConversationLink.action(from: URL(string: "chikibam://retry/")!) == nil)
        #expect(ConversationLink.action(from: URL(string: "chikibam://answer")!) == nil)
        #expect(ConversationLink.action(from: URL(string: "chikibam://copy")!) == nil)
    }

    @Test("Ссылки: пустой текст тоже переносится")
    func linkEmptyText() {
        let copy = ConversationAction.copy(text: "")
        guard let url = ConversationLink.url(for: copy) else {
            Issue.record("Нет URL для пустого copy")
            return
        }
        #expect(ConversationLink.action(from: url) == copy)
    }

    // MARK: - Решение (шаг 24)

    @Test("solutionText/solutionAction: чип «Solution» только у завершённого ответа с решением")
    func solutionActions() {
        let raw = "Use reversed().\n<<<SOLUTION>>>\nlet s = String(\"abc\".reversed())"

        let done = ConversationBlock.bot(id: 1, raw: raw, state: .done, retryable: false)
        #expect(done.solutionText == "let s = String(\"abc\".reversed())")
        #expect(done.solutionAction == .solution(text: "let s = String(\"abc\".reversed())"))

        // Во время стрима решения чипа ещё нет (панель открывается по событию маркера).
        let streaming = ConversationBlock.bot(id: 1, raw: raw, state: .streaming, retryable: false)
        #expect(streaming.solutionAction == nil)
        #expect(streaming.solutionText != nil)

        // Оборванный ответ с решением — чип есть (эталон: finalizeBot в ветке обрыва).
        let failed = ConversationBlock.bot(id: 1, raw: raw, state: .failed, retryable: true)
        #expect(failed.solutionAction == .solution(text: "let s = String(\"abc\".reversed())"))

        // Без маркера чипа нет.
        let plain = ConversationBlock.bot(id: 2, raw: "Just talk.", state: .done, retryable: false)
        #expect(plain.solutionText == nil)
        #expect(plain.solutionAction == nil)

        // У других видов блоков решения не бывает.
        #expect(ConversationBlock.user(text: "Q", kind: .question).solutionAction == nil)
        #expect(ConversationBlock.error(text: "boom", retryQuestion: nil).solutionAction == nil)
    }

    @Test("Ссылки: solution round-trip и чужие параметры")
    func solutionLinks() {
        let action = ConversationAction.solution(text: "```swift\nlet x = 1\n```\n\n- шаг 1\n- шаг 2")
        guard let url = ConversationLink.url(for: action) else {
            Issue.record("Нет URL для solution")
            return
        }
        #expect(url.scheme == "chikibam")
        #expect(ConversationLink.action(from: url) == action)
        #expect(ConversationLink.action(from: URL(string: "chikibam://solution")!) == nil)
        #expect(ConversationLink.action(from: URL(string: "chikibam://solution?x=1")!) == nil)
    }
}
