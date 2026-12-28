import Foundation

/// Ошибки распознавания речи.
public enum WhisperError: Error, Equatable, Sendable {
    case missingKey(EndpointKind)
    case unsupportedAudio
    case http(status: Int, message: String)
    case timeout
    case transport(String)
    case badURL

    public var message: String {
        switch self {
        case .missingKey(let kind):
            return ChatRequest.missingKey(kind)
        case .unsupportedAudio:
            return "DeepSeek speech needs WAV audio."
        case .http(_, let message):
            return message
        case .timeout:
            return "Speech recognition timed out."
        case .transport(let message):
            return message
        case .badURL:
            return "Could not reach the speech API"
        }
    }

    /// Повторять ли запрос: таймаут, сеть или 5xx (как `speechRetriable` эталона).
    public var isRetriable: Bool {
        switch self {
        case .timeout, .transport:
            return true
        case .http(let status, _):
            return status >= 500
        case .missingKey, .unsupportedAudio, .badURL:
            return false
        }
    }
}

extension WhisperError: LocalizedError {
    public var errorDescription: String? { message }
}

/// Клиент распознавания речи: Groq `/audio/transcriptions`, DeepSeek `/v1/tools/asr`.
public struct WhisperClient: Sendable {
    public struct Configuration: Sendable {
        /// Таймаут одного запроса (20 с).
        public var timeout: TimeInterval
        /// Всего попыток: 1 запрос + 1 ретрай.
        public var maxAttempts: Int

        public init(timeout: TimeInterval = 20, maxAttempts: Int = 2) {
            self.timeout = timeout
            self.maxAttempts = maxAttempts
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

    /// Распознать WAV (16 кГц mono). Пустая строка — тишина или нет текста.
    public func transcribe(wav: Data, settings: AppSettings) async throws -> String {
        let endpoint = Endpoints.endpoint(settings, kind: .speech)
        guard !endpoint.key.trimmed.isEmpty else { throw WhisperError.missingKey(.speech) }
        if endpoint.isDeepSeek && !Wav.isWav(wav) {
            throw WhisperError.unsupportedAudio
        }
        guard let url = URL(string: Endpoints.speechURL(endpoint)) else {
            throw WhisperError.badURL
        }

        let form = SpeechForm.body(wav: wav, settings: settings, endpoint: endpoint)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = configuration.timeout
        request.setValue("Bearer \(endpoint.key)", forHTTPHeaderField: "Authorization")
        request.setValue(form.contentType, forHTTPHeaderField: "Content-Type")
        request.httpBody = form.data

        var attempt = 1
        while true {
            do {
                return try await transcribeOnce(request: request, endpoint: endpoint)
            } catch let error as WhisperError {
                guard error.isRetriable, attempt < configuration.maxAttempts else { throw error }
                log("speech: retry after \(error.message)")
                attempt += 1
            }
        }
    }

    private func transcribeOnce(request: URLRequest, endpoint: Endpoint) async throws -> String {
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.data(for: request)
        } catch let error as URLError where error.code == .timedOut {
            throw WhisperError.timeout
        } catch let error as URLError {
            throw WhisperError.transport(error.localizedDescription)
        }

        if response.statusCode >= 400 {
            let body = String(decoding: data, as: UTF8.self)
            throw WhisperError.http(
                status: response.statusCode,
                message: ChatRequest.friendlyError(
                    status: response.statusCode,
                    body: body,
                    groq: endpoint.isGroq
                )
            )
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw WhisperError.transport("Unexpected response from the speech API")
        }
        return json["text"] as? String ?? ""
    }
}
