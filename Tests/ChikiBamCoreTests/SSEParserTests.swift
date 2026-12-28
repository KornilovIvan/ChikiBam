import Foundation
import Testing
@testable import ChikiBamCore

@Suite("SSEParser")
struct SSEParserTests {

    @Test("Достаёт data-часть строки")
    func payloadFromLine() {
        #expect(SSEParser.payload(fromLine: "data: {\"a\":1}") == "{\"a\":1}")
        #expect(SSEParser.payload(fromLine: "data:{\"a\":1}") == "{\"a\":1}")
        #expect(SSEParser.payload(fromLine: "data: {\"a\":1}\r") == "{\"a\":1}")
        #expect(SSEParser.payload(fromLine: "data: [DONE]") == nil)
        #expect(SSEParser.payload(fromLine: ": keep-alive") == nil)
        #expect(SSEParser.payload(fromLine: "event: message") == nil)
        #expect(SSEParser.payload(fromLine: "data:   ") == nil)
        #expect(SSEParser.payload(fromLine: "") == nil)
    }

    @Test("Дельта из JSON-чанка")
    func deltaFromPayload() {
        let chunk = String(data: jsonData(["choices": [["delta": ["content": "Hel"]]]]), encoding: .utf8)!
        #expect(SSEParser.delta(from: chunk) == "Hel")
        // Нет content (роль, служебные поля, пустой delta) → nil.
        #expect(SSEParser.delta(from: #"{"choices":[{"delta":{"role":"assistant"}}]}"#) == nil)
        #expect(SSEParser.delta(from: #"{"choices":[{"delta":{"content":""}}]}"#) == nil)
        #expect(SSEParser.delta(from: #"{"choices":[{"delta":{"content":null}}]}"#) == nil)
        #expect(SSEParser.delta(from: #"{"choices":[]}"#) == nil)
        #expect(SSEParser.delta(from: #"{"error":{"message":"bad"}}"#) == nil)
        #expect(SSEParser.delta(from: "not json") == nil)
    }
}
