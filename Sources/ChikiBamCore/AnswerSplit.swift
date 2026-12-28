import Foundation

/// Разделение ответа на «скажи вслух» и решение (порт `lib/answer.js`).
public enum AnswerSplit {
    public static let solutionMark = "<<<SOLUTION>>>"

    public struct Parts: Equatable, Sendable {
        public var say: String
        public var solution: String
    }

    /// Прячет частично написанный маркер в конце стрима
    /// (`"hello <<<SOLUT"` → `"hello "`).
    public static func stripPartialMark(_ text: String) -> String {
        let heads = [solutionMark, "\n" + solutionMark]
        var cut = 0
        for head in heads {
            var n = min(head.count - 1, text.count)
            while n >= 3 {
                if text.hasSuffix(String(head.prefix(n))) {
                    cut = max(cut, n)
                    break
                }
                n -= 1
            }
        }
        return cut > 0 ? String(text.dropLast(cut)) : text
    }

    /// Делит ответ: до маркера — речь, после — код/решение.
    public static func split(_ raw: String) -> Parts {
        if let range = raw.range(of: solutionMark) {
            let say = String(raw[..<range.lowerBound]).trimmed
            let solution = droppingLeadingWhitespaceThroughFirstNewline(String(raw[range.upperBound...]))
            return Parts(say: say, solution: solution)
        }
        return Parts(say: stripPartialMark(raw).trimmedTrailing, solution: "")
    }

    /// Аналог `replace(/^\s*\n/, '')`: срезает ведущие пробелы до первого перевода строки.
    private static func droppingLeadingWhitespaceThroughFirstNewline(_ text: String) -> String {
        guard let firstNewline = text.firstIndex(of: "\n") else { return text }
        let prefix = text[..<firstNewline]
        guard prefix.allSatisfy({ $0.isWhitespace }) else { return text }
        return String(text[text.index(after: firstNewline)...])
    }
}
