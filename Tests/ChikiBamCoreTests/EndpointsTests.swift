import Foundation
import Testing
@testable import ChikiBamCore

@Suite("Endpoints")
struct EndpointsTests {

    @Test("Распознаёт хосты Groq и DeepSeek")
    func detectsGroqAndDeepSeekHosts() {
        #expect(Endpoints.isGroqURL("https://api.groq.com/openai/v1") == true)
        #expect(Endpoints.isDeepSeekURL("https://api.deepseek.com") == true)
        #expect(Endpoints.isGroqURL("https://api.deepseek.com") == false)
        #expect(Endpoints.isDeepSeekURL("https://api.groq.com/openai/v1") == false)
        #expect(Endpoints.isDeepSeekURL("") == false)
    }

    @Test("Строит DeepSeek ASR из любого base")
    func buildsDeepSeekASRFromAnyBase() {
        #expect(Endpoints.deepSeekASRURL("https://api.deepseek.com") == "https://api.deepseek.com/v1/tools/asr")
        #expect(Endpoints.deepSeekASRURL("https://api.deepseek.com/") == "https://api.deepseek.com/v1/tools/asr")
        #expect(Endpoints.deepSeekASRURL("https://api.deepseek.com/v1") == "https://api.deepseek.com/v1/tools/asr")
        #expect(Endpoints.deepSeekASRURL("https://api.deepseek.com/openai/v1") == "https://api.deepseek.com/v1/tools/asr")
    }

    @Test("Речь идёт в ASR для DeepSeek и в transcriptions для остальных")
    func routesSpeechEndpoint() {
        let deepSeek = Endpoint(url: "https://api.deepseek.com", key: "")
        #expect(Endpoints.speechURL(deepSeek) == "https://api.deepseek.com/v1/tools/asr")

        let groq = Endpoint(url: "https://api.groq.com/openai/v1", key: "")
        #expect(Endpoints.speechURL(groq) == "https://api.groq.com/openai/v1/audio/transcriptions")
    }

    @Test("Заполняет пустые каналы общим URL и ключом")
    func fillsEmptyChannels() {
        let settings = AppSettings(
            speechBaseUrl: "", speechApiKey: "",
            textBaseUrl: "", textApiKey: "",
            visionBaseUrl: "", visionApiKey: ""
        )
        let filled = Endpoints.fillEmptyChannels(settings, sharedBaseURL: nil, sharedKey: "gsk_x")
        #expect(filled.speechBaseUrl == Endpoints.defaultBaseURL)
        #expect(filled.textApiKey == "gsk_x")
        #expect(filled.visionApiKey == "gsk_x")
    }

    @Test("Сохраняет явный DeepSeek-адрес речи и ключ")
    func keepsExplicitDeepSeekSpeech() {
        let settings = AppSettings(
            speechBaseUrl: "https://api.deepseek.com", speechApiKey: "sk-speech",
            textBaseUrl: "https://api.deepseek.com", textApiKey: "sk-text",
            visionBaseUrl: "", visionApiKey: ""
        )
        let filled = Endpoints.fillEmptyChannels(
            settings,
            sharedBaseURL: "https://api.groq.com/openai/v1",
            sharedKey: "gsk_old"
        )
        #expect(filled.speechBaseUrl == "https://api.deepseek.com")
        #expect(filled.speechApiKey == "sk-speech")
        #expect(filled.visionBaseUrl == Endpoints.defaultBaseURL)
        #expect(filled.visionApiKey == "gsk_old")

        let speech = Endpoints.endpoint(filled, kind: .speech)
        #expect(speech.isDeepSeek == true)
        #expect(speech.isGroq == false)
        #expect(Endpoints.speechURL(speech) == "https://api.deepseek.com/v1/tools/asr")
    }

    @Test("Клампит contextLimit")
    func clampsContextLimit() {
        #expect(Endpoints.contextLimit(nil) == 16000)
        #expect(Endpoints.contextLimit(10) == 500)
        #expect(Endpoints.contextLimit(4_000_000_000) == 4_000_000)
        #expect(Endpoints.contextLimit(40_000) == 40_000)
    }

    @Test("hasAnyAPIKey смотрит на ключ речи или текста")
    func hasAnyAPIKey() {
        let empty = AppSettings(speechApiKey: "", textApiKey: "", visionApiKey: "")
        #expect(Endpoints.hasAnyAPIKey(empty) == false)
        #expect(Endpoints.hasAnyAPIKey(AppSettings(textApiKey: "sk-1")) == true)
        #expect(Endpoints.hasAnyAPIKey(AppSettings(speechApiKey: "sk-2")) == true)
        #expect(Endpoints.hasAnyAPIKey(AppSettings(textApiKey: "  ")) == false)
    }

    @Test("endpoint() обрезает хвостовой слэш и читает свой канал")
    func endpointPerKind() {
        let settings = AppSettings(
            speechBaseUrl: "https://api.groq.com/openai/v1/",
            speechApiKey: "k-speech",
            textBaseUrl: "https://api.deepseek.com/",
            textApiKey: "k-text",
            visionBaseUrl: "https://api.groq.com/openai/v1",
            visionApiKey: "k-vision"
        )
        #expect(Endpoints.endpoint(settings, kind: .speech).url == "https://api.groq.com/openai/v1")
        #expect(Endpoints.endpoint(settings, kind: .speech).key == "k-speech")
        #expect(Endpoints.endpoint(settings, kind: .text).isDeepSeek == true)
        #expect(Endpoints.endpoint(settings, kind: .vision).key == "k-vision")
        // Регистр в URL не мешает распознаванию провайдера.
        #expect(Endpoints.isGroqURL("HTTPS://API.GROQ.COM/openai/v1") == true)
    }
}
