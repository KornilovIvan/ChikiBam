import Foundation
import Testing
@testable import ChikiBamCore

@Suite("AnswerSplit")
struct AnswerSplitTests {

    @Test("Делит ответ на речь и решение")
    func splitsSpokenAndSolution() {
        let raw = "Say this first\n<<<SOLUTION>>>\nfunc main() {}"
        let parts = AnswerSplit.split(raw)
        #expect(parts.say == "Say this first")
        #expect(parts.solution == "func main() {}")
    }

    @Test("Срезает ведущие пробелы после маркера")
    func dropsLeadingBlankAfterMark() {
        let parts = AnswerSplit.split("talk <<<SOLUTION>>>   \ncode()")
        #expect(parts.say == "talk")
        #expect(parts.solution == "code()")
    }

    @Test("Прячет частично написанный маркер")
    func hidesPartialMark() {
        #expect(AnswerSplit.stripPartialMark("hello <<<SOLUT") == "hello ")
        #expect(AnswerSplit.stripPartialMark("hello <<<") == "hello ")
        #expect(AnswerSplit.stripPartialMark("hello <<") == "hello <<")
        let parts = AnswerSplit.split("hello <<<SOLU")
        #expect(parts.say == "hello")
        #expect(parts.solution == "")
    }

    @Test("Без маркера всё считается речью")
    func missingMarkMeansAllSpoken() {
        let parts = AnswerSplit.split("just talk   ")
        #expect(parts.say == "just talk")
        #expect(parts.solution == "")
    }

    @Test("Код после маркера сохраняет переводы строк")
    func keepsCodeNewlines() {
        let parts = AnswerSplit.split("plan\n<<<SOLUTION>>>\n\nline1\nline2")
        #expect(parts.say == "plan")
        #expect(parts.solution.hasSuffix("line1\nline2"))
    }
}
