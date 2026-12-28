import Foundation

/// Ошибки запроса к LLM.
public enum ChatError: Error, Equatable, Sendable {
    case missingKey(EndpointKind)
    case http(status: Int, message: String)
    /// Стрим замолчал: `started == true`, если часть ответа уже пришла.
    case stalled(started: Bool)
    case timeout
    case emptyResponse
    case transport(String)
    case badURL

    public var message: String {
        switch self {
        case .missingKey(let kind):
            return ChatRequest.missingKey(kind)
        case .http(_, let message):
            return message
        case .stalled(let started):
            return started
                ? "Couldn't finish this answer"
                : "The answer didn't start in time. Try again."
        case .timeout:
            return "The request timed out."
        case .emptyResponse:
            return "empty summary"
        case .transport(let message):
            return message
        case .badURL:
            return "Could not reach the server"
        }
    }
}

extension ChatError: LocalizedError {
    public var errorDescription: String? { message }
}

/// События стрима ответа.
public enum ChatStreamEvent: Equatable, Sendable {
    /// Очередная порция текста ответа.
    case delta(String)
    /// Служебный статус для UI («Groq free limit reached — retrying in 12s…»).
    case status(String)
}

/// Учёт активности стрима для watchdog.
actor StreamActivity {
    private let clock = ContinuousClock()
    private var startedAt: ContinuousClock.Instant
    private var lastAt: ContinuousClock.Instant
    private var sawFirstByte = false
    private var stalled = false

    init() {
        let now = ContinuousClock().now
        startedAt = now
        lastAt = now
    }

    func touch() {
        lastAt = ContinuousClock().now
        sawFirstByte = true
    }

    func markStalled() {
        stalled = true
    }

    var wasStalled: Bool { stalled }

    /// Тишина дольше допустимой: до первого байта — `firstByte`, после — `idle`.
    func isStalled(firstByte: Duration, idle: Duration) -> Bool {
        let now = ContinuousClock().now
        if !sawFirstByte {
            return now - startedAt > firstByte
        }
        return now - lastAt > idle
    }
}

/// Переносной буфер частичного ответа (пишет поток, читает вызывающий после await).
private final class PartialText: @unchecked Sendable {
    var text = ""
}

/// Клиент чата: SSE-стрим ответа и одноразовые запросы (gate, summarize).
public struct ChatClient: Sendable {
    public struct Configuration: Sendable {
        /// Ожидание первого байта (20 с).
        public var firstByteTimeout: Duration
        /// Тишина после первого байта (15 с).
        public var idleTimeout: Duration
        /// Шаг проверки watchdog.
        public var watchdogTick: Duration
        /// Шаг обратного отсчёта при 429.
        public var countdownTick: Duration

        public init(
            firstByteTimeout: Duration = .seconds(20),
            idleTimeout: Duration = .seconds(15),
            watchdogTick: Duration = .milliseconds(250),
            countdownTick: Duration = .seconds(1)
        ) {
            self.firstByteTimeout = firstByteTimeout
            self.idleTimeout = idleTimeout
            self.watchdogTick = watchdogTick
            self.countdownTick = countdownTick
        }
    }

    private let transport: any HTTPTransport
    private let configuration: Configuration
    private let log: @Sendable (String) -> Void

    public init(
        transport: any HTTPTransport = URLSessionTransport(),
        configuration: Configuration = Configuration(),
        log: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.transport = transport
        self.configuration = configuration
        self.log = log
    }

    // MARK: - Стрим ответа

    /// Поток событий: порции текста и статусы ретраев.
    public func stream(
        content: UserContent,
        settings: AppSettings,
        kind: EndpointKind = .text,
        model: String? = nil,
        dialogue: Bool = false
    ) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        makeStream(
            content: content,
            settings: settings,
            kind: kind,
            model: model,
            dialogue: dialogue,
            canceller: TaskCanceller()
        )
    }

    /// Собрать полный текст ответа с колбэком на каждое событие.
    /// Отмена задачи-вызывающего прерывает и стрим.
    public func answer(
        content: UserContent,
        settings: AppSettings,
        kind: EndpointKind = .text,
        model: String? = nil,
        dialogue: Bool = false,
        onEvent: @escaping @Sendable (ChatStreamEvent) -> Void = { _ in }
    ) async throws -> String {
        let canceller = TaskCanceller()
        let events = makeStream(
            content: content,
            settings: settings,
            kind: kind,
            model: model,
            dialogue: dialogue,
            canceller: canceller
        )
        return try await withTaskCancellationHandler {
            var answer = ""
            for try await event in events {
                onEvent(event)
                if case .delta(let delta) = event { answer += delta }
            }
            if Task.isCancelled { throw CancellationError() }
            return answer
        } onCancel: {
            canceller.cancelAll()
        }
    }

    private func makeStream(
        content: UserContent,
        settings: AppSettings,
        kind: EndpointKind,
        model: String?,
        dialogue: Bool,
        canceller: TaskCanceller
    ) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await runStream(
                        content: content,
                        settings: settings,
                        kind: kind,
                        model: model,
                        dialogue: dialogue,
                        canceller: canceller,
                        emit: { continuation.yield($0) }
                    )
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            canceller.add { task.cancel() }
            continuation.onTermination = { _ in canceller.cancelAll() }
        }
    }

    // MARK: - Одноразовый ответ (gate / summarize)

    /// Нестримовый запрос: `temperature 0.2`, модель из настроек (`chatModel`).
    public func complete(
        messages: [ChatPromptMessage],
        settings: AppSettings,
        maxTokens: Int,
        timeout: Duration? = nil
    ) async throws -> String {
        let endpoint = Endpoints.endpoint(settings, kind: .text)
        guard !endpoint.key.trimmed.isEmpty else { throw ChatError.missingKey(.text) }
        guard let url = URL(string: endpoint.url + "/chat/completions") else { throw ChatError.badURL }

        let model = settings.chatModel
        var payload: [String: Any] = [
            "model": model,
            "messages": messages.map(\.jsonObject),
            "stream": false,
            "temperature": 0.2,
        ]
        payload[endpoint.isGroq ? "max_completion_tokens" : "max_tokens"] = maxTokens
        for (key, value) in providerFields(ChatRequest.providerOptions(model: model, endpoint: endpoint, roomy: false)) {
            payload[key] = value
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        if let timeout { request.timeoutInterval = Self.seconds(timeout) }
        request.setValue("Bearer \(endpoint.key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.data(for: request)
        } catch let error as URLError where error.code == .timedOut {
            throw ChatError.timeout
        } catch let error as URLError {
            throw ChatError.transport(error.localizedDescription)
        }

        if response.statusCode >= 400 {
            let body = String(decoding: data, as: UTF8.self)
            throw ChatError.http(
                status: response.statusCode,
                message: ChatRequest.friendlyError(
                    status: response.statusCode,
                    body: body,
                    groq: endpoint.isGroq
                )
            )
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let text = message["content"] as? String,
              !text.trimmed.isEmpty else {
            throw ChatError.emptyResponse
        }
        return text.trimmed
    }

    // MARK: - Стрим: запрос, 429-цикл, чтение

    private func runStream(
        content: UserContent,
        settings: AppSettings,
        kind: EndpointKind,
        model: String?,
        dialogue: Bool,
        canceller: TaskCanceller,
        emit: @escaping @Sendable (ChatStreamEvent) -> Void
    ) async throws {
        let endpoint = Endpoints.endpoint(settings, kind: kind)
        guard !endpoint.key.trimmed.isEmpty else { throw ChatError.missingKey(kind) }
        guard let url = URL(string: endpoint.url + "/chat/completions") else { throw ChatError.badURL }

        let chatModel = model ?? (kind == .vision ? settings.visionModel : settings.chatModel)
        let roomy = ChatRequest.needsCodeRoom(content)
        var maxTokens = ChatRequest.maxTokens(for: settings, model: chatModel, roomy: roomy)
        let messages = ChatRequest.buildMessages(content: content, settings: settings, dialogue: dialogue)
        let provider = providerFields(ChatRequest.providerOptions(model: chatModel, endpoint: endpoint, roomy: roomy))

        let makeRequest: (Int) throws -> URLRequest = { tokens in
            var payload: [String: Any] = [
                "model": chatModel,
                "messages": messages.map(\.jsonObject),
                "stream": true,
                "temperature": 0.3,
            ]
            payload[endpoint.isGroq ? "max_completion_tokens" : "max_tokens"] = tokens
            for (key, value) in provider { payload[key] = value }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("Bearer \(endpoint.key)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)
            return request
        }

        let open: (Int) async throws -> (HTTPLineStream, HTTPURLResponse) = { tokens in
            let request = try makeRequest(tokens)
            do {
                return try await transport.stream(for: request)
            } catch let error as URLError where error.code == .timedOut || error.code == .cancelled {
                throw ChatError.stalled(started: false)
            } catch let error as URLError {
                throw ChatError.transport(error.localizedDescription)
            }
        }

        var (lineStream, http) = try await open(maxTokens)

        // 429: сначала пробуем уменьшить бюджет ответа (до 2 раз), потом ждём
        // окно лимита (до 2 раз). «Request too large» ожиданием не лечится.
        var shrinks = 0
        var waits = 0
        while http.statusCode == 429 {
            let body = await lineStream.collectBody()
            let fits = shrinks < 2 ? ChatRequest.outputBudgetLeft(body: body, current: maxTokens) : 0
            if fits > 0 {
                shrinks += 1
                maxTokens = fits
                (lineStream, http) = try await open(maxTokens)
                continue
            }
            if waits >= 2 || ChatRequest.isRequestTooLarge(body) {
                throw ChatError.http(
                    status: 429,
                    message: ChatRequest.friendlyError(status: 429, body: body, groq: endpoint.isGroq)
                )
            }
            waits += 1
            let waitMs = ChatRequest.retryDelay(
                body: body,
                retryAfter: http.value(forHTTPHeaderField: "Retry-After")
            )
            let limitName = endpoint.isGroq ? "Groq free limit" : "Rate limit"
            let totalSeconds = Int((waitMs / 1000).rounded(.up))
            for left in stride(from: totalSeconds, through: 1, by: -1) {
                emit(.status("\(limitName) reached — retrying in \(left)s…"))
                try await Task.sleep(for: configuration.countdownTick)
            }
            emit(.status("Retrying…"))
            (lineStream, http) = try await open(maxTokens)
        }

        if http.statusCode >= 400 {
            let body = await lineStream.collectBody()
            throw ChatError.http(
                status: http.statusCode,
                message: ChatRequest.friendlyError(
                    status: http.statusCode,
                    body: body,
                    groq: endpoint.isGroq
                )
            )
        }

        // Чтение SSE с watchdog: 20 с до первого чанка, 15 с тишины после.
        let activity = StreamActivity()
        let partial = PartialText()

        let reader = Task<String, Error> {
            var answer = ""
            for try await line in lineStream.lines {
                await activity.touch()
                guard let payload = SSEParser.payload(fromLine: line),
                      let delta = SSEParser.delta(from: payload) else { continue }
                answer += delta
                partial.text = answer
                emit(.delta(delta))
            }
            return answer
        }
        canceller.add { reader.cancel() }

        let watchdog = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: configuration.watchdogTick)
                if Task.isCancelled { return }
                if await activity.isStalled(
                    firstByte: configuration.firstByteTimeout,
                    idle: configuration.idleTimeout
                ) {
                    await activity.markStalled()
                    reader.cancel()
                    return
                }
            }
        }
        canceller.add { watchdog.cancel() }

        var failure: Error?
        do {
            _ = try await reader.value
        } catch {
            failure = error
        }
        watchdog.cancel()

        // Отмена reader'а watchdog'ом может завершить его и штатно (пустой ответ),
        // поэтому смотрим на флаг, а не только на ошибку.
        if await activity.wasStalled {
            log("answer stalled after \(partial.text.count) chars")
            throw ChatError.stalled(started: !partial.text.isEmpty)
        }
        if Task.isCancelled {
            throw CancellationError()
        }
        if let failure {
            if failure is CancellationError {
                throw CancellationError()
            }
            if let urlError = failure as? URLError {
                if urlError.code == .cancelled { throw CancellationError() }
                if urlError.code == .timedOut {
                    throw ChatError.stalled(started: !partial.text.isEmpty)
                }
                throw ChatError.transport(urlError.localizedDescription)
            }
            throw failure
        }
    }

    // MARK: - Внутреннее

    private func providerFields(_ options: ReasoningOptions) -> [String: Any] {
        var fields: [String: Any] = [:]
        if let effort = options.reasoningEffort {
            fields["reasoning_effort"] = effort
        }
        if let include = options.includeReasoning {
            fields["include_reasoning"] = include
        }
        if options.thinkingDisabled {
            fields["thinking"] = ["type": "disabled"]
        }
        return fields
    }

    static func seconds(_ duration: Duration) -> TimeInterval {
        let components = duration.components
        return Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
