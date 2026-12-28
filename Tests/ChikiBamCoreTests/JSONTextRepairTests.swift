import Foundation
import Testing
@testable import ChikiBamCore

@Suite("JSONTextRepair")
struct JSONTextRepairTests {

    @Test("Одиночный старший суррогат заменяется на U+FFFD")
    func loneHighSurrogate() throws {
        let json = Data(#"{"text":"hi \udfa4!"}"#.utf8)
        #expect((try? JSONDecoder().decode([String: String].self, from: json)) == nil)
        let decoded = try #require(JSONTextRepair.decode([String: String].self, from: json))
        #expect(decoded["text"] == "hi \u{FFFD}!")
    }

    @Test("Одиночный младший суррогат тоже заменяется")
    func loneLowSurrogate() throws {
        let json = Data(#"{"text":"\ude00"}"#.utf8)
        let decoded = try #require(JSONTextRepair.decode([String: String].self, from: json))
        #expect(decoded["text"] == "\u{FFFD}")
    }

    @Test("Валидная пара не трогается")
    func validPairUntouched() throws {
        let json = Data(#"{"text":"emoji \ud83d\ude00 ok"}"#.utf8)
        #expect(JSONTextRepair.repairSurrogates(json) == json)
        let decoded = try #require(JSONTextRepair.decode([String: String].self, from: json))
        #expect(decoded["text"] == "emoji \u{1F600} ok")
    }

    @Test("Экранированный бэкслэш не считается суррогатом")
    func escapedBackslashUntouched() throws {
        let json = Data(#"{"text":"literal \\udfa4"}"#.utf8)
        #expect(JSONTextRepair.repairSurrogates(json) == json)
        let decoded = try #require(JSONTextRepair.decode([String: String].self, from: json))
        #expect(decoded["text"] == #"literal \udfa4"#)
    }

    @Test("Обычный JSON не меняется")
    func validJSONUntouched() throws {
        let json = Data(#"{"text":"привет \u00e9 \"quoted\"","n":1}"#.utf8)
        #expect(JSONTextRepair.repairSurrogates(json) == json)
        let object = JSONTextRepair.object(from: json) as? [String: Any]
        #expect(object?["text"] as? String == #"привет é "quoted""#)
    }

    @Test("Битый JSON всё равно не декодируется")
    func brokenStaysNil() {
        #expect(JSONTextRepair.decode([String: String].self, from: Data("{oops".utf8)) == nil)
        #expect(JSONTextRepair.object(from: Data("{oops".utf8)) == nil)
    }
}
