import Foundation
import Testing
@testable import ChikiBamCore

@Suite("ChatRequest messages & retry")
struct ChatRequestMessagesTests {

    @Test("buildMessages: системный промпт + DIALOGUE + вопрос")
    func buildMessages() throws {
        let plain = ChatRequest.buildMessages(content: .text("What is TCP?"), settings: AppSettings(language: "ru"))
        #expect(plain.count == 2)
        #expect(plain[0].role == .system)
        let system = try #require(plain[0].content.textValue)
        #expect(system.hasPrefix(Prompts.systemPrompt(language: "ru")))
        #expect(!system.contains(Prompts.dialogueSuffix))
        #expect(plain[1].content == .text("What is TCP?"))

        let dialogue = ChatRequest.buildMessages(content: .text("Q"), settings: AppSettings(language: "ru"), dialogue: true)
        let dialogueSystem = try #require(dialogue[0].content.textValue)
        #expect(dialogueSystem == Prompts.systemPrompt(language: "ru") + "\n\n" + Prompts.dialogueSuffix)
    }

    @Test("gateMessages: последняя реплика и до трёх предыдущих")
    func gateMessages() throws {
        let messages = ChatRequest.gateMessages(
            line: "  What is TCP?  ",
            before: ["A", "B", "C", "D"]
        )
        #expect(messages[0].content == .text(Prompts.gatePrompt))
        #expect(messages[1].content == .text(
            "Earlier lines:\nInterviewer: B\nInterviewer: C\nInterviewer: D\n\nLAST interviewer line:\nWhat is TCP?"
        ))

        let single = ChatRequest.gateMessages(line: "Давайте теперь")
        #expect(single[1].content == .text("LAST interviewer line:\nДавайте теперь"))

        let long = String(repeating: "x", count: 1300)
        let clipped = try #require(ChatRequest.gateMessages(line: long)[1].content.textValue)
        #expect(clipped.hasSuffix(String(repeating: "x", count: 1200)))

        let longBefore = ChatRequest.gateMessages(line: "Q", before: [String(repeating: "y", count: 400)])
        let beforeLine = try #require(longBefore[1].content.textValue)
        #expect(beforeLine.contains(String(repeating: "y", count: 300)))
        #expect(!beforeLine.contains(String(repeating: "y", count: 301)))
    }

    @Test("summarizeMessages: реплики собеседника, пустые пропускаются, me отбрасывается")
    func summarizeMessages() {
        let turns = [
            ChatTurn(role: "me", text: "mine"),
            ChatTurn(role: "interviewer", text: "  Что такое mutex?  "),
            ChatTurn(role: "interviewer", text: "   "),
            ChatTurn(role: "interviewer", text: "А каналы?"),
        ]
        let fresh = ChatRequest.summarizeMessages(summary: "", turns: turns)
        #expect(fresh[0].content == .text(Prompts.summarizePrompt))
        #expect(fresh[1].content == .text("New lines:\nInterviewer: Что такое mutex?\nInterviewer: А каналы?"))

        let withPrior = ChatRequest.summarizeMessages(summary: "  Ранее  ", turns: turns)
        #expect(withPrior[1].content == .text(
            "Earlier summary:\nРанее\n\nNew lines:\nInterviewer: Что такое mutex?\nInterviewer: А каналы?"
        ))
    }

    @Test("JSON-вид сообщений и частей")
    func jsonShape() throws {
        let text = ChatPromptMessage.text(role: .user, "hi").jsonObject
        #expect(text["role"] as? String == "user")
        #expect(text["content"] as? String == "hi")

        let message = ChatPromptMessage(
            role: .user,
            content: .parts([.text("look"), .image(base64DataURI: "data:image/jpeg;base64,AAA")])
        )
        let json = message.jsonObject
        let parts = try #require(json["content"] as? [[String: Any]])
        #expect(parts.count == 2)
        #expect(parts[0]["type"] as? String == "text")
        #expect(parts[0]["text"] as? String == "look")
        #expect(parts[1]["type"] as? String == "image_url")
        #expect((parts[1]["image_url"] as? [String: Any])?["url"] as? String == "data:image/jpeg;base64,AAA")
    }

    @Test("Retry-After: секунды, HTTP-дата, мусор")
    func retryAfterParsing() {
        #expect(ChatRequest.parseRetryAfter("12") == 12_000)
        #expect(ChatRequest.parseRetryAfter(" 3.5 ") == 3_500)
        #expect(ChatRequest.parseRetryAfter("-5") == 0)
        #expect(ChatRequest.parseRetryAfter("") == nil)
        #expect(ChatRequest.parseRetryAfter(nil) == nil)
        #expect(ChatRequest.parseRetryAfter("мусор") == nil)
        // 21 Oct 2015 07:28:00 GMT = 1445412480; «сейчас» на 20 с раньше.
        let now = Date(timeIntervalSince1970: 1_445_412_460)
        #expect(ChatRequest.parseRetryAfter("Wed, 21 Oct 2015 07:28:00 GMT", now: now) == 20_000)
    }

    @Test("retryDelay с заголовком: максимум из заголовка и тела, cap 60 с")
    func retryDelayWithHeader() {
        #expect(ChatRequest.retryDelay(body: "try again in 2s", retryAfter: "5") == 5_000)
        #expect(ChatRequest.retryDelay(body: "", retryAfter: "3") == 3_000)
        #expect(ChatRequest.retryDelay(body: "try again in 2s", retryAfter: nil) == 2_400)
        #expect(ChatRequest.retryDelay(body: "no hint", retryAfter: nil) == ChatRequest.defaultRetryMs)
        #expect(ChatRequest.retryDelay(body: "no hint", retryAfter: "мусор") == ChatRequest.defaultRetryMs)
        #expect(ChatRequest.retryDelay(body: "", retryAfter: "999") == 60_000)
        #expect(ChatRequest.retryDelay(body: "try again in 999s", retryAfter: nil) == 25_000)
    }

    @Test("isRequestTooLarge распознаёт «Request too large»")
    func tooLargeDetection() {
        #expect(ChatRequest.isRequestTooLarge("Request Too Large for model") == true)
        #expect(ChatRequest.isRequestTooLarge("OTPM: Limit 1000") == false)
        #expect(ChatRequest.isRequestTooLarge("") == false)
    }
}

private extension UserContent {
    /// Текст, если содержимое — одна текстовая часть.
    var textValue: String? {
        if case .text(let value) = self { return value }
        return nil
    }
}
