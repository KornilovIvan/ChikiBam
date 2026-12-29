import Foundation
import Testing
@testable import ChikiBamCore

struct LiveTestError: Error, LocalizedError, Equatable {
    let message: String
    var errorDescription: String? { message }
}

/// Управляемая «пауза» для сценариев с зависшими вызовами.
actor Suspender {
    private var continuation: CheckedContinuation<Void, Never>?
    private var resumed = false

    func wait() async {
        if resumed { return }
        await withCheckedContinuation { continuation = $0 }
    }

    func resume() {
        resumed = true
        continuation?.resume()
        continuation = nil
    }
}

final class LiveEventBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [LiveEvent] = []

    func add(_ event: LiveEvent) {
        lock.lock()
        stored.append(event)
        lock.unlock()
    }

    var events: [LiveEvent] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    var diags: [String] {
        events.compactMap { event in
            if case .diag(let text) = event { return text }
            return nil
        }
    }

    /// Идёт ли сейчас распознавание (по последнему событию `.transcribing`).
    var isTranscribing: Bool {
        for event in events.reversed() {
            if case .transcribing(let value) = event { return value }
        }
        return false
    }

    /// Сколько сегментов выбросила переполненная очередь.
    var overflowDrops: Int {
        diags.filter { $0 == "queue overflow, dropped oldest segment" }.count
    }

    func firstAnswerDone() -> (id: Int, question: String, text: String, parts: AnswerSplit.Parts)? {
        for event in events {
            if case .answerDone(let id, let question, let text, let parts) = event {
                return (id, question, text, parts)
            }
        }
        return nil
    }
}

final class ScriptedTranscriber: @unchecked Sendable {
    private let lock = NSLock()
    private var script: [Result<String, LiveTestError>]
    private var calls = 0

    init(_ script: [Result<String, LiveTestError>]) {
        self.script = script
    }

    func transcribe(_ wav: Data) async throws -> String {
        let next = takeNext()
        switch next {
        case .success(let text): return text
        case .failure(let error): throw error
        }
    }

    private func takeNext() -> Result<String, LiveTestError> {
        lock.lock()
        defer { lock.unlock() }
        calls += 1
        if script.isEmpty { return .success("") }
        return script.removeFirst()
    }

    var callCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return calls
    }
}

final class ScriptedGate: @unchecked Sendable {
    private let lock = NSLock()
    private var script: [Result<GateReply, LiveTestError>] = []
    private var recorded: [(line: String, before: [String])] = []
    var defaultVerdict: GateReply = .answer

    func push(_ verdict: GateReply) {
        lock.lock()
        script.append(.success(verdict))
        lock.unlock()
    }

    func pushFailure(_ message: String) {
        lock.lock()
        script.append(.failure(LiveTestError(message: message)))
        lock.unlock()
    }

    func call(_ line: String, _ before: [String]) async throws -> GateReply {
        let next = record(line, before)
        guard let next else { return defaultVerdict }
        return try next.get()
    }

    private func record(_ line: String, _ before: [String]) -> Result<GateReply, LiveTestError>? {
        lock.lock()
        defer { lock.unlock() }
        recorded.append((line, before))
        return script.isEmpty ? nil : script.removeFirst()
    }

    var calls: [(line: String, before: [String])] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }
}

final class ScriptedSummarizer: @unchecked Sendable {
    private let lock = NSLock()
    private var script: [Result<String, LiveTestError>] = []
    private var recorded: [(prior: String, turns: [ChatTurn])] = []
    var defaultResult: Result<String, LiveTestError> = .success("SUMMARY")

    init() {}

    func push(_ result: Result<String, LiveTestError>) {
        lock.lock()
        script.append(result)
        lock.unlock()
    }

    func call(_ prior: String, _ turns: [ChatTurn]) async throws -> String {
        let next = record(prior, turns)
        return try (next ?? defaultResult).get()
    }

    private func record(_ prior: String, _ turns: [ChatTurn]) -> Result<String, LiveTestError>? {
        lock.lock()
        defer { lock.unlock() }
        recorded.append((prior, turns))
        return script.isEmpty ? nil : script.removeFirst()
    }

    var calls: [(prior: String, turns: [ChatTurn])] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }
}

final class AnswerRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var prompts: [String] = []
    private var chunks: [String]
    private var failure: LiveTestError?

    init(chunks: [String] = ["ok"]) {
        self.chunks = chunks
    }

    func fail(with message: String) {
        lock.lock()
        failure = LiveTestError(message: message)
        lock.unlock()
    }

    func stream(_ prompt: String) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        let (parts, error) = register(prompt)
        return AsyncThrowingStream { continuation in
            for part in parts {
                continuation.yield(.delta(part))
            }
            if let error {
                continuation.finish(throwing: error)
            } else {
                continuation.finish()
            }
        }
    }

    private func register(_ prompt: String) -> ([String], LiveTestError?) {
        lock.lock()
        defer { lock.unlock() }
        prompts.append(prompt)
        return (chunks, failure)
    }

    var promptsSeen: [String] {
        lock.lock()
        defer { lock.unlock() }
        return prompts
    }
}

final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Double

    init(_ start: Double = 1000) {
        self.value = start
    }

    func now() -> Double {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func advance(_ seconds: Double) {
        lock.lock()
        value += seconds
        lock.unlock()
    }
}

@Suite("LiveEngine")
@MainActor
struct LiveEngineTests {

    @MainActor
    private final class Harness {
        let engine: LiveEngine
        let events: LiveEventBox
        let clock: TestClock
        let gate: ScriptedGate
        let summarizer: ScriptedSummarizer
        let transcriber: ScriptedTranscriber
        let answerer: AnswerRecorder

        init(
            transcripts: [Result<String, LiveTestError>] = [],
            chunks: [String] = ["ok"]
        ) {
            let transcriber = ScriptedTranscriber(transcripts)
            let answerer = AnswerRecorder(chunks: chunks)
            let clock = TestClock()
            let gate = ScriptedGate()
            let summarizer = ScriptedSummarizer()
            let events = LiveEventBox()
            self.transcriber = transcriber
            self.answerer = answerer
            self.clock = clock
            self.gate = gate
            self.summarizer = summarizer
            self.events = events
            engine = LiveEngine(dependencies: LiveDependencies(
                transcribe: { try await transcriber.transcribe($0) },
                gate: { try await gate.call($0, $1) },
                summarize: { try await summarizer.call($0, $1) },
                answerStream: { answerer.stream($0) },
                context: { "" },
                contextLimit: { 16000 },
                now: { clock.now() }
            ))
            engine.onEvent = { events.add($0) }
        }

        /// Движок с полностью ручными зависимостями (для особых сценариев).
        init(
            transcribe: @escaping @Sendable (Data) async throws -> String,
            gate: @escaping @Sendable (String, [String]) async throws -> GateReply,
            summarize: @escaping @Sendable (String, [ChatTurn]) async throws -> String,
            answerStream: @escaping @Sendable (String) -> AsyncThrowingStream<ChatStreamEvent, Error>,
            clock: TestClock = TestClock()
        ) {
            let events = LiveEventBox()
            self.transcriber = ScriptedTranscriber([])
            self.answerer = AnswerRecorder()
            self.clock = clock
            self.gate = ScriptedGate()
            self.summarizer = ScriptedSummarizer()
            self.events = events
            engine = LiveEngine(dependencies: LiveDependencies(
                transcribe: transcribe,
                gate: gate,
                summarize: summarize,
                answerStream: answerStream,
                context: { "" },
                contextLimit: { 16000 },
                now: { clock.now() }
            ))
            engine.onEvent = { events.add($0) }
        }

        func enqueue(_ count: Int = 1, force: Bool = false) {
            for _ in 0..<count {
                engine.enqueue(wav: Data([1, 2, 3]), force: force)
            }
        }
    }

    private func eventually(_ condition: @MainActor () -> Bool, timeout: Double = 3) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    private func idle(_ engine: LiveEngine) async {
        await eventually { !engine.isProcessing }
    }

    // MARK: - Классификация и ответ

    @Test("Шум/галлюцинация отбрасывается без гейта и без ответа")
    func noiseIsDropped() async {
        let h = Harness(transcripts: [.success("thanks")])
        h.enqueue()
        await idle(h.engine)
        await eventually { h.events.diags.contains("interviewer \"thanks\" → drop") }

        #expect(h.gate.calls.isEmpty)
        #expect(h.answerer.promptsSeen.isEmpty)
        #expect(h.engine.currentMemory.turns.isEmpty)
    }

    @Test("Вопрос отвечается сразу, гейт не вызывается")
    func questionIsAnsweredWithoutGate() async {
        let h = Harness(transcripts: [.success("What is TCP?")], chunks: ["TCP is ", "a protocol."])
        h.enqueue()
        await idle(h.engine)
        await eventually { h.events.firstAnswerDone() != nil }

        #expect(h.gate.calls.isEmpty)
        #expect(h.answerer.promptsSeen.count == 1)
        let prompt = h.answerer.promptsSeen[0]
        #expect(prompt.contains("THIS QUESTION — answer only this:\nWhat is TCP?"))
        #expect(prompt.contains("Do not repeat headings from earlier answers."))

        let done = h.events.firstAnswerDone()
        #expect(done?.id == 1)
        #expect(done?.question == "What is TCP?")
        #expect(done?.text == "TCP is a protocol.")
        #expect(done?.parts == AnswerSplit.split("TCP is a protocol."))
        #expect(h.engine.currentMemory.turns.map(\.text) == ["What is TCP?"])
        #expect(h.events.events.contains { if case .answerStarted(_, let question, _) = $0 { return question == "What is TCP?" }; return false })
    }

    @Test("Незаконченная фраза уходит в гейт; ANSWER → отвечаем")
    func gateAnswer() async {
        let h = Harness(transcripts: [.success("Walk me through a time you")])
        h.gate.push(.answer)
        h.enqueue()
        await idle(h.engine)
        await eventually { h.events.firstAnswerDone() != nil }

        #expect(h.gate.calls.count == 1)
        #expect(h.gate.calls[0].line == "Walk me through a time you")
        #expect(h.gate.calls[0].before.isEmpty)
        #expect(h.events.diags.contains("interviewer \"Walk me through a time you\" → answer"))
    }

    @Test("WAIT → hold; следующая реплика склеивается с отложенной")
    func waitHoldsAndMerges() async {
        let h = Harness(transcripts: [.success("Walk me through a time you"), .success("when you had a conflict")])
        h.gate.push(.wait)
        h.gate.push(.answer)
        h.enqueue()
        await idle(h.engine)
        await eventually { h.engine.heldQuestion != nil }

        #expect(h.engine.heldQuestion == "Walk me through a time you")
        #expect(h.events.events.contains { if case .held(let q, let waits) = $0 { return q == "Walk me through a time you" && waits == 1 }; return false })
        #expect(h.answerer.promptsSeen.isEmpty)

        h.enqueue()                   // второй сегмент
        await idle(h.engine)
        await eventually { h.events.firstAnswerDone() != nil }

        let merged = "Walk me through a time you when you had a conflict"
        #expect(h.gate.calls.count == 2)
        #expect(h.gate.calls[1].line == merged)
        #expect(h.engine.currentMemory.turns.map(\.text) == [merged])
        #expect(h.engine.heldQuestion == nil)
        #expect(h.events.firstAnswerDone()?.question == merged)
    }

    @Test("SKIP запоминается и не отвечается")
    func skipRemembers() async {
        let h = Harness(transcripts: [.success("We are a big company")])
        h.gate.push(.skip)
        h.enqueue()
        await idle(h.engine)
        await eventually { h.events.events.contains { if case .skipped = $0 { return true }; return false } }

        #expect(h.events.events.contains { if case .skipped(let q, let reason) = $0 { return q == "We are a big company" && reason == "No answer needed" }; return false })
        #expect(h.engine.currentMemory.turns.map(\.text) == ["We are a big company"])
        #expect(h.answerer.promptsSeen.isEmpty)
    }

    @Test("Ошибка гейта → отвечаем (fail-open)")
    func gateFailureFailsOpen() async {
        let h = Harness(transcripts: [.success("Walk me through a time you")])
        h.gate.pushFailure("boom")
        h.enqueue()
        await idle(h.engine)
        await eventually { h.events.firstAnswerDone() != nil }

        #expect(h.events.diags.contains("gate failed, answering: boom"))
        #expect(h.events.firstAnswerDone()?.question == "Walk me through a time you")
    }

    @Test("После двух WAIT третье ожидание превращается в ответ")
    func maxWaitsForcesAnswer() async {
        let h = Harness(transcripts: [
            .success("So walk me through"),
            .success("a time you"),
            .success("had a conflict"),
        ])
        h.gate.push(.wait)
        h.gate.push(.wait)
        h.gate.push(.wait)
        h.enqueue()
        await idle(h.engine)
        await eventually { h.engine.heldQuestion != nil && h.gate.calls.count == 1 }

        h.enqueue()
        await idle(h.engine)
        await eventually { h.gate.calls.count == 2 && h.engine.heldQuestion != nil }

        h.enqueue()
        await idle(h.engine)
        await eventually { h.events.firstAnswerDone() != nil }

        #expect(h.gate.calls.count == 3)
        #expect(h.events.firstAnswerDone()?.question == "So walk me through a time you had a conflict")
        #expect(h.engine.currentMemory.turns.map(\.text) == ["So walk me through a time you had a conflict"])
    }

    // MARK: - Hold-окно

    @Test("Hold снимается после 5 с тишины и отвечает")
    func holdReleaseAfterQuiet() async {
        let h = Harness(transcripts: [.success("So walk me through")])
        h.gate.push(.wait)
        h.enqueue()
        await idle(h.engine)
        await eventually { h.engine.heldQuestion != nil }

        h.clock.advance(4)
        h.engine.tick(anyVoice: false)
        #expect(h.engine.heldQuestion == "So walk me through")

        h.clock.advance(1.2)
        h.engine.tick(anyVoice: false)
        await eventually { h.events.firstAnswerDone() != nil }

        #expect(h.engine.heldQuestion == nil)
        #expect(h.events.diags.contains("held line answered after quiet: \"So walk me through\""))
        #expect(h.engine.currentMemory.turns.map(\.text) == ["So walk me through"])
        #expect(h.events.firstAnswerDone()?.question == "So walk me through")
    }

    @Test("Речь продлевает hold")
    func holdExtendedByVoice() async {
        let h = Harness(transcripts: [.success("So walk me through")])
        h.gate.push(.wait)
        h.enqueue()
        await idle(h.engine)
        await eventually { h.engine.heldQuestion != nil }

        h.clock.advance(4)
        h.engine.tick(anyVoice: true)      // until = now + 5
        h.clock.advance(3)
        h.engine.tick(anyVoice: false)
        #expect(h.engine.heldQuestion == "So walk me through")
        #expect(h.answerer.promptsSeen.isEmpty)

        h.clock.advance(2.5)
        h.engine.tick(anyVoice: false)
        await eventually { h.events.firstAnswerDone() != nil }
        #expect(h.events.firstAnswerDone()?.question == "So walk me through")
    }

    @Test("Обработка (processing) тоже продлевает hold")
    func holdExtendedWhileProcessing() async {
        let suspender = Suspender()
        let clock = TestClock()
        let events = LiveEventBox()
        let first = LockedCounter()
        let engine = LiveEngine(dependencies: LiveDependencies(
            transcribe: { _ in
                if first.next() == 1 { return "So walk me through" }
                await suspender.wait()
                return "still talking"
            },
            gate: { _, _ in .wait },
            summarize: { _, _ in "S" },
            answerStream: { _ in
                AsyncThrowingStream { continuation in
                    continuation.yield(.delta("ok"))
                    continuation.finish()
                }
            },
            context: { "" },
            contextLimit: { 16000 },
            now: { clock.now() }
        ))
        engine.onEvent = { events.add($0) }

        engine.enqueue(wav: Data([1]))
        await eventually { engine.heldQuestion != nil }
        // Прошло больше 5 с, но идёт обработка следующего сегмента.
        clock.advance(10)
        engine.enqueue(wav: Data([2]))
        await eventually { engine.isProcessing && events.isTranscribing }
        engine.tick(anyVoice: false)
        #expect(engine.heldQuestion == "So walk me through")

        await suspender.resume()
        await eventually { events.events.contains { if case .answerDone = $0 { return true }; return false } }
        // Обработка забрала held и склеила текст.
        #expect(events.events.contains { if case .heldCleared = $0 { return true }; return false })
    }

    // MARK: - Очередь и ошибки

    @Test("Из батча отвечается только последняя реплика, первая — skipped")
    func onlyLastAnswerableInBatch() async {
        let h = Harness(transcripts: [.success("What is TCP?"), .success("What is DNS?")])
        h.enqueue(2)
        await idle(h.engine)
        await eventually { h.events.firstAnswerDone() != nil }

        #expect(h.events.events.contains { if case .skipped(let q, let reason) = $0 { return q == "What is TCP?" && reason == "A newer line came in" }; return false })
        #expect(h.events.firstAnswerDone()?.question == "What is DNS?")
        #expect(h.engine.currentMemory.turns.map(\.text) == ["What is TCP?", "What is DNS?"])
        #expect(h.answerer.promptsSeen.count == 1)
    }

    @Test("Ошибка распознавания показывается и не ломает очередь")
    func transcribeErrorContinues() async {
        let h = Harness(transcripts: [
            .failure(LiveTestError(message: "Speech recognition timed out.")),
            .success("What is TCP?"),
        ])
        h.enqueue(2)
        await idle(h.engine)
        await eventually { h.events.firstAnswerDone() != nil }

        #expect(h.events.events.contains { if case .error(let text) = $0 { return text == "Speech recognition timed out." }; return false })
        #expect(h.events.firstAnswerDone()?.question == "What is TCP?")
        #expect(h.engine.currentMemory.turns.map(\.text) == ["What is TCP?"])
    }

    @Test("Переполнение очереди (40) выбрасывает самый старый сегмент")
    func queueOverflow() async {
        let suspender = Suspender()
        let events = LiveEventBox()
        let counter = LockedCounter()
        let engine = LiveEngine(dependencies: LiveDependencies(
            transcribe: { _ in
                if counter.next() == 1 {
                    await suspender.wait()
                    return "first"
                }
                return ""
            },
            gate: { _, _ in .answer },
            summarize: { _, _ in "S" },
            answerStream: { _ in
                AsyncThrowingStream { continuation in continuation.finish() }
            },
            context: { "" },
            contextLimit: { 16000 },
            now: { Date().timeIntervalSince1970 }
        ))
        engine.onEvent = { events.add($0) }

        engine.enqueue(wav: Data([1]))
        await eventually { events.isTranscribing }
        for _ in 0..<41 {
            engine.enqueue(wav: Data([2]))
        }
        // 41 сегмент при лимите 40 → выброшен ровно один самый старый.
        await eventually { events.overflowDrops == 1 }
        #expect(events.overflowDrops == 1)

        await suspender.resume()
        await eventually { !engine.isProcessing }
        #expect(counter.calls == 41)   // первый + 40 из очереди, без потерь
    }

    // MARK: - Память и суммаризация

    @Test("Одинаковые подряд реплики в память не дублируются")
    func memoryDedupe() async {
        let h = Harness(transcripts: [.success("What is TCP?"), .success("What is TCP?")])
        h.enqueue(2)
        await idle(h.engine)
        await eventually { h.answerer.promptsSeen.count == 1 }

        #expect(h.engine.currentMemory.turns.map(\.text) == ["What is TCP?"])
    }

    @Test("После 11 реплик старые сжимаются в выжимку, остаётся 10")
    func summarizesAfterElevenTurns() async {
        let h = Harness(transcripts: [.success("What is TCP?")])
        h.engine.setMemory(turns: (1...10).map { ChatTurn(role: "interviewer", text: "Q\($0)") }, summary: "")
        h.summarizer.push(.success("  TIME SUMMARY  "))

        h.enqueue()
        await idle(h.engine)
        await eventually { h.engine.currentMemory.summary == "TIME SUMMARY" }

        #expect(h.summarizer.calls.count == 1)
        #expect(h.summarizer.calls[0].prior == "")
        #expect(h.summarizer.calls[0].turns.map(\.text) == ["Q1"])
        #expect(h.engine.currentMemory.turns.count == 10)
        #expect(h.engine.currentMemory.turns.map(\.text) == (2...10).map { "Q\($0)" } + ["What is TCP?"])
    }

    @Test("Ошибка суммаризации: лог и пауза 60 с")
    func summaryFailureBackoff() async {
        let h = Harness(transcripts: [.success("Q11"), .success("Q12"), .success("Q13")])
        h.engine.setMemory(turns: (1...10).map { ChatTurn(role: "interviewer", text: "Q\($0)") }, summary: "")
        h.summarizer.push(.failure(LiveTestError(message: "empty summary")))

        h.enqueue()
        await idle(h.engine)
        await eventually { h.events.diags.contains("summary failed: empty summary") }
        #expect(h.engine.currentMemory.summary == "")

        h.enqueue()
        await idle(h.engine)
        #expect(h.summarizer.calls.count == 1)   // backoff

        h.clock.advance(61)
        h.enqueue()
        await idle(h.engine)
        await eventually { h.summarizer.calls.count == 2 }
        await eventually { h.engine.currentMemory.summary == "SUMMARY" }
    }

    @Test("Ответ прошлого чата не попадает в память нового (generation)")
    func staleSummaryIgnored() async {
        let suspender = Suspender()
        let events = LiveEventBox()
        let counter = LockedCounter()
        let engine = LiveEngine(dependencies: LiveDependencies(
            transcribe: { _ in "Q11" },
            gate: { _, _ in .answer },
            summarize: { _, _ in
                await suspender.wait()
                return "OLD SUMMARY"
            },
            answerStream: { _ in
                AsyncThrowingStream { continuation in continuation.finish() }
            },
            context: { "" },
            contextLimit: { 16000 },
            now: { Date().timeIntervalSince1970 }
        ))
        engine.onEvent = { events.add($0) }
        _ = counter

        engine.setMemory(turns: (1...10).map { ChatTurn(role: "interviewer", text: "Q\($0)") }, summary: "")
        engine.enqueue(wav: Data([1]))
        await eventually { engine.isProcessing == false }
        // Суммаризация висит на suspender; переключаем чат.
        engine.setMemory(turns: [ChatTurn(role: "interviewer", text: "New")], summary: "New summary")
        await suspender.resume()
        try? await Task.sleep(for: .milliseconds(50))

        #expect(engine.currentMemory.summary == "New summary")
        #expect(engine.currentMemory.turns.map(\.text) == ["New"])
    }

    @Test("setMemory фильтрует me, clearMemory сбрасывает память и hold")
    func setAndClearMemory() async {
        let h = Harness(transcripts: [.success("So walk me through")])
        h.gate.push(.wait)
        h.enqueue()
        await idle(h.engine)
        await eventually { h.engine.heldQuestion != nil }

        h.engine.clearMemory()
        #expect(h.engine.heldQuestion == nil)
        #expect(h.engine.currentMemory.turns.isEmpty)
        #expect(h.engine.currentMemory.summary == "")

        h.engine.setMemory(
            turns: [ChatTurn(role: "me", text: "mine"), ChatTurn(role: "interviewer", text: "Q")],
            summary: "S"
        )
        #expect(h.engine.currentMemory.turns == [ChatTurn(role: "interviewer", text: "Q")])
        #expect(h.engine.currentMemory.summary == "S")
    }

    @Test("dialogueText/dialoguePrefix используют память движка")
    func dialogueTextUsesMemory() async {
        let h = Harness(transcripts: [.success("What is TCP?")])
        h.enqueue()
        await idle(h.engine)
        await eventually { h.events.firstAnswerDone() != nil }

        let text = h.engine.dialogueText()
        #expect(text.contains("THIS QUESTION — answer only this:\nWhat is TCP?"))
        let prefix = h.engine.dialoguePrefix()
        #expect(prefix.contains("Conversation so far:\nInterviewer: What is TCP?"))
    }

    // MARK: - Прочее

    @Test("Ошибка стрима ответа → answerFailed")
    func answerFailureEvent() async {
        let h = Harness(transcripts: [.success("What is TCP?")])
        h.answerer.fail(with: "Couldn't finish this answer")
        h.enqueue()
        await idle(h.engine)
        await eventually { h.events.events.contains { if case .answerFailed = $0 { return true }; return false } }

        #expect(h.events.events.contains { if case .answerFailed(let id, let question, let message) = $0 { return id == 1 && question == "What is TCP?" && message == "Couldn't finish this answer" }; return false })
    }

    @Test("stop() очищает очередь и снимает флаги")
    func stopClearsWork() async {
        let suspender = Suspender()
        let counter = LockedCounter()
        let engine = LiveEngine(dependencies: LiveDependencies(
            transcribe: { _ in
                _ = counter.next()
                await suspender.wait()
                return "Q"
            },
            gate: { _, _ in .answer },
            summarize: { _, _ in "S" },
            answerStream: { _ in AsyncThrowingStream { $0.finish() } },
            context: { "" },
            contextLimit: { 16000 },
            now: { Date().timeIntervalSince1970 }
        ))
        engine.enqueue(wav: Data([1]))
        engine.enqueue(wav: Data([2]))
        await eventually { counter.calls == 1 }
        engine.stop()
        #expect(!engine.isProcessing)
        await suspender.resume()
        #expect(counter.calls == 1)   // очередь очищена: второй сегмент не взят
    }
}

/// Потокобезопасный счётчик вызовов.
final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }

    /// Сколько раз уже вызвали.
    var calls: Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}
