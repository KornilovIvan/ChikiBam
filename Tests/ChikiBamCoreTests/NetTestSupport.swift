import Foundation
@testable import ChikiBamCore

/// Фейковый HTTP-транспорт: отдаёт заранее заданные ответы и записывает запросы.
final class FakeTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [URLRequest] = []

    var dataHandler: (@Sendable (URLRequest) async throws -> (Data, HTTPURLResponse))?
    var streamHandler: (@Sendable (URLRequest) async throws -> (HTTPLineStream, HTTPURLResponse))?

    var requests: [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func record(_ request: URLRequest) {
        lock.lock()
        stored.append(request)
        lock.unlock()
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        record(request)
        guard let dataHandler else { throw URLError(.unsupportedURL) }
        return try await dataHandler(request)
    }

    func stream(for request: URLRequest) async throws -> (HTTPLineStream, HTTPURLResponse) {
        record(request)
        guard let streamHandler else { throw URLError(.unsupportedURL) }
        return try await streamHandler(request)
    }
}

func httpResponse(
    _ url: String = "https://api.groq.com/openai/v1/chat/completions",
    status: Int = 200,
    headers: [String: String] = [:]
) -> HTTPURLResponse {
    HTTPURLResponse(url: URL(string: url)!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
}

func jsonData(_ object: Any) -> Data {
    try! JSONSerialization.data(withJSONObject: object)
}

func requestJSON(_ request: URLRequest) -> [String: Any] {
    guard let body = request.httpBody,
          let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
        return [:]
    }
    return object
}

func requestMessages(_ request: URLRequest) -> [[String: Any]] {
    (requestJSON(request)["messages"] as? [[String: Any]]) ?? []
}

extension HTTPLineStream {
    /// Стрим из заданных строк (опционально с задержкой и ошибкой в конце).
    static func lines(_ items: [String], delay: Duration? = nil, error: Error? = nil) -> HTTPLineStream {
        HTTPLineStream(stream: AsyncThrowingStream { continuation in
            let task = Task {
                for item in items {
                    if let delay { try? await Task.sleep(for: delay) }
                    if Task.isCancelled {
                        continuation.finish()
                        return
                    }
                    continuation.yield(item)
                }
                if let error {
                    continuation.finish(throwing: error)
                } else {
                    continuation.finish()
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        })
    }

    /// Отдаёт строки и затем «зависает» — для проверки watchdog/отмены.
    static func hanging(after items: [String] = []) -> HTTPLineStream {
        HTTPLineStream(stream: AsyncThrowingStream { continuation in
            let task = Task {
                for item in items {
                    continuation.yield(item)
                }
                try? await Task.sleep(for: .seconds(30))
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        })
    }
}

/// SSE-строки с дельтой текста.
func sseDelta(_ text: String) -> String {
    let json = String(data: jsonData(["choices": [["delta": ["content": text]]]]), encoding: .utf8)!
    return "data: \(json)"
}

func groqSettings(key: String = "gsk_test", language: String = "en") -> AppSettings {
    AppSettings(
        speechBaseUrl: "https://api.groq.com/openai/v1",
        speechApiKey: key,
        textBaseUrl: "https://api.groq.com/openai/v1",
        textApiKey: key,
        visionBaseUrl: "https://api.groq.com/openai/v1",
        visionApiKey: key,
        language: language
    )
}

func deepSeekSettings(key: String = "sk-test", language: String = "ru") -> AppSettings {
    AppSettings(
        speechBaseUrl: "https://api.deepseek.com",
        speechApiKey: key,
        textBaseUrl: "https://api.deepseek.com",
        textApiKey: key,
        visionBaseUrl: "https://api.deepseek.com",
        visionApiKey: key,
        chatModel: "deepseek-chat",
        visionModel: "deepseek-chat",
        language: language
    )
}

/// Потокобезопасный счётчик вызовов (для фейковых обработчиков).
final class Counter: @unchecked Sendable {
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
