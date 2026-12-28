import Foundation

/// Строка результата «Check keys».
public struct KeyCheckLine: Equatable, Sendable {
    public var kind: EndpointKind
    public var label: String
    public var ok: Bool
    public var message: String

    public init(kind: EndpointKind, label: String, ok: Bool, message: String) {
        self.kind = kind
        self.label = label
        self.ok = ok
        self.message = message
    }
}

/// Проверка ключей: `GET /models` для текста/картинок и «тихий WAV» в speech.
public struct KeyProbe: Sendable {
    public struct Configuration: Sendable {
        public var modelsTimeout: TimeInterval
        public var anonymousTimeout: TimeInterval
        public var speechTimeout: TimeInterval

        public init(
            modelsTimeout: TimeInterval = 10,
            anonymousTimeout: TimeInterval = 8,
            speechTimeout: TimeInterval = 15
        ) {
            self.modelsTimeout = modelsTimeout
            self.anonymousTimeout = anonymousTimeout
            self.speechTimeout = speechTimeout
        }
    }

    public static let labels: [EndpointKind: String] = [
        .speech: "Speech",
        .text: "Text",
        .vision: "Images",
    ]
    public static let okMessage = "Key works"
    public static let rateLimitedMessage = "Key works (rate limited right now)"
    public static let hostBlockedMessage =
        "Host blocked from this IP (403 with or without a key). The key was never checked. "
        + "Speech cannot use this URL until Groq/OpenAI see an allowed network."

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

    /// Проверить все три канала (параллельно, порядок строк — speech, text, vision).
    /// Одинаковые `url + key` у text и vision проверяются один раз.
    public func checkAll(settings: AppSettings) async -> [KeyCheckLine] {
        let speechEndpoint = Endpoints.endpoint(settings, kind: .speech)
        let textEndpoint = Endpoints.endpoint(settings, kind: .text)
        let visionEndpoint = Endpoints.endpoint(settings, kind: .vision)

        let textID = "\(textEndpoint.url)\n\(textEndpoint.key)"
        let visionID = "\(visionEndpoint.url)\n\(visionEndpoint.key)"

        var results: [String: String] = [:]
        await withTaskGroup(of: (String, String).self) { group in
            group.addTask {
                ("speech", await self.probeSpeech(settings: settings, endpoint: speechEndpoint))
            }
            group.addTask {
                ("url:" + textID, await self.probeModels(url: textEndpoint.url, key: textEndpoint.key))
            }
            if visionID != textID {
                group.addTask {
                    ("url:" + visionID, await self.probeModels(url: visionEndpoint.url, key: visionEndpoint.key))
                }
            }
            for await (key, value) in group {
                results[key] = value
            }
        }

        let speechProblem = results["speech"] ?? ""
        let textProblem = results["url:" + textID] ?? ""
        let visionProblem = visionID == textID ? textProblem : (results["url:" + visionID] ?? "")

        return [
            line(.speech, speechProblem),
            line(.text, textProblem),
            line(.vision, visionProblem),
        ]
    }

    /// Проверка одного канала: пустая строка — всё хорошо.
    public func check(kind: EndpointKind, settings: AppSettings) async -> String {
        let endpoint = Endpoints.endpoint(settings, kind: kind)
        if kind == .speech {
            return await probeSpeech(settings: settings, endpoint: endpoint)
        }
        return await probeModels(url: endpoint.url, key: endpoint.key)
    }

    /// `GET {url}/models` с ключом; при 403 — повтор без ключа (хост блокирует IP?).
    public func probeModels(url: String, key: String) async -> String {
        let key = key.trimmed
        let url = url.trimmed
        if key.isEmpty { return "No key" }
        if url.isEmpty { return "No URL" }
        guard let requestURL = URL(string: url + "/models") else { return "No URL" }

        var request = URLRequest(url: requestURL)
        request.httpMethod = "GET"
        request.timeoutInterval = configuration.modelsTimeout
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")

        do {
            let (data, response) = try await transport.data(for: request)
            if response.statusCode < 400 { return "" }
            let body = String(decoding: data, as: UTF8.self)
            let status = response.statusCode
            log("probe \(url)/models \(status) \(snippet(body))")
            if status == 429 { return Self.rateLimitedMessage }
            if status == 403 {
                let anonymous = await anonymousProbe(url: url)
                if anonymous == 403 { return Self.hostBlockedMessage }
            }
            return ChatRequest.describeKeyFail(status: status, body: body)
        } catch {
            return "Could not reach the server"
        }
    }

    /// Речь — это не `GET /models`: DeepSeek слушает аудио на `/v1/tools/asr`,
    /// поэтому шлём настоящий (пустой) WAV той же формой, что и транскрипция.
    public func probeSpeech(settings: AppSettings, endpoint: Endpoint) async -> String {
        if endpoint.key.trimmed.isEmpty { return "No key" }
        if endpoint.url.trimmed.isEmpty { return "No URL" }

        let urlString = Endpoints.speechURL(endpoint)
        guard let url = URL(string: urlString) else { return "No URL" }

        let wav = Wav.silent(seconds: 0.4, sampleRate: 16000)
        let form = SpeechForm.body(wav: wav, settings: settings, endpoint: endpoint)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = configuration.speechTimeout
        request.setValue("Bearer \(endpoint.key)", forHTTPHeaderField: "Authorization")
        request.setValue(form.contentType, forHTTPHeaderField: "Content-Type")
        request.httpBody = form.data

        do {
            let (data, response) = try await transport.data(for: request)
            if response.statusCode < 400 { return "" }
            if response.statusCode == 429 { return Self.rateLimitedMessage }
            let body = String(decoding: data, as: UTF8.self)
            log("probe \(urlString) \(response.statusCode) \(snippet(body))")
            return ChatRequest.describeKeyFail(status: response.statusCode, body: body)
        } catch {
            return "Could not reach the speech API"
        }
    }

    private func anonymousProbe(url: String) async -> Int? {
        guard let requestURL = URL(string: url + "/models") else { return nil }
        var request = URLRequest(url: requestURL)
        request.httpMethod = "GET"
        request.timeoutInterval = configuration.anonymousTimeout
        do {
            let (_, response) = try await transport.data(for: request)
            return response.statusCode
        } catch {
            return nil
        }
    }

    private func line(_ kind: EndpointKind, _ problem: String) -> KeyCheckLine {
        // 429 — ключ рабочий, просто сейчас действует лимит.
        let ok = problem.isEmpty || problem == Self.rateLimitedMessage
        return KeyCheckLine(
            kind: kind,
            label: Self.labels[kind] ?? kind.rawValue,
            ok: ok,
            message: problem.isEmpty ? Self.okMessage : problem
        )
    }

    private func snippet(_ text: String) -> String {
        let flat = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return String(flat.prefix(180))
    }
}
