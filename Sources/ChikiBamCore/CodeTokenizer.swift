import Foundation

/// Токен подсвеченного фрагмента кода (или строки контекста).
public struct CodeToken: Equatable, Sendable {
    public enum Kind: String, Equatable, Sendable {
        case plain
        case comment
        case string
        case number
        case keyword
        case function
        /// Строка-ограда ```` ```lang ```` / ```` ``` ```` при разметке контекста.
        case fence
    }

    public var kind: Kind
    public var text: String

    public init(kind: Kind, text: String) {
        self.kind = kind
        self.text = text
    }
}

/// Правила подсветки одного языка (порт `CODE_SPECS` из `lib/highlight.js`).
public struct CodeLanguageSpec: Equatable, Sendable {
    public var keywords: Set<String>
    public var lineComments: [String]
    public var blockComment: Bool
    /// `` `…` `` — строка (JS/TS/Go).
    public var template: Bool
    /// `"""…"""` / `'''…'''` (Python).
    public var triples: Bool
    /// Префиксы строк `r"…"`, `f"…"`, `b"…"`, `u"…"` (Python).
    public var prefixes: Bool
    public var ignoreCase: Bool
    /// HTML-режим: `<!-- -->` — комментарий, `<tag>` — функция (markup).
    public var html: Bool

    public init(
        keywords: Set<String> = [],
        lineComments: [String] = [],
        blockComment: Bool = false,
        template: Bool = false,
        triples: Bool = false,
        prefixes: Bool = false,
        ignoreCase: Bool = false,
        html: Bool = false
    ) {
        self.keywords = keywords
        self.lineComments = lineComments
        self.blockComment = blockComment
        self.template = template
        self.triples = triples
        self.prefixes = prefixes
        self.ignoreCase = ignoreCase
        self.html = html
    }
}

/// Блок разметки исходника контекста (для редактора с подсветкой фенсов).
public enum SourceBlock: Equatable, Sendable {
    case fence(String)
    case prose([CodeToken])
    case code(language: String, tokens: [CodeToken])
}

/// Подсветка кода (порт `lib/highlight.js`). Отдаёт токены, а не HTML.
public enum CodeTokenizer {
    private static func words(_ list: String) -> Set<String> {
        Set(list.split(whereSeparator: \.isWhitespace).map(String.init))
    }

    private static let jsWords = words(
        "if else for while return break continue switch case default do function class extends new try catch finally throw "
            + "const let var async await import export from of in typeof instanceof void delete yield this super static true false null undefined"
    )
    private static let javaWords = words(
        "abstract assert boolean break byte case catch char class const continue default do double else enum extends final finally "
            + "float for if implements import instanceof int interface long native new package private protected public return short "
            + "static super switch synchronized this throw throws transient try void volatile while true false null"
    )
    private static let cWords = words(
        "if else for while return break continue switch case default do struct enum const static sizeof typedef true false null"
    )

    /// Спецификации языков (ключевые слова дословно из эталона).
    public static let specs: [String: CodeLanguageSpec] = [
        "plain": CodeLanguageSpec(lineComments: ["//"], blockComment: true),
        "python": CodeLanguageSpec(
            keywords: words(
                "if elif else for while return break continue class def try except finally raise with as import from pass "
                    + "lambda yield global nonlocal assert del in is not and or None True False async await"
            ),
            lineComments: ["#"],
            triples: true,
            prefixes: true
        ),
        "javascript": CodeLanguageSpec(keywords: jsWords, lineComments: ["//"], blockComment: true, template: true),
        "typescript": CodeLanguageSpec(
            keywords: jsWords.union(words("type interface implements public private protected readonly declare namespace abstract enum as")),
            lineComments: ["//"],
            blockComment: true,
            template: true
        ),
        "java": CodeLanguageSpec(keywords: javaWords, lineComments: ["//"], blockComment: true),
        "kotlin": CodeLanguageSpec(
            keywords: words(
                "if else for while return break continue when class object fun val var try catch finally throw import package "
                    + "is in as true false null override open abstract interface data companion suspend"
            ),
            lineComments: ["//"],
            blockComment: true
        ),
        "go": CodeLanguageSpec(
            keywords: words(
                "break case chan const continue default defer else fallthrough for func go goto if import interface map package "
                    + "range return select struct switch type var true false nil"
            ),
            lineComments: ["//"],
            blockComment: true,
            template: true
        ),
        "rust": CodeLanguageSpec(
            keywords: words(
                "as async await break const continue crate dyn else enum extern false fn for if impl in let loop match mod move "
                    + "mut pub ref return self Self static struct super trait true type unsafe use where while"
            ),
            lineComments: ["//"],
            blockComment: true
        ),
        "cpp": CodeLanguageSpec(
            keywords: cWords.union(words("class namespace template typename public private protected virtual using new delete try catch throw bool nullptr this auto")),
            lineComments: ["//"],
            blockComment: true
        ),
        "csharp": CodeLanguageSpec(
            keywords: javaWords.union(words("var string bool namespace using async await lock params ref out")),
            lineComments: ["//"],
            blockComment: true
        ),
        "sql": CodeLanguageSpec(
            keywords: words(
                "select from where group by order having join left right inner outer on as insert into values update set delete "
                    + "create table drop alter and or not null is in like between distinct limit offset union all exists case when then "
                    + "else end primary key foreign references int integer text varchar boolean true false"
            ),
            lineComments: ["--"],
            blockComment: true,
            ignoreCase: true
        ),
        "bash": CodeLanguageSpec(
            keywords: words("if then fi else elif for while do done case esac function return echo export local"),
            lineComments: ["#"]
        ),
        "json": CodeLanguageSpec(keywords: words("true false null")),
        "yaml": CodeLanguageSpec(lineComments: ["#"]),
        "markup": CodeLanguageSpec(html: true),
    ]

    /// Псевдонимы языков (как в эталоне).
    public static let aliases: [String: String] = [
        "py": "python", "python3": "python",
        "js": "javascript", "jsx": "javascript", "mjs": "javascript", "node": "javascript",
        "ts": "typescript", "tsx": "typescript",
        "kt": "kotlin",
        "c++": "cpp", "cc": "cpp", "hpp": "cpp", "h": "cpp", "cxx": "cpp", "c": "cpp",
        "cs": "csharp", "c#": "csharp",
        "rs": "rust",
        "sh": "bash", "shell": "bash", "zsh": "bash",
        "yml": "yaml",
        "html": "markup", "xml": "markup", "svg": "markup",
        "md": "plain", "markdown": "plain",
    ]

    /// Спецификация по имени языка (неизвестный → `plain`).
    public static func spec(for language: String) -> CodeLanguageSpec {
        var id = language.lowercased()
        if id.hasPrefix(".") { id.removeFirst() }
        let alias = aliases[id] ?? id
        return specs[alias] ?? specs["plain"]!
    }

    // MARK: - Подсветка кода

    private static let numberRegex = try! NSRegularExpression(
        pattern: #"^[+-]?(?:0x[0-9a-fA-F]+|[0-9][0-9_]*(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?)"#
    )
    private static let pythonPrefixes: Set<String> = ["fr", "rf", "rb", "br", "r", "u", "b", "f"]

    /// Токенизировать код: ключевые слова, строки, числа, комментарии, вызовы функций.
    public static func tokenize(_ code: String, language: String) -> [CodeToken] {
        tokenize(code, spec: spec(for: language))
    }

    static func tokenize(_ code: String, spec: CodeLanguageSpec) -> [CodeToken] {
        let chars = Array(code)
        let count = chars.count
        var tokens: [CodeToken] = []
        var plain = ""
        var index = 0

        func flushPlain() {
            if !plain.isEmpty {
                tokens.append(CodeToken(kind: .plain, text: plain))
                plain = ""
            }
        }

        func take(_ kind: CodeToken.Kind, end: Int) {
            flushPlain()
            tokens.append(CodeToken(kind: kind, text: String(chars[index..<end])))
            index = end
        }

        func starts(with needle: [Character], at start: Int) -> Bool {
            guard start >= 0, start + needle.count <= count else { return false }
            for offset in 0..<needle.count where chars[start + offset] != needle[offset] {
                return false
            }
            return true
        }

        func indexOf(_ needle: [Character], from start: Int) -> Int? {
            guard !needle.isEmpty else { return start }
            var position = max(0, start)
            while position + needle.count <= count {
                if starts(with: needle, at: position) { return position }
                position += 1
            }
            return nil
        }

        func readString(_ start: Int) -> Int {
            guard start < count else { return start }
            if spec.triples {
                if starts(with: ["\"", "\"", "\""], at: start) || starts(with: ["'", "'", "'"], at: start) {
                    let quote = [chars[start], chars[start + 1], chars[start + 2]]
                    if let end = indexOf(quote, from: start + 3) { return end + 3 }
                    return count
                }
            }
            let quote = chars[start]
            guard quote == "\"" || quote == "'" || (quote == "`" && spec.template) else { return start }
            var position = start + 1
            while position < count {
                if chars[position] == "\\" {
                    position += 2
                    continue
                }
                if chars[position] == "\n" && quote != "`" { return start }
                if chars[position] == quote { return position + 1 }
                position += 1
            }
            return count
        }

        func numberLength(from start: Int) -> Int? {
            let rest = String(chars[start...])
            let ns = rest as NSString
            guard let match = numberRegex.firstMatch(in: rest, options: [], range: NSRange(location: 0, length: ns.length)),
                  match.range.location == 0 else {
                return nil
            }
            let text = ns.substring(with: match.range)
            guard text.contains(where: { $0.isNumber }) else { return nil }
            return match.range.length
        }

        func isCodeWord(_ character: Character) -> Bool {
            guard character.isASCII else { return false }
            return character.isLetter || character.isNumber || character == "_"
        }

        func isFunctionCall(from start: Int) -> Bool {
            var position = start
            while position < count, chars[position].isWhitespace { position += 1 }
            return position < count && chars[position] == "("
        }

        while index < count {
            if spec.blockComment, starts(with: ["/", "*"], at: index) {
                let end = indexOf(["*", "/"], from: index + 2)
                take(.comment, end: end.map { $0 + 2 } ?? count)
                continue
            }
            if spec.html, starts(with: ["<", "!", "-", "-"], at: index) {
                let end = indexOf(["-", "-", ">"], from: index + 4)
                take(.comment, end: end.map { $0 + 3 } ?? count)
                continue
            }
            if spec.lineComments.contains(where: { starts(with: Array($0), at: index) }) {
                let end = indexOf(["\n"], from: index)
                take(.comment, end: end ?? count)
                continue
            }
            if spec.html, chars[index] == "<" {
                let end = indexOf([">"], from: index + 1)
                take(.function, end: end.map { $0 + 1 } ?? min(count, index + 1))
                continue
            }

            let stringEnd = readString(index)
            if stringEnd > index {
                take(.string, end: stringEnd)
                continue
            }

            let character = chars[index]
            let previous = index > 0 ? chars[index - 1] : nil
            let previousIsWord = previous.map(isCodeWord) ?? false
            if (character == "+" || character == "-" || (character >= "0" && character <= "9")), !previousIsWord {
                if let length = numberLength(from: index), length > 0 {
                    take(.number, end: index + length)
                    continue
                }
            }

            if character.isASCII, character.isLetter || character == "_" {
                var end = index + 1
                while end < count, isCodeWord(chars[end]) { end += 1 }
                let word = String(chars[index..<end])
                if spec.prefixes, pythonPrefixes.contains(word.lowercased()), end < count,
                   chars[end] == "\"" || chars[end] == "'" {
                    let stringEnd = readString(end)
                    if stringEnd > end {
                        take(.string, end: stringEnd)
                        continue
                    }
                }
                let key = spec.ignoreCase ? word.lowercased() : word
                if spec.keywords.contains(key) {
                    take(.keyword, end: end)
                } else if isFunctionCall(from: end) {
                    take(.function, end: end)
                } else {
                    plain += word
                    index = end
                }
                continue
            }

            plain.append(character)
            index += 1
        }

        flushPlain()
        return tokens
    }

    // MARK: - Разметка исходника контекста (редактор)

    /// Строка контекста вне фенса: заголовок — `.keyword`, `` `код` `` — `.string`.
    public static func paintProseLine(_ line: String) -> [CodeToken] {
        if line.range(of: #"^\s{0,3}#{1,6}\s+\S"#, options: .regularExpression) != nil {
            return line.isEmpty ? [] : [CodeToken(kind: .keyword, text: line)]
        }
        let chars = Array(line)
        var tokens: [CodeToken] = []
        var plain = ""
        var index = 0

        func flush() {
            if !plain.isEmpty {
                tokens.append(CodeToken(kind: .plain, text: plain))
                plain = ""
            }
        }

        while index < chars.count {
            if chars[index] == "`" {
                var close: Int?
                var probe = index + 1
                while probe < chars.count {
                    if chars[probe] == "`" {
                        close = probe
                        break
                    }
                    probe += 1
                }
                if let close {
                    flush()
                    tokens.append(CodeToken(kind: .string, text: String(chars[index...close])))
                    index = close + 1
                    continue
                }
            }
            plain.append(chars[index])
            index += 1
        }
        flush()
        return tokens
    }

    /// Разметка исходника контекста: фенсы, заголовки, инлайн-код, подсветка внутри фенсов.
    public static func paintSource(_ source: String) -> [SourceBlock] {
        var blocks: [SourceBlock] = []
        var inFence = false
        var language = ""
        var buffer: [String] = []

        func flushFence() {
            guard !buffer.isEmpty else { return }
            blocks.append(.code(
                language: language,
                tokens: tokenize(buffer.joined(separator: "\n"), language: language)
            ))
            buffer = []
        }

        for line in source.components(separatedBy: "\n") {
            if !inFence, let lang = fenceOpenLanguage(line) {
                inFence = true
                language = lang
                blocks.append(.fence(line))
                continue
            }
            if inFence, line.trimmed == "```" {
                flushFence()
                inFence = false
                language = ""
                blocks.append(.fence(line))
                continue
            }
            if inFence {
                buffer.append(line)
                continue
            }
            blocks.append(.prose(paintProseLine(line)))
        }
        if inFence {
            flushFence()
        }
        return blocks
    }

    /// Язык открывающей ограды ```` ```lang ```` (или пустая строка), иначе `nil`.
    private static func fenceOpenLanguage(_ line: String) -> String? {
        let trimmed = line.trimmed
        guard trimmed.hasPrefix("```") else { return nil }
        let rest = String(trimmed.dropFirst(3)).trimmed
        let allowed = rest.allSatisfy { character in
            character.isASCII && (character.isLetter || character.isNumber || "+#.-_".contains(character))
        }
        return allowed ? rest : nil
    }
}
