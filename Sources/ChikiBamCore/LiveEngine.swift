import Foundation

/// Память Live-сессии: реплики собеседника и сжатая выжимка старших.
public struct LiveMemory: Equatable, Sendable {
    public var turns: [ChatTurn]
    public var summary: String

    public init(turns: [ChatTurn] = [], summary: String = "") {
        self.turns = turns
        self.summary = summary
    }

    /// Память из сохранённого чата: без «me», все реплики — interviewer.
    public static func normalized(turns: [ChatTurn], summary: String) -> LiveMemory {
        LiveMemory(
            turns: turns
                .filter { $0.role != "me" }
                .map { ChatTurn(role: "interviewer", text: $0.text) },
            summary: summary
        )
    }
}

/// События LiveEngine для UI и лога.
public enum LiveEvent: Equatable, Sendable {
    /// Диагностика (идёт в `chikibam.log`).
    case diag(String)
    /// Ошибка распознавания/обработки — показывается в панели.
    case error(String)
    /// Идёт распознавание (для индикатора фазы).
    case transcribing(Bool)
    /// Реплика отложена: ждём продолжения («Waiting for the rest…»).
    case held(question: String, waits: Int)
    case heldCleared
    /// Реплика без ответа (`No answer needed` / `A newer line came in`).
    case skipped(question: String, reason: String)
    case answerStarted(id: Int, question: String, prompt: String)
    case answerDelta(id: Int, text: String)
    case answerStatus(id: Int, text: String)
    case answerDone(id: Int, question: String, text: String, parts: AnswerSplit.Parts)
    case answerFailed(id: Int, question: String, message: String)
    case memoryChanged(LiveMemory)
}

/// Зависимости движка (в приложении — реальные клиенты, в тестах — фейки).
public struct LiveDependencies: Sendable {
    public var transcribe: @Sendable (Data) async throws -> String
    public var gate: @Sendable (String, [String]) async throws -> GateReply
    public var summarize: @Sendable (String, [ChatTurn]) async throws -> String
    public var answerStream: @Sendable (String) -> AsyncThrowingStream<ChatStreamEvent, Error>
    public var context: @Sendable () -> String
    public var contextLimit: @Sendable () -> Int
    public var now: @Sendable () -> Double

    public init(
        transcribe: @escaping @Sendable (Data) async throws -> String,
        gate: @escaping @Sendable (String, [String]) async throws -> GateReply,
        summarize: @escaping @Sendable (String, [ChatTurn]) async throws -> String,
        answerStream: @escaping @Sendable (String) -> AsyncThrowingStream<ChatStreamEvent, Error>,
        context: @escaping @Sendable () -> String = { "" },
        contextLimit: @escaping @Sendable () -> Int = { DialogueText.defaultContextLimit },
        now: @escaping @Sendable () -> Double = { Date().timeIntervalSince1970 }
    ) {
        self.transcribe = transcribe
        self.gate = gate
        self.summarize = summarize
        self.answerStream = answerStream
        self.context = context
        self.contextLimit = contextLimit
        self.now = now
    }
}

/// Машина состояний Live-режима (порт `audio-renderer.js`: очередь сегментов,
/// гейт, hold-окно, память, суммаризация, ответ).
@MainActor
public final class LiveEngine {
    // Константы эталона.
    public static let holdSeconds: Double = 5
    public static let maxWaits = 2
    public static let queueLimit = 40
    public static let summarizeAt = 10
    public static let keepRaw = 10
    public static let summarizeBackoffSeconds: Double = 60
    public static let newerLineReason = "A newer line came in"
    public static let noAnswerReason = "No answer needed"

    private enum Action: String {
        case drop
        case answer
        case wait
        case skip
        case check
    }

    private struct QueueItem {
        var wav: Data
        var force: Bool
    }

    private struct Held {
        var text: String
        var waits: Int
        var until: Double
    }

    private let deps: LiveDependencies
    /// Подписчик событий (UI/лог). Вызывается на MainActor.
    public var onEvent: ((LiveEvent) -> Void)?

    private var queue: [QueueItem] = []
    private var held: Held?
    private var memory = LiveMemory()
    private var generation = 0
    private var processing = false
    private var transcribing = false
    private var pumpTask: Task<Void, Never>?
    private var answerTask: Task<Void, Never>?
    private var summaryTask: Task<Void, Never>?
    private var summarizingGeneration: Int?
    private var summaryFailedAt: Double?
    private var answerID = 0

    public init(dependencies: LiveDependencies) {
        self.deps = dependencies
    }

    // MARK: - Состояние

    public var isProcessing: Bool { processing }
    public var isTranscribing: Bool { transcribing }
    public var queueCount: Int { queue.count }
    public var heldQuestion: String? { held?.text }
    public var currentMemory: LiveMemory { memory }

    // MARK: - Вход: сегменты и тик VAD

    /// Поставить сегмент (WAV 16 кГц) в очередь распознавания.
    public func enqueue(wav: Data, force: Bool = false) {
        queue.append(QueueItem(wav: wav, force: force))
        if queue.count > Self.queueLimit {
            queue.removeFirst()
            emit(.diag("queue overflow, dropped oldest segment"))
        }
        startPumpIfNeeded()
    }

    /// Тик VAD (50 мс): речь или обработка продлевают hold, тишина — снимают.
    public func tick(anyVoice: Bool) {
        guard var current = held else { return }
        let now = deps.now()
        if anyVoice || processing {
            current.until = now + Self.holdSeconds
            held = current
            return
        }
        if now >= current.until && queue.isEmpty {
            held = nil
            emit(.heldCleared)
            emit(.diag("held line answered after quiet: \"\(String(current.text.prefix(120)))\""))
            remember(current.text)
            startAnswer(question: current.text)
        }
    }

    // MARK: - Память

    public func clearMemory() {
        takeHeldItem()
        generation += 1
        memory = LiveMemory()
        summarizingGeneration = nil
        emit(.memoryChanged(memory))
    }

    /// Память другого чата (при переключении). Незавершённая суммаризация
    /// предыдущего чата уже не применится — её отсекает `generation`.
    public func setMemory(turns: [ChatTurn], summary: String) {
        takeHeldItem()
        generation += 1
        summarizingGeneration = nil
        memory = LiveMemory.normalized(turns: turns, summary: summary)
        emit(.memoryChanged(memory))
    }

    @discardableResult
    private func remember(_ text: String) -> Bool {
        let line = text.trimmed
        if line.isEmpty { return false }
        if memory.turns.last?.text == line { return false }
        memory.turns.append(ChatTurn(role: "interviewer", text: line))
        emit(.memoryChanged(memory))
        maybeSummarize()
        return true
    }

    private func maybeSummarize() {
        if summarizingGeneration != nil { return }
        let now = deps.now()
        if let failedAt = summaryFailedAt, now - failedAt < Self.summarizeBackoffSeconds { return }
        if memory.turns.count <= Self.summarizeAt { return }
        let end = memory.turns.count - Self.keepRaw
        if end <= 0 { return }

        let slice = memory.turns.prefix(end).map { ChatTurn(role: $0.role, text: LiveGate.clip($0.text)) }
        let prior = memory.summary
        let gen = generation
        summarizingGeneration = gen
        let summarize = deps.summarize
        summaryTask = Task { [weak self] in
            do {
                let summary = try await summarize(prior, slice)
                self?.finishSummary(summary, end: end, generation: gen)
            } catch {
                self?.failSummary(error, generation: gen)
            }
        }
    }

    private func finishSummary(_ summary: String, end: Int, generation gen: Int) {
        defer {
            if summarizingGeneration == gen { summarizingGeneration = nil }
        }
        guard gen == generation else { return }
        let text = summary.trimmed
        if text.isEmpty {
            summaryFailedAt = deps.now()
            emit(.diag("summary failed: empty summary"))
            return
        }
        memory.summary = text
        memory.turns.removeFirst(min(end, memory.turns.count))
        emit(.memoryChanged(memory))
    }

    private func failSummary(_ error: Error, generation gen: Int) {
        if summarizingGeneration == gen { summarizingGeneration = nil }
        guard gen == generation else { return }
        summaryFailedAt = deps.now()
        emit(.diag("summary failed: \(Self.describe(error))"))
    }

    // MARK: - Тексты запроса

    /// Запрос для ответа на последнюю реплику (диалог с памятью и фоном чата).
    public func dialogueText(focus: String = "") -> String {
        DialogueText.text(
            focus: focus,
            context: deps.context(),
            contextLimit: deps.contextLimit(),
            summary: memory.summary,
            turns: memory.turns
        )
    }

    /// Префикс расшифровки для напечатанных вопросов и скриншотов.
    public func dialoguePrefix() -> String {
        DialogueText.prefix(
            context: deps.context(),
            contextLimit: deps.contextLimit(),
            summary: memory.summary,
            turns: memory.turns
        )
    }

    // MARK: - Ответ

    /// Запустить стрим ответа на реплику `question`.
    public func startAnswer(question: String, focus: String = "") {
        let prompt = dialogueText(focus: focus)
        answerID += 1
        let id = answerID
        emit(.answerStarted(id: id, question: question, prompt: prompt))
        let stream = deps.answerStream(prompt)
        answerTask = Task { [weak self] in
            var text = ""
            do {
                for try await event in stream {
                    switch event {
                    case .delta(let delta):
                        text += delta
                        self?.emit(.answerDelta(id: id, text: delta))
                    case .status(let status):
                        self?.emit(.answerStatus(id: id, text: status))
                    }
                }
                self?.emit(.answerDone(id: id, question: question, text: text, parts: AnswerSplit.split(text)))
            } catch {
                self?.emit(.answerFailed(id: id, question: question, message: Self.describe(error)))
            }
        }
    }

    /// Остановить движок (выключение Live, выход из приложения).
    public func stop() {
        pumpTask?.cancel()
        summaryTask?.cancel()
        answerTask?.cancel()
        queue.removeAll()
        held = nil
        processing = false
        transcribing = false
        summarizingGeneration = nil
    }

    // MARK: - Очередь и гейт

    private func startPumpIfNeeded() {
        guard !processing else { return }
        processing = true
        pumpTask = Task { [weak self] in
            await self?.runPump()
        }
    }

    private func runPump() async {
        var deferred: String?

        func showDeferred() {
            guard let pending = deferred else { return }
            deferred = nil
            emit(.skipped(question: pending, reason: Self.newerLineReason))
        }

        while !queue.isEmpty {
            let item = queue.removeFirst()
            transcribing = true
            emit(.transcribing(true))

            let transcript: String
            do {
                transcript = try await deps.transcribe(item.wav).trimmed
            } catch {
                transcribing = false
                emit(.transcribing(false))
                if error is CancellationError || Task.isCancelled { break }
                emit(.error(Self.describe(error)))
                continue
            }
            transcribing = false
            emit(.transcribing(false))

            let first = LiveGate.classify(transcript, force: item.force)
            if first == .drop {
                emit(.diag("interviewer \"\(String(transcript.prefix(180)))\" → drop"))
                continue
            }

            let previous = takeHeldItem()
            let text = previous.map { "\($0.text) \(transcript)" } ?? transcript

            var action: Action
            let combined = (previous != nil && first == .check)
                ? LiveGate.classify(text, force: item.force)
                : first
            switch combined {
            case .answer: action = .answer
            case .drop: action = .skip
            case .check: action = .check
            }
            if action == .check {
                action = await runGate(text)
            }
            if action == .wait && (previous?.waits ?? 0) >= Self.maxWaits {
                action = .answer
            }
            emit(.diag("interviewer \"\(String(text.prefix(180)))\" → \(action.rawValue)"))

            if action == .wait {
                showDeferred()
                holdLine(text, waits: (previous?.waits ?? 0) + 1)
                continue
            }

            remember(text)
            showDeferred()
            if action == .answer {
                deferred = text
            } else {
                emit(.skipped(question: text, reason: Self.noAnswerReason))
            }
        }

        if let pending = deferred {
            deferred = nil
            startAnswer(question: pending)
        }

        transcribing = false
        processing = false
        if !queue.isEmpty {
            startPumpIfNeeded()
        }
    }

    /// Гейт падает открытым: ошибка или медленный ответ = answer.
    private func runGate(_ line: String) async -> Action {
        let before = memory.turns.suffix(3).map { $0.text }
        do {
            let verdict = try await deps.gate(line, Array(before))
            switch verdict {
            case .wait: return .wait
            case .skip: return .skip
            case .answer: return .answer
            }
        } catch {
            emit(.diag("gate failed, answering: \(Self.describe(error))"))
            return .answer
        }
    }

    private func holdLine(_ text: String, waits: Int) {
        held = Held(text: text, waits: waits, until: deps.now() + Self.holdSeconds)
        emit(.held(question: text, waits: waits))
    }

    /// Забрать отложенную реплику. Результат часто не нужен (`clearMemory`/`setMemory`
    /// просто сбрасывают hold) — поэтому `@discardableResult`.
    @discardableResult
    private func takeHeldItem() -> Held? {
        let current = held
        held = nil
        if current != nil { emit(.heldCleared) }
        return current
    }

    /// Забрать отложенную реплику (например, при выключении Live) — как `takeHeld` эталона.
    public func takeHeld() -> String? {
        takeHeldItem()?.text
    }

    /// Вспомнить реплику без ответа (например, при выключении Live).
    public func rememberLine(_ text: String) {
        remember(text)
    }

    // MARK: - Внутреннее

    private func emit(_ event: LiveEvent) {
        onEvent?(event)
    }

    static func describe(_ error: Error) -> String {
        if let localized = error as? LocalizedError, let description = localized.errorDescription {
            return description
        }
        return String(describing: error)
    }
}
