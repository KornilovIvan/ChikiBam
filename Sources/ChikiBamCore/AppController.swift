import Foundation

/// События AppController для UI и лога.
public enum AppEvent: Equatable, Sendable {
    /// Транскрипт изменился (перерисовать ConversationView / SolutionPanel).
    case transcriptChanged
    /// Начался новый ответ (эталон: `solutionDismissed = false` в `run`).
    case runStarted
    /// Чаты изменились (сайдбар, заголовок).
    case chatsChanged
    /// Боковая панель чатов свернута/развёрнута.
    case sidebarChanged(Bool)
    /// Настройки перечитаны из `SettingsStore`.
    case settingsChanged
    /// Live включён/выключен.
    case liveChanged(Bool)
    /// В Live идёт распознавание (индикатор в шапке).
    case liveTranscribing(Bool)
    /// Идёт ручная запись (⌘⇧R вне Live).
    case manualRecording(Bool)
    /// Уведомление под mic-bar (`nil` — скрыть).
    case status(String?)
    /// Показать решение (`nil` — закрыть панель Solution).
    case solution(String?)
    /// Строка в `chikibam.log`.
    case log(String)
}

/// Ошибки AppController.
public enum AppError: Error, Equatable, LocalizedError {
    case screenCapture
    case audioUnavailable

    public var errorDescription: String? {
        switch self {
        case .screenCapture: return "Could not capture the screen"
        case .audioUnavailable: return "Audio recording is not available"
        }
    }
}

/// Внешние зависимости приложения: клиенты, снимок экрана, время, лог.
public struct AppDependencies: Sendable {
    public var loadSettings: @Sendable () -> AppSettings
    public var transcribe: @Sendable (Data, AppSettings) async throws -> String
    /// Одноразовый запрос (gate/summarize): сообщения, настройки, maxTokens, таймаут в секундах.
    public var complete: @Sendable ([ChatPromptMessage], AppSettings, Int, Double?) async throws -> String
    /// Поток ответа: содержимое, настройки, канал, флаг `dialogue`.
    public var answerStream: @Sendable (UserContent, AppSettings, EndpointKind, Bool) -> AsyncThrowingStream<ChatStreamEvent, Error>
    /// Снимок экрана как data-URI (`data:image/jpeg;base64,…`) или `nil`.
    public var captureScreen: @Sendable () async -> String?
    public var now: @Sendable () -> Double
    public var log: @Sendable (String) -> Void
    /// Через сколько гаснет обычное уведомление (эталон: 4.5 с).
    public var noticeTimeout: Duration

    public init(
        loadSettings: @escaping @Sendable () -> AppSettings,
        transcribe: @escaping @Sendable (Data, AppSettings) async throws -> String,
        complete: @escaping @Sendable ([ChatPromptMessage], AppSettings, Int, Double?) async throws -> String,
        answerStream: @escaping @Sendable (UserContent, AppSettings, EndpointKind, Bool) -> AsyncThrowingStream<ChatStreamEvent, Error>,
        captureScreen: @escaping @Sendable () async -> String?,
        now: @escaping @Sendable () -> Double = { Date().timeIntervalSince1970 },
        log: @escaping @Sendable (String) -> Void = { _ in },
        noticeTimeout: Duration = .milliseconds(4500)
    ) {
        self.loadSettings = loadSettings
        self.transcribe = transcribe
        self.complete = complete
        self.answerStream = answerStream
        self.captureScreen = captureScreen
        self.now = now
        self.log = log
        self.noticeTimeout = noticeTimeout
    }
}

/// Звуковая часть Live и ручной записи (реализуется в приложении).
@MainActor
public protocol LiveAudioBridge: AnyObject {
    func startLive()
    func stopLive()
    /// Принудительно дорезать текущий сегмент (⌘⇧R в Live).
    func forceCutLive()
    func startManualRecording()
    /// Остановить ручную запись; `nil` — запись слишком короткая.
    func stopManualRecording() -> Data?
    var isManualRecording: Bool { get }    /// Текущий уровень звука (RMS 0…1); 0, когда запись не идёт.
    var level: Float { get }
    /// В текущем тике есть голос (эталон: `anyVoice`).
    var isSpeaking: Bool { get }}

/// Потокобезопасная ячейка: значения читаются из `@Sendable`-замыканий движка.
final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Value

    init(_ value: Value) {
        storage = value
    }

    var value: Value {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }
        set {
            lock.lock()
            storage = newValue
            lock.unlock()
        }
    }
}

/// Связка приложения без UI: настройки, вопросы/скриншоты, Live, чаты и транскрипт
/// (порт `run`/`askText`/`askScreen`/`clearAll`/`toggleLive`/`toggleRecording`).
@MainActor
public final class AppController {
    /// Вопрос по умолчанию для скриншота, когда в Live уже есть расшифровка.
    public static let screenDefaultAsk =
        "Find the one question on the screen and answer it using the conversation above."
    /// Вопрос по умолчанию для скриншота без расшифровки (как `SCREEN_ASK` в main.js).
    public static let screenAsk =
        "This is a screenshot of my screen. Find the ONE question or task I need to answer right now. "
        + "It is usually the main, biggest or most central question: an interview question, a test or quiz question, "
        + "or a coding problem. Ignore everything else on the screen: menus, tabs, sidebars, chat messages, comments, "
        + "ads, emails, unrelated code and other windows. Do not describe the screen or list what you see. "
        + "Read that question and any options, examples or constraints carefully, then answer it. "
        + "If it is multiple choice, say which option is right and why. "
        + "If there is no question at all, say in one short line what is on the screen."
    /// Максимум ожидающих вопросов (как в эталоне).
    public static let maxQueued = 3

    private struct AskRequest: Sendable {
        var label: String
        var text: String
        var dialogue: Bool
        var includesScreen: Bool
    }

    public private(set) var model = TranscriptModel()
    public let chats: ChatsController
    public let liveEngine: LiveEngine
    public var onEvent: ((AppEvent) -> Void)?

    public private(set) var settings: AppSettings
    public private(set) var isLive = false
    public private(set) var isBusy = false
    public private(set) var isTranscribingLive = false
    /// Текущее уведомление показывается как «занятость» (эталон: `setStatus(text, 'busy')`).
    public private(set) var noticeBusy = false
    public var isManualRecording: Bool { audio?.isManualRecording ?? false }
    /// Сколько вопросов ждёт в очереди.
    public var queuedCount: Int { queue.count }

    private let deps: AppDependencies
    private let settingsBox: Locked<AppSettings>
    private let contextBox: Locked<String>
    private let contextLimitBox: Locked<Int>
    private weak var audio: LiveAudioBridge?

    private var queue: [AskRequest] = []
    private var requests: [Int: AskRequest] = [:]
    private var answerSerial = 0
    private var batcher = StreamBatcher()
    private var liveBatcher = StreamBatcher()
    private var currentTask: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?
    private var liveAnswerIDs: [Int: Int] = [:]
    /// Момент старта Live/ручной записи в мс (эталон: `since: Date.now()`).
    private var micSinceMs: Double = 0

    public init(dependencies: AppDependencies, chats: ChatsController) {
        self.deps = dependencies
        self.chats = chats
        let loaded = dependencies.loadSettings()
        self.settings = loaded

        let settingsBox = Locked(loaded)
        let contextBox = Locked("")
        let contextLimitBox = Locked(loaded.contextLimit)
        self.settingsBox = settingsBox
        self.contextBox = contextBox
        self.contextLimitBox = contextLimitBox

        let deps = dependencies
        let engine = LiveEngine(dependencies: LiveDependencies(
            transcribe: { wav in
                try await deps.transcribe(wav, settingsBox.value)
            },
            gate: { line, before in
                let reply = try await deps.complete(
                    ChatRequest.gateMessages(line: line, before: before),
                    settingsBox.value,
                    600,
                    3.5
                )
                return ChatRequest.parseGateReply(reply)
            },
            summarize: { prior, turns in
                try await deps.complete(
                    ChatRequest.summarizeMessages(summary: prior, turns: turns),
                    settingsBox.value,
                    1500,
                    nil
                )
            },
            answerStream: { prompt in
                deps.answerStream(.text(prompt), settingsBox.value, .text, true)
            },
            context: { contextBox.value },
            contextLimit: { contextLimitBox.value },
            now: { deps.now() }
        ))
        self.liveEngine = engine

        engine.onEvent = { [weak self] event in
            self?.handleLiveEvent(event)
        }
        chats.onEvent = { [weak self] event in
            switch event {
            case .changed:
                self?.emit(.chatsChanged)
            case .sidebarChanged(let open):
                self?.emit(.sidebarChanged(open))
            case .saveFailed(let message):
                self?.emit(.log("chat save failed: \(message)"))
            }
        }
    }

    // MARK: - Настройки

    /// Перечитать настройки из `SettingsStore` без перезапуска.
    public func reloadSettings() {
        let loaded = deps.loadSettings()
        settings = loaded
        settingsBox.value = loaded
        contextLimitBox.value = loaded.contextLimit
        emit(.settingsChanged)
    }

    // MARK: - Чаты

    /// Загрузить чаты и восстановить транскрипт/память активного чата (старт приложения).
    public func loadChats() {
        chats.load()
        adoptActiveChat(restoreTranscript: true)
        emit(.chatsChanged)
        emit(.transcriptChanged)
        emit(.solution(model.lastSolution))
    }

    /// Переключиться на чат (пока идёт ответ — нельзя, как в эталоне).
    @discardableResult
    public func selectChat(id: String) -> Bool {
        if isBusy {
            notify("Wait for the answer to finish")
            return false
        }
        guard chats.select(id: id) != nil else { return false }
        adoptActiveChat(restoreTranscript: true)
        emit(.chatsChanged)
        emit(.transcriptChanged)
        emit(.solution(model.lastSolution))
        return true
    }

    /// Создать новый чат.
    @discardableResult
    public func newChat() -> Bool {
        if isBusy {
            notify("Wait for the answer to finish")
            return false
        }
        guard chats.newChat() != nil else { return false }
        adoptActiveChat(restoreTranscript: true)
        emit(.chatsChanged)
        emit(.transcriptChanged)
        emit(.solution(nil))
        return true
    }

    /// Удалить чат.
    @discardableResult
    public func deleteChat(id: String) -> Bool {
        if isBusy && id == chats.activeID {
            notify("Wait for the answer to finish")
            return false
        }
        guard chats.delete(id: id) != nil else { return false }
        // При удалении активного чата активным стал другой — показываем его.
        adoptActiveChat(restoreTranscript: true)
        emit(.chatsChanged)
        emit(.transcriptChanged)
        emit(.solution(model.lastSolution))
        return true
    }

    /// Сохранить контекст чата (ContextSheet → Save).
    @discardableResult
    public func setChatContext(_ text: String, for id: String? = nil) -> Bool {
        let target = id ?? chats.activeID
        guard chats.chats.contains(where: { $0.id == target }) else { return false }
        chats.setContext(text, limit: settings.contextLimit, for: target)
        if target == chats.activeID {
            contextBox.value = chats.activeChat.context
        }
        let saved = chats.activeChat
        let cleared = saved.id == target && saved.context.isEmpty
        notify(cleared ? "Context cleared" : "Context saved for this chat")
        emit(.chatsChanged)
        return true
    }

    /// Синхронизировать память движка, контекст и транскрипт с активным чатом.
    private func adoptActiveChat(restoreTranscript: Bool) {
        let chat = chats.activeChat
        liveEngine.setMemory(turns: chat.turns, summary: chat.summary)
        contextBox.value = chat.context
        if restoreTranscript {
            model.load(chat: chat)
        }
    }

    // MARK: - Вопросы

    /// Напечатанный вопрос (Enter в поле ввода / `--ask-test`).
    public func askTyped(_ text: String) {
        let trimmed = text.trimmed
        guard !trimmed.isEmpty else { return }
        let heard = liveEngine.dialoguePrefix()
        let payload = heard.isEmpty
            ? trimmed
            : "\(heard)\n\nThe candidate typed this request:\n\(trimmed)"
        enqueue(AskRequest(label: trimmed, text: payload, dialogue: !heard.isEmpty, includesScreen: false))
    }

    /// Вопрос по скриншоту (⌘⇧Enter / кнопка Send screen).
    public func askScreen(_ text: String = "") {
        let trimmed = text.trimmed
        let label = trimmed.isEmpty ? TranscriptModel.screenLabel : trimmed
        let heard = liveEngine.dialoguePrefix()
        let body: String
        if heard.isEmpty {
            body = trimmed
        } else {
            body = "\(heard)\n\n\(trimmed.isEmpty ? Self.screenDefaultAsk : trimmed)"
        }
        enqueue(AskRequest(label: label, text: body, dialogue: !heard.isEmpty, includesScreen: true))
    }

    /// Ответ на реплику из памяти Live (ручная запись): промпт — `dialogueText`
    /// (как `answer()` эталона).
    public func answerFromTranscript(_ transcript: String) {
        let prompt = liveEngine.dialogueText()
        enqueue(AskRequest(label: transcript, text: prompt, dialogue: true, includesScreen: false))
    }

    /// Повторить ответ по id bot-элемента (кнопка Retry).
    public func retry(id: Int) {
        let question = model.retry(id: id)
        model.dismissRetry(id: id)
        emit(.transcriptChanged)
        if let request = requests[id] {
            enqueue(request)
        } else if let question {
            askTyped(question)
        }
    }

    /// Повторить вопрос из error-элемента (`error.retryQuestion`).
    public func retry(question: String) {
        model.dismissRetry(question: question)
        emit(.transcriptChanged)
        askTyped(question)
    }

    /// ⌘⇧K: очистить транскрипт, решение, память и активный чат.
    public func clearAll() {
        model.setStatus(nil)
        model.clear()
        batcher.reset()
        liveBatcher.reset()
        requests.removeAll()
        liveAnswerIDs.removeAll()
        chats.clearActive()
        contextBox.value = ""
        liveEngine.clearMemory()
        clearNotice()
        emit(.status(nil))
        emit(.solution(nil))
        emit(.transcriptChanged)
        emit(.chatsChanged)
    }

    /// Сохранить чаты немедленно (выход из приложения).
    public func flush() {
        chats.flush()
    }

    // MARK: - Live и ручная запись

    public func setAudioBridge(_ bridge: LiveAudioBridge) {
        audio = bridge
    }

    /// Состояние шапки: режим/фаза/уровень/начало отсчёта (эталон: `audio-state`).
    public func micState() -> MicState {
        let mode: MicMode
        if isManualRecording {
            mode = .recording
        } else if isLive {
            mode = .live
        } else {
            mode = .off
        }
        var phase: MicPhase = .idle
        if isTranscribingLive {
            phase = .transcribing
        } else if mode != .off, audio?.isSpeaking ?? false {
            phase = .speech
        }
        let rms = mode == .off ? 0 : (audio?.level ?? 0)
        return MicState(
            mode: mode,
            phase: phase,
            level: MicStatus.meterLevel(rms: rms),
            since: mode == .off ? 0 : micSinceMs
        )
    }

    public func toggleLive() {
        setLive(!isLive)
    }

    /// Включить/выключить Live-прослушивание.
    public func setLive(_ on: Bool) {
        guard on != isLive else { return }
        if on {
            guard let audio else {
                notify("Audio recording is not available")
                return
            }
            audio.startLive()
            isLive = true
            micSinceMs = deps.now() * 1000
            emit(.liveChanged(true))
            emit(.log("live: on"))
        } else {
            audio?.stopLive()
            isLive = false
            micSinceMs = 0
            if let text = liveEngine.takeHeld() {
                liveEngine.rememberLine(text)
                let append = model.skip(text, reason: "Live stopped")
                chats.append(append)
            }
            emit(.liveChanged(false))
            emit(.transcriptChanged)
            emit(.log("live: off"))
        }
    }

    /// ⌘⇧R: в Live — дорезать реплику сейчас; вне Live — ручная запись/стоп.
    public func toggleRecord() async {
        if isLive {
            audio?.forceCutLive()
            return
        }
        guard let audio else {
            notify("Audio recording is not available")
            return
        }
        if audio.isManualRecording {
            micSinceMs = 0
            guard let wav = audio.stopManualRecording() else {
                emit(.manualRecording(false))
                notify("Nothing recorded")
                return
            }
            emit(.manualRecording(false))
            await transcribeManual(wav)
            return
        }
        if isBusy { return }
        audio.startManualRecording()
        micSinceMs = deps.now() * 1000
        emit(.manualRecording(true))
    }

    private func transcribeManual(_ wav: Data) async {
        do {
            let transcript = try await deps.transcribe(wav, settings).trimmed
            guard !transcript.isEmpty else {
                notify("No speech detected")
                return
            }
            liveEngine.rememberLine(transcript)
            answerFromTranscript(transcript)
        } catch {
            let message = Self.describe(error)
            let append = model.addError(message)
            chats.append(append)
            emit(.transcriptChanged)
        }
    }

    // MARK: - Очередь запросов (`run`)

    private func enqueue(_ request: AskRequest) {
        if isBusy {
            if queue.count < Self.maxQueued {
                queue.append(request)
                setBusyStatus("Queued — answering after this one")
            } else {
                let note = "Not queued — three questions are already waiting"
                let text = request.label.isEmpty ? note : "\(note): \(request.label)"
                let append = model.addError(text)
                chats.append(append)
                setBusyStatus(note)
                emit(.transcriptChanged)
            }
            return
        }
        startRun(request)
    }

    private func startRun(_ request: AskRequest) {
        isBusy = true
        clearNotice()
        let id = nextAnswerID()
        requests[id] = request
        if requests.count > 50, let oldest = requests.keys.min() {
            requests.removeValue(forKey: oldest)
        }
        batcher.reset()
        emit(.runStarted)
        setBusyStatus("Thinking…")
        if let append = model.ask(request.label, kind: request.includesScreen ? .screen : .question) {
            chats.append(append)
        }
        model.answerStarted(id: id, question: request.label)
        emit(.transcriptChanged)
        currentTask = Task { [weak self] in
            await self?.perform(request, id: id)
        }
    }

    private func perform(_ request: AskRequest, id: Int) async {
        do {
            try await execute(request, id: id)
        } catch {
            handleFailure(error, id: id)
        }
        model.setStatus(nil)
        clearStatus()
        emit(.transcriptChanged)
        isBusy = false
        currentTask = nil
        if !queue.isEmpty {
            let next = queue.removeFirst()
            startRun(next)
        }
    }

    private func execute(_ request: AskRequest, id: Int) async throws {
        let settings = self.settings
        var content = UserContent.text(request.text)
        var kind: EndpointKind = .text
        if request.includesScreen {
            guard let dataURI = await deps.captureScreen() else {
                throw AppError.screenCapture
            }
            let text = request.text.isEmpty ? Self.screenAsk : request.text
            content = .parts([.text(text), .image(base64DataURI: dataURI)])
            kind = .vision
        }

        var answer = ""
        for try await event in deps.answerStream(content, settings, kind, request.dialogue) {
            switch event {
            case .delta(let delta):
                guard !delta.isEmpty else { continue }
                answer += delta
                model.delta(id: id, text: delta)
                if model.currentStatus != nil {
                    model.setStatus(nil)
                }
                if batcher.push(delta, now: deps.now()) != nil {
                    emit(.transcriptChanged)
                    if let solution = model.botAnswer(id: id)?.solution, !solution.isEmpty {
                        emit(.solution(solution))
                    }
                }
            case .status(let text):
                model.setStatus(text)
                emit(.status(text))
                emit(.transcriptChanged)
            }
        }

        _ = batcher.flush()
        if let append = model.completed(id: id, text: answer.isEmpty ? nil : answer) {
            chats.append(append)
        }
        let solution = AnswerSplit.split(answer).solution
        emit(.solution(solution.isEmpty ? nil : solution))
    }

    private func handleFailure(_ error: Error, id: Int) {
        _ = batcher.flush()
        let message = Self.describe(error)
        let stalled = Self.isStalledMessage(message)
        if let append = model.failed(id: id, message: message, retryable: stalled) {
            chats.append(append)
        }
        if !stalled {
            emit(.solution(nil))
        }
        let keptPartial = model.botAnswer(id: id)?.state == .failed
        emit(.log(stalled && keptPartial ? "run stalled with partial: \(message)" : "run failed: \(message)"))
    }

    private func nextAnswerID() -> Int {
        answerSerial += 1
        return answerSerial
    }

    // MARK: - События LiveEngine → транскрипт/чат

    private func handleLiveEvent(_ event: LiveEvent) {
        switch event {
        case .diag(let text):
            emit(.log(text))
        case .error(let text):
            let append = model.addError(text)
            chats.append(append)
            emit(.log("shown error: \(String(text.prefix(400)))"))
            emit(.transcriptChanged)
        case .transcribing(let flag):
            isTranscribingLive = flag
            emit(.liveTranscribing(flag))
        case .held(let question, _):
            model.hold(question)
            emit(.transcriptChanged)
        case .heldCleared:
            model.clearHeld()
            emit(.transcriptChanged)
        case .skipped(let question, let reason):
            let append = model.skip(question, reason: reason)
            chats.append(append)
            emit(.transcriptChanged)
        case .answerStarted(let engineID, let question, _):
            let id = nextAnswerID()
            liveAnswerIDs[engineID] = id
            if let append = model.ask(question, kind: .live) {
                chats.append(append)
            }
            model.answerStarted(id: id, question: question)
            emit(.transcriptChanged)
        case .answerDelta(let engineID, let text):
            guard let id = liveAnswerIDs[engineID] else { return }
            model.delta(id: id, text: text)
            if liveBatcher.push(text, now: deps.now()) != nil {
                emit(.transcriptChanged)
                if let solution = model.botAnswer(id: id)?.solution, !solution.isEmpty {
                    emit(.solution(solution))
                }
            }
        case .answerStatus(let engineID, let text):
            guard liveAnswerIDs[engineID] != nil else { return }
            model.setStatus(text)
            noticeBusy = true
            emit(.status(text))
            emit(.transcriptChanged)
        case .answerDone(let engineID, _, let text, let parts):
            guard let id = liveAnswerIDs.removeValue(forKey: engineID) else { return }
            _ = liveBatcher.flush()
            if let append = model.completed(id: id, text: text.isEmpty ? nil : text) {
                chats.append(append)
            }
            emit(.solution(parts.solution.isEmpty ? nil : parts.solution))
            emit(.transcriptChanged)
        case .answerFailed(let engineID, _, let message):
            guard let id = liveAnswerIDs.removeValue(forKey: engineID) else { return }
            _ = liveBatcher.flush()
            let stalled = Self.isStalledMessage(message)
            if let append = model.failed(id: id, message: message, retryable: stalled) {
                chats.append(append)
            }
            if !stalled {
                emit(.solution(nil))
            }
            let keptPartial = model.botAnswer(id: id)?.state == .failed
            emit(.log(stalled && keptPartial ? "run stalled with partial: \(message)" : "run failed: \(message)"))
            emit(.transcriptChanged)
        case .memoryChanged(let memory):
            chats.setMemory(turns: memory.turns, summary: memory.summary)
        }
    }

    // MARK: - Статусы

    private func setBusyStatus(_ text: String) {
        clearNotice()
        noticeBusy = true
        emit(.status(text))
    }

    private func clearStatus() {
        clearNotice()
        emit(.status(nil))
    }

    /// Обычное уведомление с автогашением (эталон: `setStatus(text)` + 4.5 с).
    private func notify(_ text: String) {
        clearNotice()
        emit(.status(text))
        let timeout = deps.noticeTimeout
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            self?.emit(.status(nil))
        }
    }

    private func clearNotice() {
        noticeTask?.cancel()
        noticeTask = nil
        noticeBusy = false
    }

    // MARK: - Внутреннее

    private func emit(_ event: AppEvent) {
        if case .log(let text) = event {
            deps.log(text)
        }
        onEvent?(event)
    }

    /// Текст ошибки для пользователя (`LocalizedError`, как `err.message` эталона).
    static func describe(_ error: Error) -> String {
        if let localized = error as? LocalizedError, let description = localized.errorDescription {
            return description
        }
        return String(describing: error)
    }

    /// Обрыв стрима (как `stalled` в эталоне): можно повторить.
    static func isStalledMessage(_ message: String) -> Bool {
        message.contains("Couldn't finish this answer") || message.contains("didn't start in time")
    }
}
