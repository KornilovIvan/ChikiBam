import AppKit
import ChikiBamCore

/// Параметры оформления транскрипта: размер текста (`--fs`, 10…26 из
/// `settings.json`) и цвета текущей темы `PanelTheme`.
struct MarkdownStyle: Equatable {
    var fontSize: CGFloat = CGFloat(SettingsForm.defaultFontSize)

    /// Текущий стиль: размер шрифта и тема из настроек.
    @MainActor static var transcript: MarkdownStyle { MarkdownStyle(fontSize: PanelTheme.fontSize) }
}

/// Сборка `NSAttributedString` из блоков транскрипта: Markdown (`MarkdownParser`,
/// шаг 19) → атрибуты эталонного `styles.css`, код — по токенам `CodeTokenizer`.
@MainActor
struct MarkdownStyler {
    var style: MarkdownStyle = .transcript

    // MARK: - Блок

    /// Отрисовка одного блока; всегда заканчивается переводом строки.
    func attributed(for block: ConversationBlock) -> NSAttributedString {
        switch block {
        case .user(let text, _):
            return userMessage(text: text, suffix: nil)
        case .skipped(let text, let reason):
            return userMessage(
                text: text,
                suffix: Suffix(note: reason, chip: block.answerAction.map { ("Answer", $0) })
            )
        case .held(let text):
            return userMessage(text: text, suffix: Suffix(note: "Waiting for the rest…", chip: nil))
        case .bot:
            return botMessage(block)
        case .error(let text, _):
            return errorMessage(
                text: text,
                suffix: block.answerAction.map { Suffix(note: "Couldn't finish this answer", chip: ("Answer", $0)) }
            )
        case .status(let text):
            return statusLine(text: text)
        }
    }

    // MARK: - Сообщения

    private struct Suffix {
        var note: String
        var chip: (title: String, action: ConversationAction)?
    }

    /// Вопрос (`Q:`) в пузыре: фон, отступы и (`skipped`/`held`) пометка с чипом.
    private func userMessage(text: String, suffix: Suffix?) -> NSMutableAttributedString {
        let size = style.fontSize * 0.88
        let out = NSMutableAttributedString()
        let paragraph = self.paragraph(before: 12, after: 0, head: 10, tail: -10, lineHeight: 1.45)
        let markFont = PanelTheme.sans(size * 1.15, weight: .bold)
        let bodyFont = PanelTheme.sans(size)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: bodyFont,
            .foregroundColor: PanelTheme.text,
            .backgroundColor: PanelTheme.surface2,
            .paragraphStyle: paragraph,
        ]

        out.append(NSAttributedString(string: "Q: ", attributes: attributes.merged([.font: markFont])))
        // Пузырь: фон на весь текст (переводы строк сохраняются, как `white-space: pre-wrap`).
        out.append(NSAttributedString(string: text, attributes: attributes))

        if let suffix {
            out.append(NSAttributedString(string: "  " + suffix.note, attributes: attributes.merged([
                .font: PanelTheme.sans(size * 0.85),
                .foregroundColor: PanelTheme.muted,
            ])))
            if let chip = suffix.chip {
                out.append(NSAttributedString(string: "  ", attributes: attributes))
                out.append(self.chip(chip.title, action: chip.action, paragraph: paragraph))
            }
        }
        out.append(NSAttributedString(string: "\n", attributes: attributes))
        return out
    }

    /// Ответ (`A:`): Markdown talk-части + чипы «Solution» / «Copy» / «Answer».
    private func botMessage(_ block: ConversationBlock) -> NSMutableAttributedString {
        guard case .bot(_, let raw, let state, _) = block else { return NSMutableAttributedString() }
        let size = style.fontSize * 1.02
        let out = NSMutableAttributedString()
        let parts = AnswerSplit.split(raw)
        var text = parts.say
        if text.isEmpty, !parts.solution.isEmpty { text = TranscriptModel.solutionPlaceholder }

        let markFont = PanelTheme.sans(style.fontSize * 1.15, weight: .bold)
        let body = renderMarkdown(text, size: size)

        if body.length == 0 {
            // Стрим ещё без текста: «A:  …» (в эталоне — три пульсирующие точки).
            let paragraph = self.paragraph(before: 12, after: 0, head: 0, lineHeight: 1.6)
            out.append(NSAttributedString(string: "A:  ", attributes: [
                .font: markFont,
                .foregroundColor: PanelTheme.text,
                .paragraphStyle: paragraph,
            ]))
            out.append(NSAttributedString(string: "…", attributes: [
                .font: PanelTheme.sans(size),
                .foregroundColor: PanelTheme.muted,
                .paragraphStyle: paragraph,
            ]))
            out.append(NSAttributedString(string: "\n", attributes: [
                .font: PanelTheme.sans(size),
                .foregroundColor: PanelTheme.text,
                .paragraphStyle: paragraph,
            ]))
        } else {
            // Первый абзац ответа получает отступ сверху как `.msg { margin-top: 12px }`.
            setFirstParagraphSpacingBefore(12, in: body)
            let firstStyle = (body.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
                ?? paragraph(before: 12, after: 0, head: 0, lineHeight: 1.6)
            out.append(NSAttributedString(string: "A:  ", attributes: [
                .font: markFont,
                .foregroundColor: PanelTheme.text,
                .paragraphStyle: firstStyle,
            ]))
            out.append(body)
        }

        // Нижняя строка: «Solution» (если есть решение), затем «Copy» или пометка обрыва + «Answer».
        let actions = NSMutableAttributedString()
        let actionParagraph = paragraph(before: 7, after: 0, head: 0, lineHeight: 1.3)
        let gap = NSAttributedString(string: "  ", attributes: [
            .font: PanelTheme.sans(style.fontSize * 0.85),
            .paragraphStyle: actionParagraph,
        ])
        if let solution = block.solutionAction {
            actions.append(chip("Solution", action: solution, paragraph: actionParagraph))
        }
        if let retry = block.retryAction {
            if actions.length > 0 { actions.append(gap) }
            actions.append(NSAttributedString(string: "Couldn't finish this answer", attributes: [
                .font: PanelTheme.sans(style.fontSize * 0.85),
                .foregroundColor: PanelTheme.muted,
                .paragraphStyle: actionParagraph,
            ]))
            actions.append(gap)
            actions.append(chip("Answer", action: retry, paragraph: actionParagraph))
        } else if state == .done, let copyText = block.copyText, !copyText.isEmpty {
            if actions.length > 0 { actions.append(gap) }
            actions.append(chip("Copy", action: .copy(text: copyText), paragraph: actionParagraph))
        }
        if actions.length > 0 {
            actions.append(NSAttributedString(string: "\n", attributes: [
                .font: PanelTheme.sans(11.5),
                .paragraphStyle: actionParagraph,
            ]))
            out.append(actions)
        }
        return out
    }

    /// Поставить `paragraphSpacingBefore` первому абзацу текста (панель решения — 0).
    func setFirstParagraphSpacingBefore(_ value: CGFloat, in text: NSMutableAttributedString) {
        guard text.length > 0 else { return }
        guard let style = text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle,
              let mutable = style.mutableCopy() as? NSMutableParagraphStyle else { return }
        mutable.paragraphSpacingBefore = value
        text.addAttribute(.paragraphStyle, value: mutable, range: firstParagraphRange(of: text))
    }

    /// Ошибка: карточка с красной полоской слева и (если есть вопрос) «Answer».
    private func errorMessage(text: String, suffix: Suffix?) -> NSMutableAttributedString {
        let size = style.fontSize * 0.9
        let out = NSMutableAttributedString()
        let paragraph = self.paragraph(before: 12, after: 0, head: 11, tail: -11, lineHeight: 1.5)
        let body: [NSAttributedString.Key: Any] = [
            .font: PanelTheme.sans(size),
            .foregroundColor: PanelTheme.dangerText,
            .backgroundColor: PanelTheme.dangerBackground,
            .paragraphStyle: paragraph,
        ]
        out.append(NSAttributedString(string: "▎", attributes: [
            .font: PanelTheme.sans(size),
            .foregroundColor: PanelTheme.danger,
            .paragraphStyle: paragraph,
        ]))
        out.append(NSAttributedString(string: " " + text, attributes: body))

        if let suffix {
            out.append(NSAttributedString(string: "\n", attributes: body))
            let actionParagraph = self.paragraph(before: 6, after: 0, head: 11, lineHeight: 1.3)
            out.append(NSAttributedString(string: suffix.note, attributes: [
                .font: PanelTheme.sans(style.fontSize * 0.85),
                .foregroundColor: PanelTheme.muted,
                .paragraphStyle: actionParagraph,
            ]))
            if let chip = suffix.chip {
                out.append(NSAttributedString(string: "  ", attributes: [
                    .font: PanelTheme.sans(style.fontSize * 0.85),
                    .paragraphStyle: actionParagraph,
                ]))
                out.append(self.chip(chip.title, action: chip.action, paragraph: actionParagraph))
            }
        }
        out.append(NSAttributedString(string: "\n", attributes: [
            .font: PanelTheme.sans(size),
            .paragraphStyle: paragraph,
        ]))
        return out
    }

    /// Служебный статус («Thinking…», «… retrying in 12s…»).
    private func statusLine(text: String) -> NSMutableAttributedString {
        let size = style.fontSize * 0.85
        let paragraph = self.paragraph(before: 8, after: 0, head: 0, lineHeight: 1.35)
        let out = NSMutableAttributedString()
        out.append(NSAttributedString(string: text, attributes: [
            .font: PanelTheme.sans(size),
            .foregroundColor: PanelTheme.text2,
            .paragraphStyle: paragraph,
            .obliqueness: 0.12,
        ]))
        out.append(NSAttributedString(string: "\n", attributes: [
            .font: PanelTheme.sans(size),
            .paragraphStyle: paragraph,
        ]))
        return out
    }

    /// Чип-ссылка (`chikibam://…`): маленькая «кнопка» без подчёркивания.
    private func chip(_ title: String, action: ConversationAction, paragraph: NSParagraphStyle) -> NSAttributedString {
        guard let url = ConversationLink.url(for: action) else { return NSAttributedString() }
        return NSAttributedString(string: " \(title) ", attributes: [
            .font: PanelTheme.sans(11.5, weight: .semibold),
            .foregroundColor: PanelTheme.text,
            .backgroundColor: PanelTheme.surface3,
            .link: url,
            .paragraphStyle: paragraph,
        ])
    }

    // MARK: - Markdown

    /// Markdown в атрибуты: абзацы, заголовки, списки, цитаты, разделители,
    /// секции (`**Say it**`) и блоки кода с подсветкой по токенам.
    func renderMarkdown(_ markdown: String, size: CGFloat) -> NSMutableAttributedString {
        let out = NSMutableAttributedString()
        guard !markdown.isEmpty else { return out }
        render(blocks: MarkdownParser.parse(markdown), size: size, indent: 0, out: out)
        return out
    }

    private func render(
        blocks: [MarkdownBlock],
        size: CGFloat,
        indent: CGFloat,
        out: NSMutableAttributedString
    ) {
        for block in blocks {
            switch block {
            case .paragraph(let lines):
                let paragraph = self.paragraph(before: 6, after: 0, head: indent, lineHeight: 1.6)
                if lines.isEmpty {
                    appendParagraphBreak(to: out, font: PanelTheme.sans(size), paragraph: paragraph)
                } else {
                    for (index, line) in lines.enumerated() {
                        if index > 0 {
                            out.append(NSAttributedString(string: "\n", attributes: [
                                .font: PanelTheme.sans(size),
                                .foregroundColor: PanelTheme.text,
                                .paragraphStyle: paragraph,
                            ]))
                        }
                        appendInline(
                            line,
                            to: out,
                            size: size,
                            color: PanelTheme.text,
                            weight: .regular,
                            italic: false,
                            paragraph: paragraph
                        )
                    }
                    appendParagraphBreak(to: out, font: PanelTheme.sans(size), paragraph: paragraph)
                }

            case .section(let nodes):
                let paragraph = self.paragraph(before: 14, after: 5, head: indent, lineHeight: 1.2)
                let label = nodes.plainText.uppercased()
                out.append(NSAttributedString(string: label + "\n", attributes: [
                    .font: PanelTheme.sans(size * 0.72, weight: .bold),
                    .foregroundColor: PanelTheme.text2,
                    .kern: size * 0.72 * 0.08,
                    .paragraphStyle: paragraph,
                ]))

            case .heading(let level, let text):
                let headingSize = level <= 2 ? size * 1.06 : size
                let paragraph = self.paragraph(before: 12, after: 4, head: indent, lineHeight: 1.3)
                appendInline(
                    text,
                    to: out,
                    size: headingSize,
                    color: PanelTheme.text,
                    weight: .bold,
                    italic: false,
                    paragraph: paragraph
                )
                appendParagraphBreak(to: out, font: PanelTheme.sans(headingSize, weight: .bold), paragraph: paragraph)

            case .list(let ordered, let start, let items):
                renderList(
                    ordered: ordered,
                    start: start,
                    items: items,
                    size: size,
                    indent: indent,
                    out: out,
                    isTopLevel: indent == 0
                )

            case .quote(let nodes):
                let paragraph = self.paragraph(before: 6, after: 0, head: indent + 13, tail: -6, lineHeight: 1.6)
                appendInline(
                    nodes,
                    to: out,
                    size: size,
                    color: PanelTheme.text2,
                    weight: .regular,
                    italic: false,
                    paragraph: paragraph
                )
                appendParagraphBreak(to: out, font: PanelTheme.sans(size), paragraph: paragraph)

            case .divider:
                let paragraph = self.paragraph(before: 10, after: 2, head: indent, lineHeight: 1.0)
                out.append(NSAttributedString(string: String(repeating: "─", count: 48) + "\n", attributes: [
                    .font: PanelTheme.sans(size * 0.8),
                    .foregroundColor: PanelTheme.line2,
                    .paragraphStyle: paragraph,
                ]))

            case .code(let language, let code):
                renderCode(language: language, code: code, size: size, indent: indent, out: out)

            case .say(let inner):
                // `**Say it**`: чуть крупнее и с другим межстрочным (1.65).
                render(blocks: inner, size: size * 1.04, indent: indent, out: out)
            }
        }
    }

    private func renderList(
        ordered: Bool,
        start: Int,
        items: [MarkdownListItem],
        size: CGFloat,
        indent: CGFloat,
        out: NSMutableAttributedString,
        isTopLevel: Bool
    ) {
        for (offset, item) in items.enumerated() {
            let paragraph = NSMutableParagraphStyle()
            paragraph.paragraphSpacingBefore = offset == 0 && isTopLevel ? 6 : 3
            paragraph.paragraphSpacing = 0
            paragraph.firstLineHeadIndent = indent + 8
            paragraph.headIndent = indent + 20
            paragraph.tailIndent = 0
            paragraph.lineHeightMultiple = 1.6
            paragraph.tabStops = [NSTextTab(textAlignment: .left, location: indent + 20)]
            paragraph.defaultTabInterval = 12

            let marker = ordered ? "\(start + offset)." : "•"
            out.append(NSAttributedString(string: marker, attributes: [
                .font: PanelTheme.sans(size),
                .foregroundColor: PanelTheme.accent,
                .paragraphStyle: paragraph,
            ]))
            out.append(NSAttributedString(string: "\t", attributes: [
                .font: PanelTheme.sans(size),
                .foregroundColor: PanelTheme.text,
                .paragraphStyle: paragraph,
            ]))
            if item.lines.isEmpty {
                out.append(NSAttributedString(string: "", attributes: [
                    .font: PanelTheme.sans(size),
                    .paragraphStyle: paragraph,
                ]))
            } else {
                for (index, line) in item.lines.enumerated() {
                    if index > 0 {
                        out.append(NSAttributedString(string: "\n", attributes: [
                            .font: PanelTheme.sans(size),
                            .foregroundColor: PanelTheme.text,
                            .paragraphStyle: paragraph,
                        ]))
                    }
                    appendInline(
                        line,
                        to: out,
                        size: size,
                        color: PanelTheme.text,
                        weight: .regular,
                        italic: false,
                        paragraph: paragraph
                    )
                }
            }
            appendParagraphBreak(to: out, font: PanelTheme.sans(size), paragraph: paragraph)

            if !item.children.isEmpty {
                render(blocks: item.children, size: size, indent: indent + 20, out: out)
            }
        }
    }

    private func renderCode(
        language: String,
        code: String,
        size: CGFloat,
        indent: CGFloat,
        out: NSMutableAttributedString
    ) {
        let codeSize = size * 0.82
        let codeFont = PanelTheme.mono(codeSize)
        // Каждая строка кода — отдельный абзац: отступы сверху/снизу только у первой/последней.
        func lineStyle(before: CGFloat, after: CGFloat) -> NSParagraphStyle {
            let paragraph = NSMutableParagraphStyle()
            paragraph.paragraphSpacingBefore = before
            paragraph.paragraphSpacing = after
            paragraph.firstLineHeadIndent = indent + 12
            paragraph.headIndent = indent + 12
            paragraph.tailIndent = -12
            paragraph.lineHeightMultiple = 1.55
            return paragraph
        }

        // Токены режутся по переводам строк, чтобы у каждой строки был свой абзац.
        var lines: [[(NSColor, String)]] = [[]]
        for token in CodeTokenizer.tokenize(code, language: language) {
            let text = token.text.replacingOccurrences(of: "\t", with: "    ")
            let tokenColor = color(for: token.kind)
            for (index, piece) in text.components(separatedBy: "\n").enumerated() {
                if index > 0 { lines.append([]) }
                if !piece.isEmpty { lines[lines.count - 1].append((tokenColor, piece)) }
            }
        }
        if lines.count > 1, let last = lines.last, last.isEmpty {
            lines.removeLast()
        }
        if lines.isEmpty { lines = [[]] }

        for (index, line) in lines.enumerated() {
            let paragraph = lineStyle(
                before: index == 0 ? 8 : 0,
                after: index == lines.count - 1 ? 6 : 0
            )
            for (color, piece) in line {
                out.append(NSAttributedString(string: piece, attributes: [
                    .font: codeFont,
                    .foregroundColor: color,
                    .backgroundColor: PanelTheme.codeBg,
                    .paragraphStyle: paragraph,
                ]))
            }
            out.append(NSAttributedString(string: "\n", attributes: [
                .font: codeFont,
                .foregroundColor: PanelTheme.codeFg,
                .backgroundColor: PanelTheme.codeBg,
                .paragraphStyle: paragraph,
            ]))
        }
    }

    private func color(for kind: CodeToken.Kind) -> NSColor {
        switch kind {
        case .plain, .fence: return PanelTheme.codeFg
        case .comment: return PanelTheme.synComment
        case .string: return PanelTheme.synString
        case .number: return PanelTheme.synNumber
        case .keyword: return PanelTheme.synKeyword
        case .function: return PanelTheme.synFunction
        }
    }

    // MARK: - Inline

    private func appendInline(
        _ nodes: [MarkdownInline],
        to out: NSMutableAttributedString,
        size: CGFloat,
        color: NSColor,
        weight: NSFont.Weight,
        italic: Bool,
        paragraph: NSParagraphStyle
    ) {
        for node in nodes {
            switch node {
            case .text(let value):
                var attributes: [NSAttributedString.Key: Any] = [
                    .font: PanelTheme.sans(size, weight: weight),
                    .foregroundColor: color,
                    .paragraphStyle: paragraph,
                ]
                if italic { attributes[.obliqueness] = 0.18 }
                out.append(NSAttributedString(string: value, attributes: attributes))

            case .code(let value):
                var attributes: [NSAttributedString.Key: Any] = [
                    .font: PanelTheme.mono(size * 0.84),
                    .foregroundColor: PanelTheme.codeFg,
                    .backgroundColor: PanelTheme.surface2,
                    .paragraphStyle: paragraph,
                ]
                if italic { attributes[.obliqueness] = 0.18 }
                out.append(NSAttributedString(string: value, attributes: attributes))

            case .bold(let inner):
                appendInline(
                    inner,
                    to: out,
                    size: size,
                    color: PanelTheme.text,
                    weight: .semibold,
                    italic: italic,
                    paragraph: paragraph
                )

            case .italic(let inner):
                appendInline(
                    inner,
                    to: out,
                    size: size,
                    color: PanelTheme.text2,
                    weight: weight,
                    italic: true,
                    paragraph: paragraph
                )

            case .link(let text, _):
                // Эталон рисует `[текст](url)` как `<u>` (не клиентскую ссылку).
                let start = out.length
                appendInline(
                    text,
                    to: out,
                    size: size,
                    color: color,
                    weight: weight,
                    italic: italic,
                    paragraph: paragraph
                )
                if out.length > start {
                    out.addAttributes([
                        .underlineStyle: NSUnderlineStyle.single.rawValue,
                        .underlineColor: PanelTheme.line2,
                    ], range: NSRange(location: start, length: out.length - start))
                }
            }
        }
    }

    // MARK: - Вспомогательное

    private func paragraph(
        before: CGFloat = 0,
        after: CGFloat = 0,
        head: CGFloat = 0,
        tail: CGFloat = 0,
        lineHeight: CGFloat? = nil
    ) -> NSMutableParagraphStyle {
        let paragraph = NSMutableParagraphStyle()
        paragraph.paragraphSpacingBefore = before
        paragraph.paragraphSpacing = after
        paragraph.firstLineHeadIndent = head
        paragraph.headIndent = head
        paragraph.tailIndent = tail
        if let lineHeight { paragraph.lineHeightMultiple = lineHeight }
        return paragraph
    }

    private func appendParagraphBreak(
        to out: NSMutableAttributedString,
        font: NSFont,
        paragraph: NSParagraphStyle,
        background: NSColor? = nil
    ) {
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: PanelTheme.text,
            .paragraphStyle: paragraph,
        ]
        if let background { attributes[.backgroundColor] = background }
        out.append(NSAttributedString(string: "\n", attributes: attributes))
    }

    private func firstParagraphRange(of text: NSAttributedString) -> NSRange {
        let string = text.string as NSString
        let newline = string.range(of: "\n")
        let end = newline.location == NSNotFound ? text.length : newline.location + newline.length
        return NSRange(location: 0, length: end)
    }

    /// Markdown для панели решения: первый абзац без верхнего отступа
    /// (`.artifact-body p:first-child { margin-top: 0 }`).
    func solutionMarkdown(_ markdown: String) -> NSMutableAttributedString {
        let rendered = renderMarkdown(markdown, size: style.fontSize)
        setFirstParagraphSpacingBefore(0, in: rendered)
        return rendered
    }
}

private extension Dictionary where Key == NSAttributedString.Key, Value == Any {
    /// Копия словаря атрибутов с переопределениями.
    func merged(_ overrides: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
        var copy = self
        for (key, value) in overrides {
            copy[key] = value
        }
        return copy
    }
}
