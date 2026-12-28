import Foundation
import Testing
@testable import ChikiBamCore

@Suite("LiveGate")
struct LiveGateTests {

    @Test("Выкидывает пустое и мусор Whisper")
    func dropsEmptyAndJunk() {
        #expect(LiveGate.isNoise("") == true)
        #expect(LiveGate.isNoise("  thanks for watching.  ") == true)
        #expect(LiveGate.isNoise("продолжение следует") == true)
        #expect(LiveGate.isNoise("Explain mutexes") == false)
        #expect(LiveGate.isNoise("спасибо за просмотр") == true)
        #expect(LiveGate.isNoise("धन्यवाद") == true)
    }

    @Test("Отвечает на вопросы и по force-cut, иначе гейт")
    func classifiesLines() {
        #expect(LiveGate.classify("What is TCP?") == .answer)
        #expect(LiveGate.classify("Что такое mutex?") == .answer)
        #expect(LiveGate.classify("Walk me through a time you") == .check)
        #expect(LiveGate.classify("Walk me through a time you", force: true) == .answer)
        #expect(LiveGate.classify("thanks") == .drop)
        #expect(LiveGate.classify("   ") == .drop)
    }

    @Test("Вопрос с закрывающей кавычкой тоже ответ")
    func questionWithClosingQuote() {
        #expect(LiveGate.classify("So what is a mutex?»") == .answer)
        #expect(LiveGate.classify("Что такое гонка данных؟") == .answer)
    }

    @Test("Замечает просьбы про код")
    func spotsCodingAsks() {
        #expect(LiveGate.wantsCode("напишите алгоритм") == true)
        #expect(LiveGate.wantsCode("implement a queue") == true)
        #expect(LiveGate.wantsCode("What is TCP?") == false)
        #expect(LiveGate.wantsCode("Implement binary search") == true)
        #expect(LiveGate.wantsCode("fix this code") == true)
    }

    @Test("Обрезает длинные реплики")
    func clipsLongLines() {
        let long = String(repeating: "x", count: 701)
        #expect(LiveGate.clip("short") == "short")
        #expect(LiveGate.clip(long).hasSuffix("…"))
        #expect(LiveGate.clip(long).count == 701)
        #expect(LiveGate.clip(String(repeating: "y", count: 700)).count == 700)
        #expect(LiveGate.clip("abcdef", max: 3) == "abc…")
    }
}
