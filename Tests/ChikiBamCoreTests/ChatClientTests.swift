import Foundation
import Testing
@testable import ChikiBamCore

/// Копилка событий стрима.
final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [ChatStreamEvent] = []

    func add(_ event: ChatStreamEvent) {
        lock.lock()
        stored.append(event)
        lock.unlock()
    }

    var events: [ChatStreamEvent] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    var deltas: [String] {
        events.compactMap { event in
            if case .delta(let text) = event { return text }
            return nil
        }
    }

    var statuses: [String] {
        events.compactMap { event in
            if case .status(let text) = event { return text }
            return nil
        }
    }
}

@Suite("ChatClient")
struct ChatClientTests {

    private func makeClient(
        _ transport: FakeTransport,
        configuration: ChatClient.Configuration = .init(
            firstByteTimeout: .seconds(5),
            idleTimeout: .seconds(5),
            watchdogTick: .milliseconds(10),
            countdownTick: .milliseconds(5)
        ),
        log: @escaping @Sendable (String) -> Void = { _ in }
    ) -> ChatClient {
        ChatClient(transport: transport, configuration: configuration, log: log)
    }

    private func sse(_ parts: [String]) -> [String] {
        parts.map(sseDelta) + ["", "data: [DONE]"]
    }

    // MARK: - Стрим

    @Test("Стримит дельты и собирает корректный запрос")
    func streamsDeltasAndBuildsRequest() async throws {
        let transport = FakeTransport()
        transport.streamHandler = { _ in
            (HTTPLineStream.lines(sse(["Hel", "lo"])), httpResponse(status: 200))
        }
        let client = makeClient(transport)
        let log = EventLog()
        let answer = try await client.answer(
            content: .text("What is TCP?"),
            settings: groqSettings(language: "en"),
            onEvent: { log.add($0) }
        )
        #expect(answer == "Hello")
        #expect(log.deltas == ["Hel", "lo"])
        #expect(transport.requests.count == 1)

        let request = try #require(transport.requests.first)
        #expect(request.url?.absoluteString == "https://api.groq.com/openai/v1/chat/completions")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer gsk_test")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")

        let json = requestJSON(request)
        #expect(json["model"] as? String == "openai/gpt-oss-120b")
        #expect(json["stream"] as? Bool == true)
        #expect(json["temperature"] as? Double == 0.3)
        #expect(json["max_completion_tokens"] as? Int == 4100)
        #expect(json["max_tokens"] == nil)
        #expect(json["reasoning_effort"] as? String == "low")
        #expect(json["include_reasoning"] as? Bool == false)

        let messages = requestMessages(request)
        #expect(messages.count == 2)
        #expect(messages[0]["role"] as? String == "system")
        let system = try #require(messages[0]["content"] as? String)
        #expect(system.contains("LANGUAGE OF THE CONVERSATION"))
        #expect(!system.contains("DIALOGUE:"))
        #expect(messages[1]["role"] as? String == "user")
        #expect(messages[1]["content"] as? String == "What is TCP?")
    }

    @Test("dialogue=true добавляет блок DIALOGUE")
    func dialogueSuffix() async throws {
        let transport = FakeTransport()
        transport.streamHandler = { _ in (HTTPLineStream.lines(sse(["ok"])), httpResponse(status: 200)) }
        let client = makeClient(transport)
        _ = try await client.answer(content: .text("Расскажите о себе"), settings: groqSettings(language: "ru"), dialogue: true)
        let system = try #require(requestMessages(transport.requests[0])[0]["content"] as? String)
        #expect(system.contains("DIALOGUE: Answer only THIS QUESTION"))
    }

    @Test("DeepSeek: max_tokens и отключённый thinking")
    func deepSeekBody() async throws {
        let transport = FakeTransport()
        transport.streamHandler = { _ in (HTTPLineStream.lines(sse(["ok"])), httpResponse(status: 200)) }
        let client = makeClient(transport)
        _ = try await client.answer(content: .text("Что такое mutex?"), settings: deepSeekSettings())
        let json = requestJSON(transport.requests[0])
        #expect(json["model"] as? String == "deepseek-chat")
        #expect(json["max_completion_tokens"] == nil)
        #expect(json["max_tokens"] as? Int == 2000)
        let thinking = try #require(json["thinking"] as? [String: Any])
        #expect(thinking["type"] as? String == "disabled")
    }

    @Test("Vision: модель из настроек, картинка в data-URI, qwen reasoning")
    func visionRequest() async throws {
        let transport = FakeTransport()
        transport.streamHandler = { _ in (HTTPLineStream.lines(sse(["ok"])), httpResponse(status: 200)) }
        let client = makeClient(transport)
        _ = try await client.answer(
            content: .parts([.text("What is on screen?"), .image(base64DataURI: "data:image/jpeg;base64,AAA")]),
            settings: groqSettings(language: "en"),
            kind: .vision
        )
        let request = transport.requests[0]
        let json = requestJSON(request)
        #expect(json["model"] as? String == "qwen/qwen3.8-27b")
        #expect(json["max_completion_tokens"] as? Int == 5000)
        #expect(json["reasoning_effort"] as? String == "low")
        #expect(json["include_reasoning"] == nil)

        let content = try #require(requestMessages(request)[1]["content"] as? [[String: Any]])
        #expect(content.count == 2)
        #expect(content[0]["type"] as? String == "text")
        #expect(content[0]["text"] as? String == "What is on screen?")
        #expect(content[1]["type"] as? String == "image_url")
        let imageURL = try #require(content[1]["image_url"] as? [String: Any])
        #expect(imageURL["url"] as? String == "data:image/jpeg;base64,AAA")
    }

    @Test("Нет ключа — ошибка missingKey без запроса")
    func missingKey() async {
        let transport = FakeTransport()
        let client = makeClient(transport)
        do {
            _ = try await client.answer(content: .text("hi"), settings: groqSettings(key: ""))
            Issue.record("expected error")
        } catch let error as ChatError {
            #expect(error == .missingKey(.text))
            #expect(error.message == "Add the text API key in Settings (⚙).")
        } catch {
            Issue.record("unexpected error: \(error)")
        }
        #expect(transport.requests.isEmpty)
    }

    @Test("HTTP-ошибка → дружелюбное сообщение")
    func httpError() async {
        let transport = FakeTransport()
        transport.streamHandler = { _ in
            (HTTPLineStream.lines(["{\"error\":{\"message\":\"bad\"}}"]), httpResponse(status: 401))
        }
        let client = makeClient(transport)
        do {
            _ = try await client.answer(content: .text("hi"), settings: groqSettings())
            Issue.record("expected error")
        } catch let error as ChatError {
            #expect(error == .http(status: 401, message: "That API key was rejected. Check the key for this request in ⚙ Settings."))
        } catch {
            Issue.record("unexpected error: \(error)")
        }
        #expect(transport.requests.count == 1)
    }

    // MARK: - 429

    @Test("429 OTPM: бюджет ответа уменьшается, запрос повторяется")
    func shrinksBudgetOnOTPM() async throws {
        let transport = FakeTransport()
        let counter = Counter()
        transport.streamHandler = { _ in
            if counter.next() == 1 {
                return (HTTPLineStream.lines(["OTPM: Limit 1000, Used 600"]), httpResponse(status: 429))
            }
            return (HTTPLineStream.lines(sse(["done"])), httpResponse(status: 200))
        }
        let client = makeClient(transport)
        let answer = try await client.answer(content: .text("What is TCP?"), settings: groqSettings(language: "en"))
        #expect(answer == "done")
        #expect(transport.requests.count == 2)
        #expect(requestJSON(transport.requests[1])["max_completion_tokens"] as? Int == 380)
        #expect(requestJSON(transport.requests[0])["max_completion_tokens"] as? Int == 4100)
    }

    @Test("429: не больше двух уменьшений и двух ожиданий, потом ошибка")
    func shrinkAndWaitLimits() async {
        let transport = FakeTransport()
        transport.streamHandler = { _ in
            (HTTPLineStream.lines(["OTPM: Limit 1000, Used 600"]), httpResponse(status: 429))
        }
        let client = makeClient(transport)
        do {
            _ = try await client.answer(content: .text("hi"), settings: groqSettings(language: "en"))
            Issue.record("expected error")
        } catch let error as ChatError {
            guard case .http(let status, let message) = error else {
                Issue.record("wrong error: \(error)")
                return
            }
            #expect(status == 429)
            #expect(message.contains("1,000 answer tokens per minute"))
        } catch {
            Issue.record("unexpected error: \(error)")
        }
        // 1 запрос + 2 уменьшения + 2 ожидания.
        #expect(transport.requests.count == 5)
    }

    @Test("429: ожидание с обратным отсчётом статусов (Retry-After)")
    func waitsWithStatuses() async throws {
        let transport = FakeTransport()
        let counter = Counter()
        transport.streamHandler = { _ in
            if counter.next() == 1 {
                return (
                    HTTPLineStream.lines(["rate limited"]),
                    httpResponse(status: 429, headers: ["Retry-After": "0"])
                )
            }
            return (HTTPLineStream.lines(sse(["ok"])), httpResponse(status: 200))
        }
        let client = makeClient(transport)
        let log = EventLog()
        let answer = try await client.answer(
            content: .text("hi"),
            settings: groqSettings(language: "en"),
            onEvent: { log.add($0) }
        )
        #expect(answer == "ok")
        #expect(transport.requests.count == 2)
        // Подсказка из тела отсутствует → 12 с → 12 статусов обратного отсчёта.
        #expect(log.statuses.first == "Groq free limit reached — retrying in 12s…")
        #expect(log.statuses.last == "Retrying…")
        #expect(log.statuses.count == 13)
    }

    @Test("429: Retry-After больше подсказки из тела — ждём по заголовку")
    func retryAfterHeaderWins() async throws {
        let transport = FakeTransport()
        let counter = Counter()
        transport.streamHandler = { _ in
            if counter.next() == 1 {
                return (
                    HTTPLineStream.lines(["try again in 2s"]),
                    httpResponse(status: 429, headers: ["Retry-After": "3"])
                )
            }
            return (HTTPLineStream.lines(sse(["ok"])), httpResponse(status: 200))
        }
        let client = makeClient(transport)
        let log = EventLog()
        _ = try await client.answer(
            content: .text("hi"),
            settings: groqSettings(language: "en"),
            onEvent: { log.add($0) }
        )
        #expect(log.statuses.first == "Groq free limit reached — retrying in 3s…")
        #expect(log.statuses.count == 4)
    }

    @Test("429 «Request too large» не ждём")
    func tooLargeIsNotWaited() async {
        let transport = FakeTransport()
        transport.streamHandler = { _ in
            (HTTPLineStream.lines(["Request too large for model"]), httpResponse(status: 429))
        }
        let client = makeClient(transport)
        do {
            _ = try await client.answer(content: .text("hi"), settings: groqSettings(language: "en"))
            Issue.record("expected error")
        } catch let error as ChatError {
            #expect(error == .http(
                status: 429,
                message: "That question is too big for the Groq free tier. Shorten your background text in ⚙ and try again."
            ))
        } catch {
            Issue.record("unexpected error: \(error)")
        }
        #expect(transport.requests.count == 1)
    }

    // MARK: - Watchdog и отмена

    @Test("Тишина до первого байта → stalled(started: false)")
    func stallsBeforeFirstByte() async {
        let transport = FakeTransport()
        transport.streamHandler = { _ in (HTTPLineStream.hanging(), httpResponse(status: 200)) }
        let log = LogRecorder()
        let client = makeClient(
            transport,
            configuration: .init(
                firstByteTimeout: .milliseconds(80),
                idleTimeout: .milliseconds(80),
                watchdogTick: .milliseconds(10),
                countdownTick: .milliseconds(5)
            ),
            log: { log.add($0) }
        )
        do {
            _ = try await client.answer(content: .text("hi"), settings: groqSettings(language: "en"))
            Issue.record("expected error")
        } catch let error as ChatError {
            #expect(error == .stalled(started: false))
            #expect(error.message == "The answer didn't start in time. Try again.")
        } catch {
            Issue.record("unexpected error: \(error)")
        }
        #expect(log.lines.contains("answer stalled after 0 chars"))
    }

    @Test("Тишина посреди ответа → stalled(started: true), часть текста уже пришла")
    func stallsMidStream() async {
        let transport = FakeTransport()
        transport.streamHandler = { _ in (HTTPLineStream.hanging(after: [sseDelta("Hel")]), httpResponse(status: 200)) }
        let log = LogRecorder()
        let client = makeClient(
            transport,
            configuration: .init(
                firstByteTimeout: .milliseconds(80),
                idleTimeout: .milliseconds(80),
                watchdogTick: .milliseconds(10),
                countdownTick: .milliseconds(5)
            ),
            log: { log.add($0) }
        )
        let events = EventLog()
        do {
            _ = try await client.answer(
                content: .text("hi"),
                settings: groqSettings(language: "en"),
                onEvent: { events.add($0) }
            )
            Issue.record("expected error")
        } catch let error as ChatError {
            #expect(error == .stalled(started: true))
            #expect(error.message == "Couldn't finish this answer")
        } catch {
            Issue.record("unexpected error: \(error)")
        }
        #expect(events.deltas == ["Hel"])
        #expect(log.lines.contains("answer stalled after 3 chars"))
    }

    @Test("Отмена задачи прерывает стрим")
    func cancellationStopsStream() async throws {
        let transport = FakeTransport()
        transport.streamHandler = { _ in (HTTPLineStream.hanging(), httpResponse(status: 200)) }
        let client = makeClient(transport)
        let task = Task {
            try await client.answer(content: .text("hi"), settings: groqSettings(language: "en"))
        }
        try await Task.sleep(for: .milliseconds(50))
        task.cancel()
        do {
            _ = try await task.value
            Issue.record("expected cancellation")
        } catch is CancellationError {
            // Ожидаемо.
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }

    // MARK: - complete()

    @Test("complete(): temperature 0.2, stream false, таймаут из параметра")
    func completeRequestShape() async throws {
        let transport = FakeTransport()
        transport.dataHandler = { _ in
            (jsonData(["choices": [["message": ["content": "  ANSWER \n"]]]]), httpResponse(status: 200))
        }
        let client = makeClient(transport)
        let text = try await client.complete(
            messages: ChatRequest.gateMessages(line: "What is TCP?"),
            settings: groqSettings(language: "en"),
            maxTokens: 600,
            timeout: .milliseconds(3500)
        )
        #expect(text == "ANSWER")
        let request = try #require(transport.requests.first)
        #expect(request.url?.absoluteString == "https://api.groq.com/openai/v1/chat/completions")
        #expect(request.timeoutInterval == 3.5)
        let json = requestJSON(request)
        #expect(json["stream"] as? Bool == false)
        #expect(json["temperature"] as? Double == 0.2)
        #expect(json["max_completion_tokens"] as? Int == 600)
        #expect(json["model"] as? String == "openai/gpt-oss-120b")
        #expect(json["reasoning_effort"] as? String == "low")
        let messages = requestMessages(request)
        #expect(messages[0]["content"] as? String == Prompts.gatePrompt)
        #expect((messages[1]["content"] as? String)?.contains("LAST interviewer line:") == true)
    }

    @Test("complete(): DeepSeek — max_tokens и thinking disabled")
    func completeDeepSeek() async throws {
        let transport = FakeTransport()
        transport.dataHandler = { _ in
            (jsonData(["choices": [["message": ["content": "WAIT"]]]]), httpResponse(status: 200))
        }
        let client = makeClient(transport)
        let text = try await client.complete(
            messages: ChatRequest.summarizeMessages(summary: "", turns: [ChatTurn(text: "Q?")]),
            settings: deepSeekSettings(),
            maxTokens: 1500
        )
        #expect(text == "WAIT")
        let json = requestJSON(transport.requests[0])
        #expect(json["max_tokens"] as? Int == 1500)
        #expect(json["max_completion_tokens"] == nil)
        #expect((json["thinking"] as? [String: Any])?["type"] as? String == "disabled")
    }

    @Test("complete(): пустой ответ → empty summary")
    func completeEmpty() async {
        let transport = FakeTransport()
        transport.dataHandler = { _ in
            (jsonData(["choices": [["message": ["content": "   "]]]]), httpResponse(status: 200))
        }
        let client = makeClient(transport)
        do {
            _ = try await client.complete(messages: [], settings: groqSettings(), maxTokens: 100)
            Issue.record("expected error")
        } catch let error as ChatError {
            #expect(error == .emptyResponse)
            #expect(error.message == "empty summary")
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }

    @Test("complete(): таймаут и HTTP-ошибка")
    func completeErrors() async {
        let timeoutTransport = FakeTransport()
        timeoutTransport.dataHandler = { _ in throw URLError(.timedOut) }
        do {
            _ = try await makeClient(timeoutTransport).complete(messages: [], settings: groqSettings(), maxTokens: 100)
            Issue.record("expected error")
        } catch let error as ChatError {
            #expect(error == .timeout)
            #expect(error.message == "The request timed out.")
        } catch {
            Issue.record("unexpected error: \(error)")
        }

        let httpTransport = FakeTransport()
        httpTransport.dataHandler = { _ in
            (Data("{\"error\":{\"message\":\"nope\"}}".utf8), httpResponse(status: 400))
        }
        do {
            _ = try await makeClient(httpTransport).complete(messages: [], settings: groqSettings(), maxTokens: 100)
            Issue.record("expected error")
        } catch let error as ChatError {
            #expect(error == .http(status: 400, message: "API error 400: nope"))
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }

    @Test("complete(): нет ключа — missingKey")
    func completeMissingKey() async {
        let transport = FakeTransport()
        do {
            _ = try await makeClient(transport).complete(messages: [], settings: groqSettings(key: ""), maxTokens: 100)
            Issue.record("expected error")
        } catch let error as ChatError {
            #expect(error == .missingKey(.text))
        } catch {
            Issue.record("unexpected error: \(error)")
        }
        #expect(transport.requests.isEmpty)
    }
}
