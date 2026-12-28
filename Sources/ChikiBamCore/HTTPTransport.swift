import Foundation

/// Потоковый ответ: заголовки уже получены, тело читается построчно.
public struct HTTPLineStream: Sendable {
    private let stream: AsyncThrowingStream<String, Error>

    public init(stream: AsyncThrowingStream<String, Error>) {
        self.stream = stream
    }

    /// Строки тела (для SSE — по одной строке `data: …`).
    public var lines: AsyncThrowingStream<String, Error> { stream }

    /// Прочитать тело целиком (для тел ошибок 429/4xx/5xx).
    public func collectBody() async -> String {
        var text = ""
        do {
            for try await line in stream {
                text += line
                text += "\n"
            }
        } catch {
            // Частичное тело ошибки тоже полезно.
        }
        return text
    }
}

/// Транспорт HTTP: одноразовые запросы и потоковый ответ (SSE).
public protocol HTTPTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
    func stream(for request: URLRequest) async throws -> (HTTPLineStream, HTTPURLResponse)
}

/// Боевой транспорт на `URLSession`.
public final class URLSessionTransport: HTTPTransport, @unchecked Sendable {
    private let session: URLSession

    public init(configuration: URLSessionConfiguration = URLSessionTransport.makeConfiguration()) {
        self.session = URLSession(configuration: configuration)
    }

    /// `timeoutIntervalForRequest` = 20 с — пер-байтовый таймаут до первого байта;
    /// после первого байта тишину стережёт наш watchdog (15 с).
    public static func makeConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 120
        configuration.waitsForConnectivity = false
        configuration.httpAdditionalHeaders = ["User-Agent": "ChikiBam/\(AppInfo.version)"]
        return configuration
    }

    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        return (data, http)
    }

    public func stream(for request: URLRequest) async throws -> (HTTPLineStream, HTTPURLResponse) {
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        let stream = AsyncThrowingStream<String, Error> { continuation in
            let task = Task {
                do {
                    for try await line in bytes.lines {
                        continuation.yield(line)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
        return (HTTPLineStream(stream: stream), http)
    }
}

/// Отмена группы задач (стрим + watchdog) при закрытии AsyncThrowingStream.
public final class TaskCanceller: @unchecked Sendable {
    private let lock = NSLock()
    private var actions: [() -> Void] = []
    private var cancelled = false

    public init() {}

    public func add(_ action: @escaping () -> Void) {
        lock.lock()
        let alreadyCancelled = cancelled
        if !alreadyCancelled { actions.append(action) }
        lock.unlock()
        if alreadyCancelled { action() }
    }

    public func cancelAll() {
        lock.lock()
        cancelled = true
        let pending = actions
        actions = []
        lock.unlock()
        for action in pending { action() }
    }
}
