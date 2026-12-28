import Foundation
import Testing
@testable import ChikiBamCore

@Suite("ChatRequest")
struct ChatRequestTests {

    @Test("Задержка повтора из тела Groq")
    func retryDelay() {
        #expect(ChatRequest.retryDelay("Please try again in 13.02s") == 13420)
        #expect(ChatRequest.retryDelay("try again in 0.2s") == 600)
        #expect(ChatRequest.retryDelay("no hint") == ChatRequest.defaultRetryMs)
        #expect(ChatRequest.retryDelay("try again in 999s") == 25000)
        #expect(ChatRequest.defaultRetryMs == 12000)
    }

    @Test("Код и скриншоты требуют места, старый хвост — нет")
    func needsCodeRoom() {
        #expect(ChatRequest.needsCodeRoom(.text("write a function that reverses a list")) == true)
        #expect(ChatRequest.needsCodeRoom(.text("напишите функцию")) == true)
        #expect(ChatRequest.needsCodeRoom(.text("What is TCP?")) == false)
        #expect(ChatRequest.needsCodeRoom(.parts([.image(base64DataURI: "data:image/jpeg;base64,AA")])) == true)
        #expect(ChatRequest.needsCodeRoom(.parts([.text("Explain this")])) == false)
        #expect(ChatRequest.needsCodeRoom(.parts([.text("look"), .image(base64DataURI: "data:image/jpeg;base64,AA")])) == true)

        let old = String(repeating: "write a function now ", count: 80)
            + String(repeating: "x", count: 800)
            + "What is TCP?"
        #expect(ChatRequest.needsCodeRoom(.text(old)) == false)
        #expect(ChatRequest.needsCodeRoom(.text("leetcode two sum")) == true)
        #expect(ChatRequest.needsCodeRoom(.text("design a system for chat")) == true)
    }

    @Test("Бюджет max_tokens по языку и gpt-oss")
    func maxTokens() {
        #expect(ChatRequest.maxTokens(for: AppSettings(language: ""), model: "llama", roomy: false) == 1600)
        #expect(ChatRequest.maxTokens(for: AppSettings(language: "ru"), model: "llama", roomy: false) == 2000)
        #expect(ChatRequest.maxTokens(for: AppSettings(language: "hi"), model: "llama", roomy: false) == 2000)
        #expect(ChatRequest.maxTokens(for: AppSettings(language: "en"), model: "llama", roomy: true) == 5000)
        #expect(ChatRequest.maxTokens(for: AppSettings(language: ""), model: "openai/gpt-oss-120b", roomy: false) == 4100)
        #expect(ChatRequest.maxTokens(for: AppSettings(maxTokens: 80), model: "x", roomy: true) == 80)
        // Значение меньше 50 не считается явным — работает обычный бюджет.
        #expect(ChatRequest.maxTokens(for: AppSettings(language: "", maxTokens: 10), model: "x", roomy: false) == 1600)
    }

    @Test("Reasoning-поля Groq и отключение thinking у DeepSeek")
    func reasoningAndProviderOptions() {
        let gpt = ChatRequest.reasoningOptions(model: "openai/gpt-oss-120b", roomy: false)
        #expect(gpt.reasoningEffort == "low")
        #expect(gpt.includeReasoning == false)
        #expect(gpt.thinkingDisabled == false)
        #expect(gpt.isEmpty == false)

        let qwen = ChatRequest.reasoningOptions(model: "qwen/qwen3.8-27b", roomy: false)
        #expect(qwen.reasoningEffort == "none")
        #expect(qwen.includeReasoning == nil)
        #expect(ChatRequest.reasoningOptions(model: "qwen/qwen3.8-27b", roomy: true).reasoningEffort == "low")

        let llama = ChatRequest.reasoningOptions(model: "llama-3.3-70b", roomy: false)
        #expect(llama.isEmpty == true)

        let groq = Endpoint(url: "https://api.groq.com/openai/v1", key: "")
        #expect(ChatRequest.providerOptions(model: "openai/gpt-oss-120b", endpoint: groq, roomy: false).reasoningEffort == "low")

        let deepSeek = Endpoint(url: "https://api.deepseek.com", key: "")
        #expect(ChatRequest.providerOptions(model: "m", endpoint: deepSeek, roomy: false).thinkingDisabled == true)

        let openAI = Endpoint(url: "https://api.openai.com/v1", key: "")
        #expect(ChatRequest.providerOptions(model: "m", endpoint: openAI, roomy: false).isEmpty == true)
    }

    @Test("Понятные ошибки и диагностика ключа")
    func errorsAndKeyFailures() {
        #expect(ChatRequest.friendlyError(status: 401, body: "").contains("rejected"))
        #expect(ChatRequest.friendlyError(status: 429, body: "OTPM", groq: true).contains("1,000"))
        #expect(ChatRequest.friendlyError(status: 429, body: "try again in 2s", groq: false)
            == "Rate limit reached. Wait about 3 seconds and try again.")
        #expect(ChatRequest.friendlyError(status: 429, body: "try again in 2s", groq: true).contains("Wait about 3 seconds"))
        #expect(ChatRequest.friendlyError(status: 429, body: "request too large", groq: true).contains("too big"))
        #expect(ChatRequest.friendlyError(status: 400, body: #"{"error":{"message":"nope"}}"#) == "API error 400: nope")
        #expect(ChatRequest.friendlyError(status: 413, body: "").contains("too large"))
        #expect(ChatRequest.friendlyError(status: 500, body: "raw text").hasPrefix("API error 500: raw"))

        #expect(ChatRequest.describeKeyFail(status: 401, body: "").contains("not valid"))
        #expect(ChatRequest.describeKeyFail(status: 403, body: #"{"error":{"message":"Forbidden"}}"#).contains("Forbidden"))
        #expect(ChatRequest.describeKeyFail(status: 403, body: "<html>cloudflare</html>").contains("Blocked"))
        #expect(ChatRequest.describeKeyFail(status: 401, body: #"{"error":{"message":"bad key"}}"#) == "Key rejected (401): bad key")
        #expect(ChatRequest.describeKeyFail(status: 500, body: "") == "Server said 500")
    }

    @Test("Чтение вопроса и ответа гейта")
    func askAndGateReply() {
        #expect(ChatRequest.readAsk("hi") == "hi")
        #expect(ChatRequest.readAsk(nil) == "")
        #expect(ChatRequest.parseGateReply("ANSWER") == .answer)
        #expect(ChatRequest.parseGateReply("I think WAIT now") == .wait)
        #expect(ChatRequest.parseGateReply("maybe SKIP that") == .skip)
        #expect(ChatRequest.parseGateReply("nope") == .answer)
    }

    @Test("Остаток бюджета вывода OTPM")
    func outputBudget() {
        #expect(ChatRequest.outputBudgetLeft(body: "OTPM: Limit 1000, Used 600", current: 900) == 380)
        #expect(ChatRequest.outputBudgetLeft(body: "no otpm", current: 900) == 0)
        #expect(ChatRequest.outputBudgetLeft(body: "output tokens per minute Limit 1000, Used 900", current: 800) == 0)
        #expect(ChatRequest.outputBudgetLeft(body: "OTPM: Used 600", current: 900) == 0)
    }

    @Test("Подписи отсутствующих ключей")
    func missingKeys() {
        #expect(ChatRequest.missingKey(.speech).contains("speech"))
        #expect(ChatRequest.missingKey(.vision).contains("image"))
        #expect(ChatRequest.missingKey(.text).contains("text"))
        #expect(ChatRequest.missingKey(.text).contains("Settings (⚙)"))
    }
}
