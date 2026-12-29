import Foundation
import Testing
@testable import ChikiBamCore

/// Записанный вызов потока ответа.
struct AnswerCall: Equatable {
    var content: UserContent
    var kind: EndpointKind
    var dialogue: Bool
}

/// Поток ответа, которым управляет тест: `send`/`finish`/`fail`.
final class StreamDriver: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [AnswerCall] = []
    private var continuations: [AsyncThrowingStream<ChatStreamEvent, Error>.Continuation] = []

    func install(
        _ content: UserContent,
        _ kind: EndpointKind,
        _ dialogue: Bool
    ) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        let call = AnswerCall(content: content, kind: kind, dialogue: dialogue)
        return AsyncThrowingStream { continuation in
            lock.lock()
            recorded.append(call)
            continuations.append(continuation)
            lock.unlock()
        }
    }

    var calls: [AnswerCall] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    var callCount: Int { calls.count }

    func send(_ event: ChatStreamEvent, call: Int = -1) {
        target(call)?.yield(event)
    }

    func finish(call: Int = -1) {
        target(call)?.finish()
    }

    func fail(_ error: Error, call: Int = -1) {
        target(call)?.finish(throwing: error)
    }

    func fail(_ message: String, call: Int = -1) {
        fail(LiveTestError(message: message), call: call)
    }

    private func target(_ call: Int) -> AsyncThrowingStream<ChatStreamEvent, Error>.Continuation? {
        lock.lock()
        defer { lock.unlock() }
        guard !continuations.isEmpty else { return nil }
        let index = call < 0 ? continuations.count + call : call
        guard continuations.indices.contains(index) else { return nil }
        return continuations[index]
    }
}

/// Одноразовые запросы (gate/summarize) со сценарием ответов.
final class ScriptedCompleter: @unchecked Sendable {
    private let lock = NSLock()
    private var script: [Result<String, LiveTestError>] = []
    private var recorded: [[ChatPromptMessage]] = []
    var defaultReply = "wait"

    func push(_ reply: String) {
        lock.lock()
        script.append(.success(reply))
        lock.unlock()
    }

    func complete(_ messages: [ChatPromptMessage]) async throws -> String {
        let next = record(messages)
        return try (next ?? .success(defaultReply)).get()
    }

    private func record(_ messages: [ChatPromptMessage]) -> Result<String, LiveTestError>? {
        lock.lock()
        defer { lock.unlock() }
        recorded.append(messages)
        return script.isEmpty ? nil : script.removeFirst()
    }

    var calls: [[ChatPromptMessage]] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }
}

/// События AppController.
@MainActor
final class AppEventBox {
    private(set) var events: [AppEvent] = []

    func add(_ event: AppEvent) {
        events.append(event)
    }

    var statusEvents: [String?] {
        var out: [String?] = []
        for event in events {
            if case .status(let text) = event { out.append(text) }
        }
        return out
    }

    var solutionEvents: [String?] {
        var out: [String?] = []
        for event in events {
            if case .solution(let text) = event { out.append(text) }
        }
        return out
    }

    var logEvents: [String] {
        events.compactMap { event in
            if case .log(let text) = event { return text }
            return nil
        }
    }

    func contains(_ target: AppEvent) -> Bool {
        events.contains(target)
    }

    var transcriptChanges: Int {
        events.filter { $0 == .transcriptChanged }.count
    }

    var chatsChanges: Int {
        events.filter { $0 == .chatsChanged }.count
    }

    func reset() {
        events.removeAll()
    }
}

/// Звуковой мост-заглушка.
@MainActor
final class FakeAudioBridge: LiveAudioBridge {
    var startedLive = 0
    var stoppedLive = 0
    var forcedCuts = 0
    var startedManual = 0
    var stoppedManual = 0
    var manualData: Data? = Data([1, 2, 3, 4])
    var isManualRecording = false
    /// RMS текущего звука (0…1) и флаг «есть голос» для шапки.
    var level: Float = 0
    var isSpeaking = false

    func startLive() { startedLive += 1 }
    func stopLive() { stoppedLive += 1 }
    func forceCutLive() { forcedCuts += 1 }

    func startManualRecording() {
        startedManual += 1
        isManualRecording = true
    }

    func stopManualRecording() -> Data? {
        stoppedManual += 1
        isManualRecording = false
        return manualData
    }
}

/// Связка AppController + ChatsController + заглушки.
@MainActor
final class AppHarness {
    let clock: TestClock
    let stream: StreamDriver
    let completer: ScriptedCompleter
    let transcriber: ScriptedTranscriber
    let events: AppEventBox
    let logs: LogRecorder
    let audio: FakeAudioBridge
    let screenBox: Locked<String?>
    let settingsBox: Locked<AppSettings>
    let store: ChatsStore
    let chats: ChatsController
    let controller: AppController

    init(
        settings: AppSettings = groqSettings(),
        transcripts: [Result<String, LiveTestError>] = [],
        chats initialChats: [Chat] = [],
        activeId: String = "",
        debounce: Duration = .milliseconds(20),
        notice: Duration = .milliseconds(80),
        screen: String? = "data:image/jpeg;base64,AAA"
    ) {
        let clock = TestClock(1000)
        let stream = StreamDriver()
        let completer = ScriptedCompleter()
        let transcriber = ScriptedTranscriber(transcripts)
        let logs = LogRecorder()
        let screenBox = Locked<String?>(screen)
        let settingsBox = Locked(settings)
        let store = ChatsStore(
            fileURL: FileManager.default.temporaryDirectory
                .appendingPathComponent("app-controller-\(UUID().uuidString)")
                .appendingPathComponent("chats.json"),
            contextLimit: { 16000 }
        )
        if !initialChats.isEmpty {
            try? store.save(ChatsPayload(activeId: activeId, chats: initialChats))
        }
        let chats = ChatsController(
            store: store,
            configuration: .init(saveDebounce: debounce, now: { clock.now() })
        )
        let dependencies = AppDependencies(
            loadSettings: { settingsBox.value },
            transcribe: { wav, _ in try await transcriber.transcribe(wav) },
            complete: { messages, _, _, _ in try await completer.complete(messages) },
            answerStream: { content, _, kind, dialogue in stream.install(content, kind, dialogue) },
            captureScreen: { screenBox.value },
            now: { clock.now() },
            log: { logs.add($0) },
            noticeTimeout: notice
        )
        let controller = AppController(dependencies: dependencies, chats: chats)
        let box = AppEventBox()
        controller.onEvent = { box.add($0) }

        self.clock = clock
        self.stream = stream
        self.completer = completer
        self.transcriber = transcriber
        self.events = box
        self.logs = logs
        self.audio = FakeAudioBridge()
        self.screenBox = screenBox
        self.settingsBox = settingsBox
        self.store = store
        self.chats = chats
        self.controller = controller
        controller.setAudioBridge(audio)
    }

    var settings: AppSettings {
        get { settingsBox.value }
        set { settingsBox.value = newValue }
    }
}

@Suite("AppController")
@MainActor
struct AppControllerTests {
    private func eventually(_ condition: @MainActor () -> Bool, timeout: Double = 3) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    private func idle(_ h: AppHarness) async {
        await eventually { !h.controller.isBusy && h.controller.queuedCount == 0 }
    }

    private func answer(
        _ h: AppHarness,
        text: String,
        call: Int = -1
    ) async {
        await eventually { h.stream.callCount > (call < 0 ? 0 : call) }
        h.stream.send(.delta(text), call: call)
        h.stream.finish(call: call)
    }

    // MARK: - Мелкие помощники

    @Test("describe и isStalledMessage")
    func helpers() {
        #expect(ErrorText.describe(LiveTestError(message: "boom")) == "boom")
        #expect(ErrorText.describe(AppError.screenCapture) == "Could not capture the screen")
        #expect(ErrorText.describe(ChatError.stalled(started: true)) == "Couldn't finish this answer")
        #expect(AppController.isStalledMessage("Couldn't finish this answer"))
        #expect(AppController.isStalledMessage("The answer didn't start in time. Try again."))
        #expect(!AppController.isStalledMessage("Could not reach the server"))
        #expect(AppController.maxQueued == 3)
        #expect(AppController.screenAsk.contains("ONE question or task"))
    }

    // MARK: - Печатный вопрос

    @Test("askTyped: ответ стримится в транскрипт и сохраняется в чат")
    func askTypedHappyPath() async {
        let h = AppHarness()
        h.controller.loadChats()
        h.events.reset()

        h.controller.askTyped("  What is TCP?  ")

        #expect(h.controller.isBusy)
        #expect(h.controller.model.items.contains { if case .user(let text, .question) = $0 { return text == "What is TCP?" }; return false })

        await eventually { h.stream.callCount == 1 }
        let call = h.stream.calls[0]
        #expect(call.content == .text("What is TCP?"))
        #expect(call.kind == .text)
        #expect(call.dialogue == false)

        h.stream.send(.delta("TCP is "))
        h.stream.send(.delta("a protocol."))
        h.stream.finish()
        await idle(h)

        let bot = h.controller.model.items.compactMap { item -> BotAnswer? in
            if case .bot(let answer) = item { return answer }
            return nil
        }
        #expect(bot.count == 1)
        #expect(bot[0].state == .done)
        #expect(bot[0].raw == "TCP is a protocol.")
        #expect(bot[0].question == "What is TCP?")

        let chat = h.chats.activeChat
        #expect(chat.title == "What is TCP?")
        #expect(chat.messages == [
            ChatMessage(kind: .user, text: "What is TCP?"),
            ChatMessage(kind: .bot, text: "TCP is a protocol."),
        ])
        #expect(h.events.statusEvents == ["Thinking…", nil])
        #expect(h.events.solutionEvents == [nil])
        #expect(h.events.transcriptChanges > 0)
        #expect(h.events.contains(.chatsChanged))
        #expect(h.controller.model.currentStatus == nil)
    }

    @Test("askTyped: пустой текст игнорируется")
    func askTypedIgnoresEmpty() async {
        let h = AppHarness()
        h.controller.loadChats()
        h.events.reset()

        h.controller.askTyped("   \n ")

        #expect(!h.controller.isBusy)
        #expect(h.controller.model.items.isEmpty)
        #expect(h.chats.activeChat.messages.isEmpty)
        try? await Task.sleep(for: .milliseconds(60))
        #expect(h.stream.callCount == 0)
        #expect(h.events.events.isEmpty)
    }

    @Test("askTyped: с памятью Live добавляет префикс разговора")
    func askTypedWithPrefix() async {
        let preset = Chat(
            id: "c1",
            title: "What is TCP?",
            updatedAt: 1,
            messages: [ChatMessage(kind: .user, text: "What is TCP?")],
            turns: [ChatTurn(role: "interviewer", text: "What is TCP?")]
        )
        let h = AppHarness(chats: [preset], activeId: "c1")
        h.controller.loadChats()
        let prefix = h.controller.liveEngine.dialoguePrefix()
        #expect(!prefix.isEmpty)
        #expect(prefix.contains("Interviewer: What is TCP?"))

        h.controller.askTyped("And UDP?")

        await eventually { h.stream.callCount == 1 }
        let call = h.stream.calls[0]
        #expect(call.content == .text("\(prefix)\n\nThe candidate typed this request:\nAnd UDP?"))
        #expect(call.dialogue == true)
        h.stream.finish()
        await idle(h)
    }

    @Test("Статус стрима (429) показывается и снимается первой порцией")
    func streamStatusClearedByDelta() async {
        let h = AppHarness()
        h.controller.loadChats()
        h.controller.askTyped("What is TCP?")
        await eventually { h.stream.callCount == 1 }

        h.stream.send(.status("Groq free limit reached — retrying in 2s…"))
        await eventually { h.controller.model.currentStatus != nil }
        #expect(h.controller.model.currentStatus == "Groq free limit reached — retrying in 2s…")
        #expect(h.events.statusEvents.contains("Groq free limit reached — retrying in 2s…"))

        h.stream.send(.delta("TCP"))
        await eventually { h.controller.model.currentStatus == nil }
        #expect(h.controller.model.currentStatus == nil)

        h.stream.finish()
        await idle(h)
        #expect(h.events.statusEvents.last == .some(nil))
        #expect(h.chats.activeChat.messages.last == ChatMessage(kind: .bot, text: "TCP"))
    }

    @Test("Ответ с <<<SOLUTION>>> публикует решение в панель")
    func solutionEvent() async {
        let h = AppHarness()
        h.controller.loadChats()
        h.controller.askTyped("Reverse a string in Swift")

        await answer(h, text: "Use reversed().\n<<<SOLUTION>>>\nlet s = String(\"abc\".reversed())")
        await idle(h)

        #expect(h.events.solutionEvents.last == "let s = String(\"abc\".reversed())")
        #expect(h.controller.model.lastSolution == "let s = String(\"abc\".reversed())")
    }

    // MARK: - Ошибки

    @Test("Ошибка запроса: элемент ошибки, сообщение в чат, лог run failed")
    func streamFailure() async {
        let h = AppHarness()
        h.controller.loadChats()
        h.controller.askTyped("What is TCP?")
        await eventually { h.stream.callCount == 1 }

        h.stream.fail("Could not reach the server")
        await idle(h)

        #expect(h.controller.model.items.contains { if case .error(let text, let retry) = $0 { return text == "Could not reach the server" && retry == nil }; return false })
        #expect(h.chats.activeChat.messages.last == ChatMessage(kind: .error, text: "Could not reach the server"))
        #expect(h.logs.lines.contains("run failed: Could not reach the server"))
        #expect(h.events.logEvents.contains("run failed: Could not reach the server"))
        #expect(h.events.solutionEvents.contains(nil))
    }

    @Test("Обрыв стрима с частью ответа: Retry повторяет запрос")
    func stalledWithPartialRetries() async {
        let h = AppHarness()
        h.controller.loadChats()
        h.controller.askTyped("What is TCP?")
        await eventually { h.stream.callCount == 1 }
        h.stream.send(.delta("TCP is a "))
        await eventually { h.controller.model.botAnswer(id: 1)?.raw == "TCP is a " }

        h.stream.fail(ChatError.stalled(started: true))
        await idle(h)

        let failed = h.controller.model.botAnswer(id: 1)
        #expect(failed?.state == .failed)
        #expect(failed?.retryable == true)
        #expect(failed?.raw == "TCP is a ")
        #expect(h.logs.lines.contains("run stalled with partial: Couldn't finish this answer"))
        #expect(h.chats.activeChat.messages.last == ChatMessage(kind: .bot, text: "TCP is a "))

        h.controller.retry(id: 1)
        await eventually { h.stream.callCount == 2 }
        #expect(h.stream.calls[1].content == .text("What is TCP?"))
        #expect(h.controller.model.botAnswer(id: 1)?.retryable == false)
        h.stream.send(.delta("TCP is a protocol."))
        h.stream.finish(call: 1)
        await idle(h)
        #expect(h.controller.model.botAnswer(id: 2)?.state == .done)
        #expect(h.controller.model.botAnswer(id: 2)?.raw == "TCP is a protocol.")
        #expect(h.chats.activeChat.messages.last == ChatMessage(kind: .bot, text: "TCP is a protocol."))
    }

    @Test("Обрыв без части ответа: ошибка с вопросом, retry(question:) повторяет")
    func stalledWithoutPartial() async {
        let h = AppHarness()
        h.controller.loadChats()
        h.controller.askTyped("What is TCP?")
        await eventually { h.stream.callCount == 1 }

        h.stream.fail(ChatError.stalled(started: false))
        await idle(h)

        let message = "The answer didn't start in time. Try again."
        #expect(h.controller.model.items.contains { if case .error(let text, let retry) = $0 { return text == message && retry == "What is TCP?" }; return false })
        #expect(h.logs.lines.contains("run failed: \(message)"))

        h.controller.retry(question: "What is TCP?")
        #expect(h.controller.model.items.contains { if case .error(_, let retry) = $0 { return retry == "What is TCP?" }; return false } == false)
        await eventually { h.stream.callCount == 2 }
        h.stream.send(.delta("TCP is a protocol."))
        h.stream.finish(call: 1)
        await idle(h)
        #expect(h.chats.activeChat.messages.last == ChatMessage(kind: .bot, text: "TCP is a protocol."))
    }

    // MARK: - Очередь

    @Test("Очередь: три вопроса ждут, четвёртый отклоняется")
    func queueLimit() async {
        let h = AppHarness()
        h.controller.loadChats()
        h.controller.askTyped("Q1")
        await eventually { h.stream.callCount == 1 }

        for index in 2...4 {
            h.controller.askTyped("Q\(index)")
            await eventually { h.controller.queuedCount == index - 1 }
            #expect(h.controller.queuedCount == index - 1)
        }
        #expect(h.events.statusEvents.contains("Queued — answering after this one"))

        h.controller.askTyped("Q5")
        #expect(h.controller.queuedCount == 3)
        #expect(h.controller.model.items.contains { item in
            if case .error(let text, _) = item {
                return text == "Not queued — three questions are already waiting: Q5"
            }
            return false
        })
        #expect(h.events.statusEvents.contains("Not queued — three questions are already waiting"))

        // Первый ответ и три ждущих выполняются по очереди.
        h.stream.send(.delta("A1"))
        h.stream.finish(call: 0)
        for index in 1...3 {
            await eventually { h.stream.callCount == index + 1 }
            h.stream.send(.delta("A\(index + 1)"), call: index)
            h.stream.finish(call: index)
        }
        await idle(h)

        #expect(h.stream.callCount == 4)
        #expect(h.stream.calls.map(\.content) == [
            .text("Q1"), .text("Q2"), .text("Q3"), .text("Q4"),
        ])
        let botTexts = h.chats.activeChat.messages.filter { $0.kind == .bot }.map(\.text)
        #expect(botTexts == ["A1", "A2", "A3", "A4"])
        #expect(h.controller.queuedCount == 0)
    }

    // MARK: - Очистка и чаты

    @Test("clearAll очищает транскрипт, чат, память и панель решения")
    func clearAllResets() async {
        let preset = Chat(
            id: "c1",
            title: "What is TCP?",
            updatedAt: 1,
            messages: [ChatMessage(kind: .user, text: "What is TCP?"), ChatMessage(kind: .bot, text: "TCP")],
            turns: [ChatTurn(role: "interviewer", text: "What is TCP?")],
            context: "resume notes"
        )
        let h = AppHarness(chats: [preset], activeId: "c1")
        h.controller.loadChats()
        #expect(h.controller.liveEngine.dialoguePrefix().contains("resume notes"))
        h.events.reset()

        h.controller.clearAll()

        #expect(h.controller.model.items.isEmpty)
        #expect(h.controller.model.lastSolution == nil)
        #expect(h.controller.liveEngine.currentMemory.turns.isEmpty)
        #expect(h.controller.liveEngine.dialoguePrefix().isEmpty)
        let chat = h.chats.activeChat
        #expect(chat.id == "c1")
        #expect(chat.messages.isEmpty)
        #expect(chat.turns.isEmpty)
        #expect(chat.context.isEmpty)
        #expect(chat.title == Chats.defaultTitle)
        #expect(h.events.contains(.status(nil)))
        #expect(h.events.contains(.solution(nil)))
        #expect(h.events.contains(.transcriptChanged))
        #expect(h.events.contains(.chatsChanged))
    }

    @Test("selectChat: во время ответа блокируется, после — переключает и грузит транскрипт")
    func selectChatBlockedWhileBusy() async {
        let a = Chat(id: "a", title: "A", updatedAt: 1, messages: [ChatMessage(kind: .user, text: "Question A")])
        let b = Chat(id: "b", title: "B", updatedAt: 1, messages: [
            ChatMessage(kind: .user, text: "Question B"),
            ChatMessage(kind: .bot, text: "Answer B"),
        ])
        let h = AppHarness(chats: [a, b], activeId: "a")
        h.controller.loadChats()

        h.controller.askTyped("Another question")
        #expect(h.controller.isBusy)
        #expect(h.controller.selectChat(id: "b") == false)
        #expect(h.chats.activeID == "a")
        #expect(h.events.statusEvents.last == "Wait for the answer to finish")

        await eventually { h.stream.callCount == 1 }
        h.stream.send(.delta("ok"))
        h.stream.finish()
        await idle(h)

        #expect(h.controller.selectChat(id: "b"))
        #expect(h.chats.activeID == "b")
        #expect(h.controller.model.items.count == 2)
        #expect(h.controller.model.items.contains { if case .bot(let answer) = $0 { return answer.raw == "Answer B" && answer.state == .done }; return false })
        #expect(h.controller.selectChat(id: "missing") == false)
    }

    @Test("newChat и deleteChat через контроллер")
    func newAndDeleteChat() async {
        let a = Chat(id: "a", title: "A", updatedAt: 1, messages: [ChatMessage(kind: .user, text: "Question A")])
        let h = AppHarness(chats: [a], activeId: "a")
        h.controller.loadChats()

        #expect(h.controller.newChat())
        let created = h.chats.activeID
        #expect(created != "a")
        #expect(h.controller.model.items.isEmpty)
        #expect(h.controller.newChat() == false)   // активный уже пустой

        h.controller.askTyped("Q")
        await answer(h, text: "A")
        await idle(h)
        #expect(h.chats.chats.count == 2)

        #expect(h.controller.deleteChat(id: created))
        #expect(h.chats.activeID == "a")
        #expect(h.chats.chats.count == 1)
        #expect(h.controller.model.items.count == 1)
        #expect(h.controller.deleteChat(id: "missing") == false)
    }

    @Test("deleteChat активного во время ответа блокируется")
    func deleteActiveBlockedWhileBusy() async {
        let a = Chat(id: "a", title: "A", updatedAt: 1)
        let b = Chat(id: "b", title: "B", updatedAt: 1)
        let h = AppHarness(chats: [a, b], activeId: "a")
        h.controller.loadChats()
        h.controller.askTyped("Q")
        await eventually { h.stream.callCount == 1 }

        #expect(h.controller.deleteChat(id: "a") == false)
        #expect(h.chats.activeID == "a")
        #expect(h.events.statusEvents.last == "Wait for the answer to finish")

        h.stream.finish()
        await idle(h)
        #expect(h.controller.deleteChat(id: "a"))
        #expect(h.chats.activeID == "b")
    }

    @Test("setChatContext: сохранение, уведомление с автогашением, влияние на префикс")
    func setContext() async {
        let h = AppHarness()
        h.controller.loadChats()

        #expect(h.controller.setChatContext("  My resume: Swift  "))
        #expect(h.chats.activeChat.context == "My resume: Swift")
        #expect(h.controller.liveEngine.dialoguePrefix().contains("My resume: Swift"))
        #expect(h.events.statusEvents.last == "Context saved for this chat")

        await eventually { h.events.statusEvents.last == .some(nil) }
        #expect(h.events.statusEvents.last == .some(nil))

        #expect(h.controller.setChatContext("   "))
        #expect(h.chats.activeChat.context.isEmpty)
        #expect(h.events.statusEvents.contains("Context cleared"))
        #expect(h.controller.liveEngine.dialoguePrefix().isEmpty)
        #expect(h.controller.setChatContext("x", for: "missing") == false)
    }

    @Test("setChatContext обрезает по лимиту настроек")
    func setContextClamps() {
        var settings = groqSettings()
        settings.contextLimit = 1000
        let h = AppHarness(settings: settings)
        h.controller.loadChats()

        h.controller.setChatContext(String(repeating: "a", count: 5000))

        #expect(h.chats.activeChat.context.count == 1000)
    }

    // MARK: - Скриншот

    @Test("askScreen без расшифровки: vision, SCREEN_ASK и подпись Reading screen…")
    func askScreenPlain() async {
        let h = AppHarness()
        h.controller.loadChats()
        h.events.reset()

        h.controller.askScreen()

        #expect(h.controller.model.items.contains { if case .user(let text, .screen) = $0 { return text == "Reading screen…" }; return false })
        #expect(h.chats.activeChat.title == Chats.defaultTitle)

        await eventually { h.stream.callCount == 1 }
        let call = h.stream.calls[0]
        #expect(call.kind == .vision)
        #expect(call.dialogue == false)
        #expect(call.content == .parts([
            .text(AppController.screenAsk),
            .image(base64DataURI: "data:image/jpeg;base64,AAA"),
        ]))

        h.stream.send(.delta("The answer is 42."))
        h.stream.finish()
        await idle(h)
        #expect(h.chats.activeChat.messages.last == ChatMessage(kind: .bot, text: "The answer is 42."))
        #expect(h.chats.activeChat.title == Chats.defaultTitle)
    }

    @Test("askScreen с расшифровкой: префикс + screenDefaultAsk")
    func askScreenWithPrefix() async {
        let preset = Chat(
            id: "c1",
            title: "What is TCP?",
            updatedAt: 1,
            turns: [ChatTurn(role: "interviewer", text: "What is TCP?")]
        )
        let h = AppHarness(chats: [preset], activeId: "c1")
        h.controller.loadChats()
        let prefix = h.controller.liveEngine.dialoguePrefix()

        h.controller.askScreen()

        await eventually { h.stream.callCount == 1 }
        let call = h.stream.calls[0]
        #expect(call.dialogue == true)
        #expect(call.kind == .vision)
        #expect(call.content == .parts([
            .text("\(prefix)\n\n\(AppController.screenDefaultAsk)"),
            .image(base64DataURI: "data:image/jpeg;base64,AAA"),
        ]))
        h.stream.finish()
        await idle(h)
    }

    @Test("askScreen со своим текстом использует его как запрос")
    func askScreenCustomText() async {
        let h = AppHarness()
        h.controller.loadChats()

        h.controller.askScreen("  What is the output of this code?  ")

        await eventually { h.stream.callCount == 1 }
        let call = h.stream.calls[0]
        #expect(call.content == .parts([
            .text("What is the output of this code?"),
            .image(base64DataURI: "data:image/jpeg;base64,AAA"),
        ]))
        #expect(h.controller.model.items.contains { if case .user(let text, .screen) = $0 { return text == "What is the output of this code?" }; return false })
        h.stream.finish()
        await idle(h)
    }

    @Test("askScreen: нет доступа к экрану → ошибка в транскрипт и чат")
    func askScreenCaptureFails() async {
        let h = AppHarness(screen: nil)
        h.controller.loadChats()
        h.controller.askScreen()
        await idle(h)

        #expect(h.controller.model.items.contains { if case .error(let text, _) = $0 { return text == "Could not capture the screen" }; return false })
        #expect(h.chats.activeChat.messages.last == ChatMessage(kind: .error, text: "Could not capture the screen"))
        #expect(h.logs.lines.contains("run failed: Could not capture the screen"))
        #expect(h.stream.callCount == 0)
    }

    // MARK: - Live

    @Test("toggleLive включает и выключает запись, логирует live: on/off")
    func toggleLive() {
        let h = AppHarness()
        h.controller.loadChats()
        h.events.reset()

        h.controller.toggleLive()

        #expect(h.controller.isLive)
        #expect(h.audio.startedLive == 1)
        #expect(h.events.contains(.liveChanged(true)))
        #expect(h.logs.lines.contains("live: on"))

        h.controller.toggleLive()

        #expect(!h.controller.isLive)
        #expect(h.audio.stoppedLive == 1)
        #expect(h.events.contains(.liveChanged(false)))
        #expect(h.events.contains(.transcriptChanged))
        #expect(h.logs.lines.contains("live: off"))
    }

    @Test("Выключение Live с отложенной репликой: skipped «Live stopped» и реплика в память")
    func liveOffReleasesHeld() async {
        let h = AppHarness(transcripts: [.success("Walk me through a time you")])
        h.completer.defaultReply = "wait"
        h.controller.loadChats()
        h.controller.toggleLive()

        h.controller.liveEngine.enqueue(wav: Data([1, 2, 3]))
        await eventually { h.controller.liveEngine.heldQuestion != nil }
        #expect(h.controller.liveEngine.heldQuestion == "Walk me through a time you")
        #expect(h.controller.model.items.last == .held(text: "Walk me through a time you"))

        h.controller.toggleLive()

        #expect(!h.controller.model.items.contains { item in
            if case .held = item { return true }
            return false
        })
        #expect(h.controller.model.items.contains { item in
            if case .skipped(let text, let reason) = item {
                return text == "Walk me through a time you" && reason == "Live stopped"
            }
            return false
        })
        #expect(h.chats.activeChat.messages.contains(ChatMessage(kind: .user, text: "Walk me through a time you")))
        #expect(h.controller.liveEngine.currentMemory.turns.map(\.text) == ["Walk me through a time you"])
        await eventually { h.chats.activeChat.turns.map(\.text) == ["Walk me through a time you"] }
        #expect(h.chats.activeChat.turns.map(\.text) == ["Walk me through a time you"])
    }

    @Test("⌘⇧R в Live дорезает сегмент, а не начинает ручную запись")
    func toggleRecordInLive() async {
        let h = AppHarness()
        h.controller.loadChats()
        h.controller.toggleLive()

        await h.controller.toggleRecord()

        #expect(h.audio.forcedCuts == 1)
        #expect(h.audio.startedManual == 0)
        #expect(!h.controller.isManualRecording)
        #expect(!h.events.contains(.manualRecording(true)))
    }

    @Test("Ручная запись: стоп → расшифровка → ответ по памяти")
    func manualRecordingFlow() async {
        let h = AppHarness(transcripts: [.success("  What is TCP?  ")])
        h.controller.loadChats()
        h.events.reset()

        await h.controller.toggleRecord()
        #expect(h.audio.startedManual == 1)
        #expect(h.controller.isManualRecording)
        #expect(h.events.contains(.manualRecording(true)))

        await h.controller.toggleRecord()
        #expect(h.audio.stoppedManual == 1)
        #expect(h.events.contains(.manualRecording(false)))

        await eventually { h.stream.callCount == 1 }
        let call = h.stream.calls[0]
        #expect(call.dialogue == true)
        #expect(call.content.text.contains("THIS QUESTION — answer only this:\nWhat is TCP?"))
        #expect(h.controller.liveEngine.currentMemory.turns.map(\.text) == ["What is TCP?"])

        h.stream.send(.delta("TCP is a protocol."))
        h.stream.finish()
        await idle(h)
        #expect(h.controller.model.items.contains { if case .user(let text, _) = $0 { return text == "What is TCP?" }; return false })
        #expect(h.chats.activeChat.messages.contains(ChatMessage(kind: .bot, text: "TCP is a protocol.")))
    }

    @Test("Ручная запись: слишком короткая → Nothing recorded")
    func manualRecordingTooShort() async {
        let h = AppHarness()
        h.audio.manualData = nil
        h.controller.loadChats()

        await h.controller.toggleRecord()
        await h.controller.toggleRecord()

        #expect(h.events.statusEvents.contains("Nothing recorded"))
        #expect(h.events.contains(.manualRecording(false)))
        #expect(h.stream.callCount == 0)
        #expect(h.controller.model.items.isEmpty)
    }

    @Test("Ручная запись: тишина в расшифровке → No speech detected")
    func manualRecordingSilence() async {
        let h = AppHarness(transcripts: [.success("   ")])
        h.controller.loadChats()

        await h.controller.toggleRecord()
        await h.controller.toggleRecord()
        await eventually { h.events.statusEvents.contains("No speech detected") }

        #expect(h.events.statusEvents.contains("No speech detected"))
        #expect(h.stream.callCount == 0)
        #expect(h.controller.model.items.isEmpty)
        #expect(h.controller.liveEngine.currentMemory.turns.isEmpty)
    }

    @Test("Ручная запись: ошибка распознавания → ошибка в транскрипт и чат")
    func manualRecordingError() async {
        let h = AppHarness(transcripts: [.failure(LiveTestError(message: "Could not reach the speech API"))])
        h.controller.loadChats()

        await h.controller.toggleRecord()
        await h.controller.toggleRecord()
        await eventually { !h.controller.model.items.isEmpty }

        #expect(h.controller.model.items.contains { if case .error(let text, _) = $0 { return text == "Could not reach the speech API" }; return false })
        #expect(h.chats.activeChat.messages.last == ChatMessage(kind: .error, text: "Could not reach the speech API"))
        #expect(h.events.contains(.transcriptChanged))
        #expect(h.stream.callCount == 0)
    }

    // MARK: - Настройки и сохранение

    @Test("reloadSettings перечитывает настройки и сообщает событием")
    func reloadSettings() {
        let h = AppHarness()
        h.controller.loadChats()
        h.events.reset()

        var updated = h.settings
        updated.contextLimit = 2000
        h.settings = updated
        h.controller.reloadSettings()

        #expect(h.controller.settings.contextLimit == 2000)
        #expect(h.events.contains(.settingsChanged))

        h.controller.setChatContext(String(repeating: "b", count: 3000))
        #expect(h.chats.activeChat.context.count == 2000)
    }

    @Test("flush записывает chats.json")
    func flushWritesStore() async {
        let h = AppHarness()
        h.controller.loadChats()
        h.controller.askTyped("What is TCP?")
        await answer(h, text: "TCP is a protocol.")
        await idle(h)

        h.controller.flush()

        let saved = h.store.load()
        #expect(saved.chats.count == 1)
        #expect(saved.activeId == h.chats.activeID)
        #expect(saved.chats[0].title == "What is TCP?")
        #expect(saved.chats[0].messages.map(\.text) == ["What is TCP?", "TCP is a protocol."])
    }

    @Test("Уведомление само гаснет через noticeTimeout")
    func noticeAutoClears() async {
        let h = AppHarness(notice: .milliseconds(60))
        h.controller.loadChats()
        h.events.reset()

        h.controller.setChatContext("notes")
        #expect(h.events.statusEvents == ["Context saved for this chat"])

        await eventually { h.events.statusEvents.count == 2 }
        #expect(h.events.statusEvents == ["Context saved for this chat", nil])
    }

    // MARK: - События LiveEngine → транскрипт

    @Test("Вопрос из Live: ответ в транскрипте, чате и памяти")
    func liveEngineQuestion() async {
        let h = AppHarness(transcripts: [.success("What is TCP?")])
        h.controller.loadChats()
        h.events.reset()

        h.controller.liveEngine.enqueue(wav: Data([1, 2, 3]))
        await eventually { h.controller.model.items.contains { if case .user(_, .live) = $0 { return true }; return false } }

        #expect(h.controller.model.items.contains { if case .user(let text, .live) = $0 { return text == "What is TCP?" }; return false })
        #expect(h.chats.activeChat.messages.contains(ChatMessage(kind: .user, text: "What is TCP?")))

        await eventually { h.stream.callCount == 1 }
        let call = h.stream.calls[0]
        #expect(call.dialogue == true)
        #expect(call.content.text.contains("THIS QUESTION — answer only this:\nWhat is TCP?"))

        h.stream.send(.delta("TCP is a protocol."))
        h.stream.finish()
        await eventually { h.controller.model.items.contains { if case .bot(let answer) = $0 { return answer.state == .done }; return false } }

        #expect(h.chats.activeChat.messages.contains(ChatMessage(kind: .bot, text: "TCP is a protocol.")))
        #expect(h.controller.model.currentStatus == nil)
        #expect(h.events.contains(.transcriptChanged))
        await eventually { h.chats.activeChat.turns.map(\.text) == ["What is TCP?"] }
        #expect(h.chats.activeChat.turns.map(\.text) == ["What is TCP?"])
    }

    @Test("Ошибка Live (распознавание) → элемент ошибки и лог shown error")
    func liveEngineTranscribeError() async {
        let h = AppHarness(transcripts: [.failure(LiveTestError(message: "Could not reach the speech API"))])
        h.controller.loadChats()
        h.events.reset()
        h.controller.toggleLive()

        h.controller.liveEngine.enqueue(wav: Data([1, 2, 3]))
        await eventually { h.controller.model.items.contains { if case .error = $0 { return true }; return false } }

        #expect(h.controller.model.items.contains { if case .error(let text, _) = $0 { return text == "Could not reach the speech API" }; return false })
        #expect(h.chats.activeChat.messages.last == ChatMessage(kind: .error, text: "Could not reach the speech API"))
        #expect(h.events.logEvents.contains("shown error: Could not reach the speech API"))
        #expect(h.stream.callCount == 0)
    }

    // MARK: - Шапка: состояние микрофона и занятость (шаг 22)

    @Test("micState: покой → off; Live включает таймер и уровень")
    func micStateOffAndLive() async {
        let h = AppHarness()
        h.controller.loadChats()
        #expect(h.controller.micState() == MicState())

        h.controller.toggleLive()
        let live = h.controller.micState()
        #expect(live.mode == .live)
        #expect(live.phase == .idle)
        #expect(live.level == 0)
        #expect(live.since == h.clock.now() * 1000)
        #expect(MicStatus.label(for: live) == "Listening")

        // 65 секунд спустя таймер показывает 1:05.
        h.clock.advance(65)
        #expect(MicStatus.time(for: live, now: h.clock.now() * 1000) == "1:05")

        // Голос и громкость попадают в фазу и метр.
        h.audio.isSpeaking = true
        h.audio.level = 0.2
        let speaking = h.controller.micState()
        #expect(speaking.phase == .speech)
        #expect(speaking.level == MicStatus.meterLevel(rms: 0.2))
        #expect(speaking.since == live.since)
        #expect(MicStatus.signal(for: speaking) == .speech)

        // Выключили — снова покой, таймер обнулён.
        h.controller.toggleLive()
        #expect(h.controller.micState() == MicState())
        #expect(MicStatus.time(for: h.controller.micState(), now: h.clock.now() * 1000) == "")
    }

    @Test("micState: ручная запись → recording с таймером, стоп → off")
    func micStateManualRecording() async {
        let h = AppHarness(transcripts: [.success("   ")])
        h.controller.loadChats()

        await h.controller.toggleRecord()
        let recording = h.controller.micState()
        #expect(recording.mode == .recording)
        #expect(recording.phase == .idle)
        #expect(recording.since == h.clock.now() * 1000)
        #expect(MicStatus.label(for: recording) == "Recording")

        h.audio.isSpeaking = true
        h.audio.level = 0.9
        let speaking = h.controller.micState()
        #expect(speaking.phase == .speech)
        #expect(speaking.level > 0.6)
        #expect(MicStatus.label(for: speaking) == "Recording · hearing sound")
        h.clock.advance(3)
        #expect(MicStatus.time(for: speaking, now: h.clock.now() * 1000) == "0:03")

        await h.controller.toggleRecord()
        await eventually { h.controller.micState() == MicState() }
        #expect(h.controller.micState() == MicState())
        #expect(MicStatus.label(for: h.controller.micState()) == "Not listening")
    }

    @Test("noticeBusy: рабочие статусы помечаются, обычные уведомления — нет")
    func noticeBusyFlag() async {
        let h = AppHarness()
        h.controller.loadChats()
        #expect(!h.controller.noticeBusy)

        h.controller.askTyped("What is TCP?")
        #expect(h.controller.noticeBusy)                    // «Thinking…»
        #expect(h.events.statusEvents.last == "Thinking…")

        await eventually { h.stream.callCount == 1 }
        h.stream.send(.delta("ok"))
        h.stream.finish()
        await idle(h)
        #expect(!h.controller.noticeBusy)                   // статус снят

        h.controller.setChatContext("notes")
        #expect(!h.controller.noticeBusy)                   // «Context saved for this chat»
        #expect(h.events.statusEvents.last == "Context saved for this chat")

        h.controller.askTyped("Second?")
        await eventually { h.stream.callCount == 2 }
        h.controller.askTyped("Queued?")
        await eventually { h.controller.queuedCount == 1 }
        #expect(h.controller.noticeBusy)                    // «Queued — answering after this one»
        #expect(h.events.statusEvents.last == "Queued — answering after this one")

        h.stream.send(.delta("one"), call: 1)
        h.stream.finish(call: 1)
        await eventually { h.stream.callCount == 3 }
        h.stream.finish(call: 2)
        await idle(h)
        #expect(!h.controller.noticeBusy)
    }

    @Test("ipc: вопрос из поля ввода уходит в контроллер как печатный")
    func inputBarStateMatchesController() async {
        let h = AppHarness()
        h.controller.loadChats()

        var state = InputBarState(
            text: "",
            isBusy: h.controller.isBusy,
            queued: h.controller.queuedCount,
            isLive: h.controller.isLive,
            isRecording: h.controller.isManualRecording,
            maxQueued: AppController.maxQueued
        )
        #expect(!state.canSend && state.sendTitle == "Send" && state.liveTitle == "Live")

        h.controller.toggleLive()
        state = InputBarState(text: "What is TCP?", isBusy: h.controller.isBusy, queued: 0, isLive: h.controller.isLive)
        #expect(state.canSend && state.liveTitle == "Stop" && state.liveHighlighted)

        h.controller.askTyped(state.text)
        await eventually { h.stream.callCount == 1 }
        state = InputBarState(text: "", isBusy: h.controller.isBusy, queued: 0, isLive: h.controller.isLive)
        #expect(state.sendTitle == "…")
        #expect(state.canSend == false)                      // пустое поле

        h.stream.finish()
        await idle(h)
    }
}
