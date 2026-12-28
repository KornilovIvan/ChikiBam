import Foundation
import Testing
@testable import ChikiBamCore

@Suite("KeyProbe")
struct KeyProbeTests {

    private func makeProbe(
        _ transport: FakeTransport,
        log: @escaping @Sendable (String) -> Void = { _ in }
    ) -> KeyProbe {
        KeyProbe(
            transport: transport,
            configuration: .init(modelsTimeout: 10, anonymousTimeout: 8, speechTimeout: 15),
            log: log
        )
    }

    private func modelsOK(_ request: URLRequest) -> Bool {
        request.url?.path.hasSuffix("/models") == true
    }

    @Test("Все каналы OK; одинаковый url+key проверяется один раз")
    func allOkAndDedupe() async {
        let transport = FakeTransport()
        transport.dataHandler = { request in
            if self.modelsOK(request) {
                return (jsonData(["data": []]), httpResponse(status: 200))
            }
            return (jsonData(["text": ""]), httpResponse(status: 200))
        }
        let lines = await makeProbe(transport).checkAll(settings: groqSettings(language: "ru"))
        #expect(lines.map(\.kind) == [.speech, .text, .vision])
        #expect(lines.map(\.label) == ["Speech", "Text", "Images"])
        #expect(lines.allSatisfy { $0.ok })
        #expect(lines.map(\.message) == ["Key works", "Key works", "Key works"])
        // speech POST + один GET /models (text и vision совпали).
        #expect(transport.requests.count == 2)

        let models = transport.requests.first(where: modelsOK)
        #expect(models?.url?.absoluteString == "https://api.groq.com/openai/v1/models")
        #expect(models?.value(forHTTPHeaderField: "Authorization") == "Bearer gsk_test")
        #expect(models?.timeoutInterval == 10)

        let speech = transport.requests.first { $0.httpMethod == "POST" }
        #expect(speech?.url?.absoluteString == "https://api.groq.com/openai/v1/audio/transcriptions")
        #expect(speech?.timeoutInterval == 15)
        let body = String(decoding: speech?.httpBody ?? Data(), as: UTF8.self)
        #expect(body.contains("RIFF"))
        #expect(body.contains("\r\n\r\nwhisper-large-v3\r\n"))
    }

    @Test("Разные url у text и vision — два запроса /models")
    func noDedupeWhenDifferent() async {
        let transport = FakeTransport()
        transport.dataHandler = { _ in (jsonData(["data": []]), httpResponse(status: 200)) }
        var settings = groqSettings()
        settings.visionBaseUrl = "https://api.openai.com/v1"
        let lines = await makeProbe(transport).checkAll(settings: settings)
        #expect(lines.allSatisfy { $0.ok })
        #expect(transport.requests.count == 3)
    }

    @Test("Нет ключа или URL — понятные сообщения, без запросов")
    func missingKeyOrURL() async {
        let transport = FakeTransport()
        var settings = groqSettings()
        settings.speechApiKey = ""
        settings.textApiKey = ""
        settings.visionApiKey = ""
        let lines = await makeProbe(transport).checkAll(settings: settings)
        #expect(lines.map(\.message) == ["No key", "No key", "No key"])
        #expect(lines.allSatisfy { !$0.ok })
        #expect(transport.requests.isEmpty)

        let probe = makeProbe(FakeTransport())
        #expect(await probe.probeModels(url: "", key: "k") == "No URL")
        #expect(await probe.probeModels(url: "https://x/v1", key: "  ") == "No key")
        #expect(await probe.probeSpeech(settings: settings, endpoint: Endpoint(url: "", key: "k")) == "No URL")
    }

    @Test("401 → ключ отклонён")
    func rejectsBadKey() async {
        let transport = FakeTransport()
        transport.dataHandler = { _ in (Data("{}".utf8), httpResponse(status: 401)) }
        let problem = await makeProbe(transport).probeModels(url: "https://api.groq.com/openai/v1", key: "gsk")
        #expect(problem == "Key rejected (401 — this key is not valid for that URL)")
    }

    @Test("403 с ключом и без него — хост блокирует IP")
    func hostBlocked() async {
        let transport = FakeTransport()
        transport.dataHandler = { _ in (Data("<html>cloudflare</html>".utf8), httpResponse(status: 403)) }
        let log = LogRecorder()
        let problem = await makeProbe(transport, log: { log.add($0) })
            .probeModels(url: "https://api.groq.com/openai/v1", key: "gsk")
        #expect(problem == KeyProbe.hostBlockedMessage)
        #expect(transport.requests.count == 2)
        #expect(transport.requests[0].value(forHTTPHeaderField: "Authorization") == "Bearer gsk")
        #expect(transport.requests[1].value(forHTTPHeaderField: "Authorization") == nil)
        #expect(transport.requests[1].timeoutInterval == 8)
        #expect(log.lines.contains { $0.hasPrefix("probe https://api.groq.com/openai/v1/models 403 ") })
    }

    @Test("403 с ключом, но без ключа 200 → Key rejected (403)")
    func forbiddenKey() async {
        let transport = FakeTransport()
        transport.dataHandler = { request in
            if request.value(forHTTPHeaderField: "Authorization") == nil {
                return (jsonData(["data": []]), httpResponse(status: 200))
            }
            return (Data("{\"error\":{\"message\":\"Forbidden\"}}".utf8), httpResponse(status: 403))
        }
        let problem = await makeProbe(transport).probeModels(url: "https://api.groq.com/openai/v1", key: "gsk")
        #expect(problem == "Key rejected (403): Forbidden")
    }

    @Test("429 — ключ рабочий, просто лимит")
    func rateLimitedIsOk() async {
        let transport = FakeTransport()
        transport.dataHandler = { _ in (Data("{}".utf8), httpResponse(status: 429)) }
        let probe = makeProbe(transport)
        #expect(await probe.probeModels(url: "https://api.groq.com/openai/v1", key: "gsk") == KeyProbe.rateLimitedMessage)
        let settings = groqSettings()
        #expect(await probe.probeSpeech(settings: settings, endpoint: Endpoints.endpoint(settings, kind: .speech)) == KeyProbe.rateLimitedMessage)

        let lines = await probe.checkAll(settings: settings)
        #expect(lines.allSatisfy { $0.ok })
        #expect(lines.allSatisfy { $0.message == KeyProbe.rateLimitedMessage })
    }

    @Test("Сеть недоступна → разные сообщения для речи и /models")
    func networkErrors() async {
        let transport = FakeTransport()
        transport.dataHandler = { _ in throw URLError(.notConnectedToInternet) }
        let probe = makeProbe(transport)
        #expect(await probe.probeModels(url: "https://api.groq.com/openai/v1", key: "gsk") == "Could not reach the server")
        let settings = groqSettings()
        #expect(await probe.probeSpeech(settings: settings, endpoint: Endpoints.endpoint(settings, kind: .speech)) == "Could not reach the speech API")
    }

    @Test("Речь DeepSeek проверяется на /v1/tools/asr с WAV")
    func deepSeekSpeechProbe() async {
        let transport = FakeTransport()
        transport.dataHandler = { _ in (jsonData(["text": ""]), httpResponse(status: 200)) }
        let settings = deepSeekSettings()
        let problem = await makeProbe(transport).probeSpeech(
            settings: settings,
            endpoint: Endpoints.endpoint(settings, kind: .speech)
        )
        #expect(problem == "")
        #expect(transport.requests[0].url?.absoluteString == "https://api.deepseek.com/v1/tools/asr")
        let body = String(decoding: transport.requests[0].httpBody ?? Data(), as: UTF8.self)
        #expect(body.contains("RIFF"))
        #expect(!body.contains("name=\"model\""))
    }

    @Test("check(kind:) проверяет один канал")
    func singleCheck() async {
        let transport = FakeTransport()
        transport.dataHandler = { _ in (jsonData(["data": []]), httpResponse(status: 200)) }
        let probe = makeProbe(transport)
        #expect(await probe.check(kind: .text, settings: groqSettings()) == "")
        #expect(transport.requests.count == 1)
    }
}
