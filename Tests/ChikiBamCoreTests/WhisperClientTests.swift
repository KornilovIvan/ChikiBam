import Foundation
import Testing
@testable import ChikiBamCore

@Suite("WhisperClient")
struct WhisperClientTests {

    private func makeClient(_ transport: FakeTransport, log: @escaping @Sendable (String) -> Void = { _ in }) -> WhisperClient {
        WhisperClient(transport: transport, configuration: .init(timeout: 20, maxAttempts: 2), log: log)
    }

    @Test("Groq: POST /audio/transcriptions с multipart и Bearer")
    func groqRequest() async throws {
        let transport = FakeTransport()
        transport.dataHandler = { _ in
            (jsonData(["text": "Привет, расскажите о себе"]), httpResponse("https://api.groq.com/openai/v1/audio/transcriptions", status: 200))
        }
        let client = makeClient(transport)
        let text = try await client.transcribe(wav: Wav.silent(), settings: groqSettings(language: "ru"))
        #expect(text == "Привет, расскажите о себе")

        let request = try #require(transport.requests.first)
        #expect(request.url?.absoluteString == "https://api.groq.com/openai/v1/audio/transcriptions")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer gsk_test")
        #expect(request.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data; boundary=") == true)
        #expect(request.timeoutInterval == 20)
        let body = String(decoding: try #require(request.httpBody), as: UTF8.self)
        #expect(body.contains("name=\"model\"\r\n\r\nwhisper-large-v3"))
    }

    @Test("DeepSeek: POST /v1/tools/asr, только файл")
    func deepSeekRequest() async throws {
        let transport = FakeTransport()
        transport.dataHandler = { _ in
            (jsonData(["text": "ok"]), httpResponse("https://api.deepseek.com/v1/tools/asr", status: 200))
        }
        let client = makeClient(transport)
        _ = try await client.transcribe(wav: Wav.silent(), settings: deepSeekSettings())
        let request = try #require(transport.requests.first)
        #expect(request.url?.absoluteString == "https://api.deepseek.com/v1/tools/asr")
        let body = String(decoding: try #require(request.httpBody), as: UTF8.self)
        #expect(body.contains("name=\"file\""))
        #expect(!body.contains("name=\"model\""))
    }

    @Test("DeepSeek без WAV — ошибка без запроса")
    func deepSeekNeedsWav() async {
        let transport = FakeTransport()
        let client = makeClient(transport)
        await #expect(throws: WhisperError.unsupportedAudio) {
            try await client.transcribe(wav: Data("webm".utf8), settings: deepSeekSettings())
        }
        #expect(transport.requests.isEmpty)
    }

    @Test("Нет ключа — ошибка missingKey, запроса нет")
    func missingKey() async {
        let transport = FakeTransport()
        let client = makeClient(transport)
        do {
            _ = try await client.transcribe(wav: Wav.silent(), settings: groqSettings(key: "  "))
            Issue.record("expected error")
        } catch let error as WhisperError {
            #expect(error == .missingKey(.speech))
            #expect(error.message == "Add the speech API key in Settings (⚙).")
        } catch {
            Issue.record("unexpected error: \(error)")
        }
        #expect(transport.requests.isEmpty)
    }

    @Test("5xx: один ретрай, затем успех")
    func retriesOnceOnServerError() async throws {
        let transport = FakeTransport()
        let counter = Counter()
        transport.dataHandler = { _ in
            if counter.next() == 1 {
                return (Data("oops".utf8), httpResponse(status: 500))
            }
            return (jsonData(["text": "second"]), httpResponse(status: 200))
        }
        let log = LogRecorder()
        let client = makeClient(transport, log: { log.add($0) })
        let text = try await client.transcribe(wav: Wav.silent(), settings: groqSettings())
        #expect(text == "second")
        #expect(transport.requests.count == 2)
        #expect(log.lines.contains { $0.hasPrefix("speech: retry after ") })
    }

    @Test("5xx дважды — ошибка после двух попыток")
    func stopsAfterTwoAttempts() async {
        let transport = FakeTransport()
        transport.dataHandler = { _ in (Data("oops".utf8), httpResponse(status: 502)) }
        let client = makeClient(transport)
        await #expect(throws: WhisperError.self) {
            try await client.transcribe(wav: Wav.silent(), settings: groqSettings())
        }
        #expect(transport.requests.count == 2)
    }

    @Test("401 не повторяется, текст ошибки понятный")
    func doesNotRetryAuthError() async {
        let transport = FakeTransport()
        transport.dataHandler = { _ in
            (Data("{\"error\":{\"message\":\"bad key\"}}".utf8), httpResponse(status: 401))
        }
        let client = makeClient(transport)
        do {
            _ = try await client.transcribe(wav: Wav.silent(), settings: groqSettings())
            Issue.record("expected error")
        } catch let error as WhisperError {
            #expect(error == .http(status: 401, message: "That API key was rejected. Check the key for this request in ⚙ Settings."))
            #expect(error.isRetriable == false)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
        #expect(transport.requests.count == 1)
    }

    @Test("Таймаут: ретрай один раз, затем ошибка времени")
    func retriesOnTimeout() async {
        let transport = FakeTransport()
        transport.dataHandler = { _ in throw URLError(.timedOut) }
        let client = makeClient(transport)
        do {
            _ = try await client.transcribe(wav: Wav.silent(), settings: groqSettings())
            Issue.record("expected error")
        } catch let error as WhisperError {
            #expect(error == .timeout)
            #expect(error.message == "Speech recognition timed out.")
            #expect(error.isRetriable)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
        #expect(transport.requests.count == 2)
    }

    @Test("Тишина без текста — пустая строка, не ошибка")
    func emptyTextIsEmptyString() async throws {
        let transport = FakeTransport()
        transport.dataHandler = { _ in (jsonData(["duration": 0.4]), httpResponse(status: 200)) }
        let client = makeClient(transport)
        let text = try await client.transcribe(wav: Wav.silent(), settings: groqSettings())
        #expect(text == "")
    }
}

/// Счётчик вызовов (для фейковых обработчиков).
final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }
}

/// Копилка лог-строк.
final class LogRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []

    func add(_ line: String) {
        lock.lock()
        stored.append(line)
        lock.unlock()
    }

    var lines: [String] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}
