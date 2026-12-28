import Foundation

/// Инлайновый токен разметки.
public indirect enum MarkdownInline: Equatable, Sendable {
    case text(String)
    case code(String)
    case bold([MarkdownInline])
    case italic([MarkdownInline])
    case link(text: [MarkdownInline], url: String)

    /// Текст без разметки (для копирования/поиска).
    public var plainText: String {
        switch self {
        case .text(let value):
            return value
        case .code(let value):
            return value
        case .bold(let inner), .italic(let inner):
            return inner.plainText
        case .link(let text, _):
            return text.plainText
        }
    }
}

public extension Array where Element == MarkdownInline {
    var plainText: String {
        map(\.plainText).joined()
    }
}

/// Пункт списка: строки текста (перенос — `<br>`) и вложенные блоки (списки).
public struct MarkdownListItem: Equatable, Sendable {
    public var lines: [[MarkdownInline]]
    public var children: [MarkdownBlock]

    public init(lines: [[MarkdownInline]] = [], children: [MarkdownBlock] = []) {
        self.lines = lines
        self.children = children
    }
}

/// Блочный токен разметки (порт `renderBlocks`/`renderMarkdown` без HTML).
public indirect enum MarkdownBlock: Equatable, Sendable {
    /// Абзац: строки (в HTML эталона соединяются `<br>`).
    case paragraph([[MarkdownInline]])
    /// Короткая жирная метка-заголовок раздела (`**Say it:**`).
    case section([MarkdownInline])
    case heading(level: Int, text: [MarkdownInline])
    case list(ordered: Bool, start: Int, items: [MarkdownListItem])
    case quote([MarkdownInline])
    case divider
    /// Фенс-код: язык и содержимое (подсветка — `CodeTokenizer.tokenize`).
    case code(language: String, code: String)
    /// Содержимое после метки «Say it / Sample answer / Answer» (до следующего раздела).
    case say([MarkdownBlock])
}

/// Разметка ответа модели: Markdown → токены (порт `lib/markdown.js`).
public enum MarkdownParser {

    // MARK: - Инлайн

    private static let codeSpan = try! NSRegularExpression(pattern: #"`([^`]+)`"#)
    private static let placeholder = try! NSRegularExpression(pattern: #"\u0000([0-9]+)\u0000"#)
    // Классы `\w` — ASCII, как в JS эталона.
    private static let boldStar = try! NSRegularExpression(pattern: #"\*\*(.+?)\*\*"#)
    private static let boldUnderscore = try! NSRegularExpression(pattern: #"__(.+?)__"#)
    private static let italicStar = try! NSRegularExpression(pattern: #"(^|[^A-Za-z0-9_*])\*(?!\s)([^*]+?)\*(?![A-Za-z0-9_])"#)
    private static let italicUnderscore = try! NSRegularExpression(pattern: #"(^|[^A-Za-z0-9_])_(?!\s)([^_]+?)_(?![A-Za-z0-9_])"#)
    private static let link = try! NSRegularExpression(pattern: #"\[([^\]]+)\]\(([^)\s]+)\)"#)

    private struct Rule: @unchecked Sendable {
        let regex: NSRegularExpression
        let build: (NSTextCheckingResult, NSString) -> [MarkdownInline]
    }

    private static let rules: [Rule] = {
        let boldStarRule = Rule(regex: boldStar) { match, ns in
            [.bold(tokenizeRules(ns.substring(with: match.range(at: 1))))]
        }
        let boldUnderscoreRule = Rule(regex: boldUnderscore) { match, ns in
            [.bold(tokenizeRules(ns.substring(with: match.range(at: 1))))]
        }
        let italicStarRule = Rule(regex: italicStar) { match, ns in
            let prefix = ns.substring(with: match.range(at: 1))
            var tokens: [MarkdownInline] = prefix.isEmpty ? [] : [.text(prefix)]
            tokens.append(.italic(tokenizeRules(ns.substring(with: match.range(at: 2)))))
            return tokens
        }
        let italicUnderscoreRule = Rule(regex: italicUnderscore) { match, ns in
            let prefix = ns.substring(with: match.range(at: 1))
            var tokens: [MarkdownInline] = prefix.isEmpty ? [] : [.text(prefix)]
            tokens.append(.italic(tokenizeRules(ns.substring(with: match.range(at: 2)))))
            return tokens
        }
        let linkRule = Rule(regex: link) { match, ns in
            let label = ns.substring(with: match.range(at: 1))
            let url = ns.substring(with: match.range(at: 2))
            return [.link(text: tokenizeRules(label), url: url)]
        }
        return [boldStarRule, boldUnderscoreRule, italicStarRule, italicUnderscoreRule, linkRule]
    }()

    /// Разобрать инлайн-разметку одной строки.
    public static func renderInline(_ text: String) -> [MarkdownInline] {
        var codes: [String] = []
        let withPlaceholders = replaceCodeSpans(text, into: &codes)
        let tokens = tokenizeRules(withPlaceholders)
        return mergedText(restoreCode(tokens, codes: codes))
    }

    /// Склеить соседние `.text` (курсивные правила выделяют префиксный символ в отдельный токен).
    private static func mergedText(_ tokens: [MarkdownInline]) -> [MarkdownInline] {
        var result: [MarkdownInline] = []
        for token in tokens {
            switch token {
            case .text(let value):
                if let last = result.last, case .text(let previous) = last {
                    result[result.count - 1] = .text(previous + value)
                } else {
                    result.append(.text(value))
                }
            case .bold(let inner):
                result.append(.bold(mergedText(inner)))
            case .italic(let inner):
                result.append(.italic(mergedText(inner)))
            case .link(let text, let url):
                result.append(.link(text: mergedText(text), url: url))
            case .code:
                result.append(token)
            }
        }
        return result
    }

    /// Безопасная схема ссылки для `NSWorkspace.open` (http/https/mailto).
    public static func safeLinkURL(_ raw: String) -> URL? {
        guard let url = URL(string: raw.trimmed), let scheme = url.scheme?.lowercased() else { return nil }
        guard ["http", "https", "mailto"].contains(scheme) else { return nil }
        return url
    }

    private static func replaceCodeSpans(_ text: String, into codes: inout [String]) -> String {
        let ns = text as NSString
        let matches = codeSpan.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }
        var result = ""
        var cursor = 0
        for match in matches {
            result += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            codes.append(ns.substring(with: match.range(at: 1)))
            result += "\u{0}\(codes.count - 1)\u{0}"
            cursor = match.range.location + match.range.length
        }
        result += ns.substring(from: cursor)
        return result
    }

    private static func tokenizeRules(_ text: String) -> [MarkdownInline] {
        guard !text.isEmpty else { return [] }
        let ns = text as NSString
        let length = ns.length
        var tokens: [MarkdownInline] = []
        var cursor = 0

        while cursor < length {
            var best: (range: NSRange, tokens: [MarkdownInline])?
            let searchRange = NSRange(location: cursor, length: length - cursor)
            for rule in rules {
                guard let match = rule.regex.firstMatch(in: text, options: [], range: searchRange) else { continue }
                if let current = best {
                    if match.range.location < current.range.location {
                        best = (match.range, rule.build(match, ns))
                    }
                } else {
                    best = (match.range, rule.build(match, ns))
                }
            }
            guard let best else { break }
            if best.range.location > cursor {
                tokens.append(.text(ns.substring(with: NSRange(location: cursor, length: best.range.location - cursor))))
            }
            tokens.append(contentsOf: best.tokens)
            cursor = best.range.location + best.range.length
        }
        if cursor < length {
            tokens.append(.text(ns.substring(with: NSRange(location: cursor, length: length - cursor))))
        }
        return tokens
    }

    private static func restoreCode(_ tokens: [MarkdownInline], codes: [String]) -> [MarkdownInline] {
        var result: [MarkdownInline] = []
        for token in tokens {
            switch token {
            case .text(let value):
                result.append(contentsOf: splitPlaceholders(value, codes: codes))
            case .bold(let inner):
                result.append(.bold(restoreCode(inner, codes: codes)))
            case .italic(let inner):
                result.append(.italic(restoreCode(inner, codes: codes)))
            case .link(let text, let url):
                result.append(.link(text: restoreCode(text, codes: codes), url: url))
            case .code:
                result.append(token)
            }
        }
        return result
    }

    private static func splitPlaceholders(_ text: String, codes: [String]) -> [MarkdownInline] {
        guard text.contains("\u{0}") else { return text.isEmpty ? [] : [.text(text)] }
        let ns = text as NSString
        let matches = placeholder.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return [.text(text)] }
        var result: [MarkdownInline] = []
        var cursor = 0
        for match in matches {
            if match.range.location > cursor {
                result.append(.text(ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))))
            }
            if let index = Int(ns.substring(with: match.range(at: 1))), index < codes.count {
                result.append(.code(codes[index]))
            }
            cursor = match.range.location + match.range.length
        }
        if cursor < ns.length {
            result.append(.text(ns.substring(from: cursor)))
        }
        return result
    }

    // MARK: - Блоки

    private static let fenceSplit = try! NSRegularExpression(pattern: "^\\s*```", options: [.anchorsMatchLines])
    private static let fenceHead = try! NSRegularExpression(pattern: #"^[ \t]*([A-Za-z0-9_+#.-]*)[^\n]*\n?"#)
    private static let listItem = try! NSRegularExpression(pattern: #"^(\s*)([-*+•]|[0-9]{1,3}[.)])\s+(.*)$"#)
    private static let heading = try! NSRegularExpression(pattern: #"^\s{0,3}(#{1,6})\s+(.*?)\s*#*$"#)
    private static let divider = try! NSRegularExpression(pattern: #"^\s{0,3}([-*_])(\s*\1){2,}$"#)
    private static let quote = try! NSRegularExpression(pattern: #"^\s*>\s?(.*)$"#)
    private static let sectionLabel = try! NSRegularExpression(pattern: #"^\*\*([^*]{1,40})\*\*:?$"#)
    private static let indentedLine = try! NSRegularExpression(pattern: #"^\s+\S"#)

    private static let sayLabel = try! NSRegularExpression(
        pattern: "^say it|^sample answer|^answer$",
        options: [.caseInsensitive]
    )

    /// Разобрать Markdown в блоки (фенс-код выносится в `.code`).
    public static func parse(_ markdown: String) -> [MarkdownBlock] {
        let ns = markdown as NSString
        let matches = fenceSplit.matches(in: markdown, options: [], range: NSRange(location: 0, length: ns.length))
        var parts: [String] = []
        var cursor = 0
        for match in matches {
            parts.append(ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor)))
            cursor = match.range.location + match.range.length
        }
        parts.append(ns.substring(from: cursor))

        var blocks: [MarkdownBlock] = []
        for (index, part) in parts.enumerated() {
            if index % 2 == 0 {
                blocks.append(contentsOf: renderBlocks(part))
            } else {
                let (language, code) = splitFenceHead(part)
                blocks.append(.code(language: language, code: code))
            }
        }
        return blocks
    }

    private static func splitFenceHead(_ part: String) -> (language: String, code: String) {
        let ns = part as NSString
        guard let match = fenceHead.firstMatch(in: part, options: [], range: NSRange(location: 0, length: ns.length)) else {
            var code = part
            if code.hasSuffix("\n") { code.removeLast() }
            return ("", code)
        }
        let language = ns.substring(with: match.range(at: 1))
        var code = ns.substring(from: match.range.location + match.range.length)
        if code.hasSuffix("\n") { code.removeLast() }
        return (language, code)
    }

    private struct ListBuilder {
        var ordered: Bool
        var start: Int
        var indent: Int
        var items: [MarkdownListItem]
    }

    private static func renderBlocks(_ text: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var say: [MarkdownBlock]?
        var para: [String] = []
        var lists: [ListBuilder] = []

        func emitTop(_ block: MarkdownBlock) {
            if say != nil {
                say!.append(block)
            } else {
                blocks.append(block)
            }
        }

        func closeSay() {
            if let sayBlocks = say {
                blocks.append(.say(sayBlocks))
                say = nil
            }
        }

        func closeList() {
            guard let top = lists.popLast() else { return }
            let block = MarkdownBlock.list(ordered: top.ordered, start: top.start, items: top.items)
            if !lists.isEmpty {
                let parent = lists.count - 1
                lists[parent].items[lists[parent].items.count - 1].children.append(block)
            } else {
                emitTop(block)
            }
        }

        func closeLists() {
            while !lists.isEmpty { closeList() }
        }

        func flushPara() {
            while let first = para.first, let title = sectionLabelTitle(first) {
                closeSay()
                emitTop(.section(renderInline(title)))
                if isSayLabel(title) {
                    say = []
                }
                para.removeFirst()
            }
            if !para.isEmpty {
                emitTop(.paragraph(para.map { renderInline($0) }))
                para = []
            }
        }

        for raw in text.components(separatedBy: "\n") {
            let line = trimTrailingWhitespace(raw)
            if line.trimmed.isEmpty {
                flushPara()
                continue
            }

            if let item = listItemMatch(line) {
                flushPara()
                while let top = lists.last, top.indent > item.indent || (top.indent == item.indent && top.ordered != item.ordered) {
                    closeList()
                }
                if lists.last?.indent == item.indent {
                    lists[lists.count - 1].items.append(MarkdownListItem(lines: [renderInline(item.rest)], children: []))
                } else {
                    lists.append(ListBuilder(
                        ordered: item.ordered,
                        start: item.start,
                        indent: item.indent,
                        items: [MarkdownListItem(lines: [renderInline(item.rest)], children: [])]
                    ))
                }
                continue
            }

            if !lists.isEmpty, indentedLine.firstMatch(in: line, options: [], range: NSRange(location: 0, length: (line as NSString).length)) != nil {
                let top = lists.count - 1
                let lastItem = lists[top].items.count - 1
                lists[top].items[lastItem].lines.append(renderInline(line.trimmed))
                continue
            }

            if let headingMatch = match(heading, line) {
                let level = (line as NSString).substring(with: headingMatch.range(at: 1)).count
                let title = (line as NSString).substring(with: headingMatch.range(at: 2))
                flushPara()
                closeLists()
                closeSay()
                emitTop(.heading(level: level, text: renderInline(title)))
                continue
            }

            if divider.firstMatch(in: line, options: [], range: NSRange(location: 0, length: (line as NSString).length)) != nil {
                flushPara()
                closeLists()
                emitTop(.divider)
                continue
            }

            if let quoteMatch = match(quote, line) {
                let content = (line as NSString).substring(with: quoteMatch.range(at: 1))
                flushPara()
                closeLists()
                emitTop(.quote(renderInline(content)))
                continue
            }

            closeLists()
            if !para.isEmpty, sectionLabelTitle(line.trimmed) != nil {
                flushPara()
            }
            para.append(line.trimmed)
        }

        flushPara()
        closeLists()
        closeSay()
        return blocks
    }

    // MARK: - Вспомогательное

    private static func trimTrailingWhitespace(_ line: String) -> String {
        var result = line
        while let last = result.last, last.isWhitespace {
            result.removeLast()
        }
        return result
    }

    private static func match(_ regex: NSRegularExpression, _ line: String) -> NSTextCheckingResult? {
        let ns = line as NSString
        return regex.firstMatch(in: line, options: [], range: NSRange(location: 0, length: ns.length))
    }

    private static func sectionLabelTitle(_ line: String) -> String? {
        guard let match = match(sectionLabel, line) else { return nil }
        return (line as NSString).substring(with: match.range(at: 1))
    }

    private static func isSayLabel(_ title: String) -> Bool {
        let trimmed = title.trimmed
        return sayLabel.firstMatch(in: trimmed, options: [], range: NSRange(location: 0, length: (trimmed as NSString).length)) != nil
    }

    private struct ListItemMatch {
        var indent: Int
        var ordered: Bool
        var start: Int
        var rest: String
    }

    private static func listItemMatch(_ line: String) -> ListItemMatch? {
        guard let match = match(listItem, line) else { return nil }
        let ns = line as NSString
        let rawIndent = ns.substring(with: match.range(at: 1))
        let indent = rawIndent.replacingOccurrences(of: "\t", with: "    ").count
        let marker = ns.substring(with: match.range(at: 2))
        let ordered = marker.contains(where: \.isNumber)
        let start = ordered ? (Int(marker.prefix(while: \.isNumber)) ?? 1) : 1
        let rest = ns.substring(with: match.range(at: 3))
        return ListItemMatch(indent: indent, ordered: ordered, start: start, rest: rest)
    }
}
