import AppKit
import ChikiBamCore

/// Окно контекста чата (эталон: `#context-modal`): затемнение на всю панель,
/// карточка 84 % × 80 % с заголовком, переключателем Write/Preview, полем
/// в моно-шрифте, заметкой со счётчиком и кнопками Cancel/Save.
@MainActor
final class ContextSheetView: SheetCardView, NSTextViewDelegate {
    let writeButton = PanelButton(title: "Write", style: .seg)
    let previewButton = PanelButton(title: "Preview", style: .seg)
    let noteLabel = NSTextField(wrappingLabelWithString: ContextSheet.note)
    let countLabel = NSTextField(labelWithString: "0 / 16,000")
    let cancelButton = PanelButton(title: "Cancel", style: .ctl)
    let saveButton = PanelButton(title: "Save", style: .primary)

    /// «Cancel» / «×» / Esc / клик по затемнению (имя — как в эталоне).
    var onCancel: (() -> Void)? {
        get { onClose }
        set { onClose = newValue }
    }
    /// «Save»: аргумент — уже очищенный и обрезанный по лимиту текст.
    var onSave: ((String) -> Void)?

    private let switchBox = FlippedView()
    private let editorBox = NSView()
    let editorScroll = SmoothScrollView()
    let editor = NSTextView()
    let previewScroll = SmoothScrollView()
    let preview: NSTextView

    private(set) var pane: ContextPane = .write
    private var limit = AppSettings.defaultContextLimit
    private var counter = ContextCounter(text: "", limit: AppSettings.defaultContextLimit)

    override var cardHeightShare: CGFloat { 0.80 }
    override var headHeight: CGFloat { 28 }

    static let actionHeight: CGFloat = 32

    override init(frame frameRect: NSRect) {
        preview = TranscriptTextView.make(inset: NSSize(width: 2, height: 2))
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - API

    /// Открыть окно на чате: заголовок, текст (обрезан по лимиту), вкладка Write.
    func open(title: String, text: String, limit: Int) {
        self.limit = Endpoints.contextLimit(limit)
        titleLabel.stringValue = title
        editor.string = ContextSheet.clamped(text, limit: self.limit)
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        showPane(.write)
        refreshCounter()
        needsLayout = true
    }

    /// Текущий текст поля (без обрезки пробелов).
    var text: String { editor.string }

    /// Что уйдёт при Save (trim + лимит).
    var savedText: String { ContextSheet.savedText(editor.string, limit: limit) }

    func setText(_ value: String) {
        editor.string = ContextSheet.clamped(value, limit: limit)
        refreshCounter()
        if pane == .preview { renderPreview() }
    }

    /// Переключить вкладку Write/Preview (эталон: `showContextPane`).
    func showPane(_ pane: ContextPane) {
        self.pane = pane
        editorScroll.isHidden = pane != .write
        editorBox.isHidden = pane != .write
        previewScroll.isHidden = pane != .preview
        writeButton.setOn(pane == .write)
        previewButton.setOn(pane == .preview)
        if pane == .preview {
            renderPreview()
        } else {
            window?.makeFirstResponder(editor)
        }
    }

    // Для проверок `--sheet-test`.
    var displayedTitle: String { titleLabel.stringValue }
    var displayedCounter: String { countLabel.stringValue }
    var isCounterLong: Bool { counter.isLong }
    var displayedPreview: String { preview.string }
    var displayedLimit: Int { limit }

    func applyTheme() {
        applySheetTheme()
        switchBox.layer?.backgroundColor = PanelTheme.surface2.cgColor
        editorBox.layer?.backgroundColor = PanelTheme.sunken.cgColor
        editorBox.layer?.borderColor = PanelTheme.line.cgColor
        noteLabel.textColor = PanelTheme.muted
        refreshCounterColor()
        editor.font = PanelTheme.mono(13, weight: .regular)
        editor.textColor = PanelTheme.codeFg
        editor.insertionPointColor = PanelTheme.text
        editor.drawsBackground = false
        preview.backgroundColor = .clear
        for button in [writeButton, previewButton, cancelButton, saveButton] {
            button.applyTheme()
        }
        if pane == .preview { renderPreview() }
        needsDisplay = true
    }

    // MARK: - Разметка

    private func configure() {
        switchBox.wantsLayer = true
        switchBox.layer?.cornerRadius = 8
        switchBox.layer?.backgroundColor = PanelTheme.surface2.cgColor
        card.addSubview(switchBox)

        for button in [writeButton, previewButton] {
            button.translatesAutoresizingMaskIntoConstraints = true
            switchBox.addSubview(button)
        }
        writeButton.setOn(true)
        writeButton.onClick = { [weak self] in self?.showPane(.write) }
        previewButton.onClick = { [weak self] in self?.showPane(.preview) }

        editorBox.wantsLayer = true
        editorBox.layer?.cornerRadius = 8
        editorBox.layer?.backgroundColor = PanelTheme.sunken.cgColor
        editorBox.layer?.borderWidth = 1
        editorBox.layer?.borderColor = PanelTheme.line.cgColor
        card.addSubview(editorBox)

        configureEditor()
        configurePreview()

        noteLabel.font = PanelTheme.sans(11.5)
        noteLabel.textColor = PanelTheme.muted
        card.addSubview(noteLabel)

        countLabel.font = PanelTheme.sans(11.5)
        countLabel.textColor = PanelTheme.text2
        countLabel.alignment = .right
        card.addSubview(countLabel)

        cancelButton.translatesAutoresizingMaskIntoConstraints = true
        cancelButton.onClick = { [weak self] in self?.onCancel?() }
        card.addSubview(cancelButton)

        saveButton.translatesAutoresizingMaskIntoConstraints = true
        saveButton.onClick = { [weak self] in
            guard let self else { return }
            self.onSave?(ContextSheet.savedText(self.editor.string, limit: self.limit))
        }
        card.addSubview(saveButton)
    }

    private func configureEditor() {
        editorBox.addSubview(editorScroll)
        editorScroll.drawsBackground = false
        editorScroll.borderType = .noBorder
        editorScroll.hasVerticalScroller = true
        editorScroll.hasHorizontalScroller = true
        editorScroll.autohidesScrollers = true
        editorScroll.scrollerStyle = .overlay

        editor.isRichText = false
        editor.drawsBackground = false
        editor.backgroundColor = .clear
        editor.font = PanelTheme.mono(13, weight: .regular)
        editor.textColor = PanelTheme.codeFg
        editor.insertionPointColor = PanelTheme.text
        editor.isEditable = true
        editor.isSelectable = true
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.isGrammarCheckingEnabled = false
        editor.usesFontPanel = false
        editor.usesFindBar = false
        editor.isIncrementalSearchingEnabled = false
        editor.textContainerInset = NSSize(width: 12, height: 7)
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainer?.widthTracksTextView = false
        editor.textContainer?.containerSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        editor.isHorizontallyResizable = true
        editor.isVerticallyResizable = true
        editor.minSize = NSSize(width: 0, height: 0)
        editor.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        editor.autoresizingMask = []
        editor.delegate = self
        editor.frame = NSRect(x: 0, y: 0, width: 100, height: 0)
        editorScroll.documentView = editor
    }

    private func configurePreview() {
        card.addSubview(previewScroll)
        previewScroll.drawsBackground = false
        previewScroll.borderType = .noBorder
        previewScroll.hasVerticalScroller = true
        previewScroll.hasHorizontalScroller = false
        previewScroll.autohidesScrollers = true
        previewScroll.scrollerStyle = .overlay

        previewScroll.documentView = preview
        previewScroll.isHidden = true
    }

    // MARK: - Счётчик и Preview

    private func refreshCounter() {
        counter = ContextSheet.counter(text: editor.string, limit: limit)
        countLabel.stringValue = counter.label
        refreshCounterColor()
        needsLayout = true
    }

    private func refreshCounterColor() {
        // Счётчик длинного контекста (> 4000) — янтарный (эталон: `.context-count.long`).
        let color: NSColor
        if counter.isLong {
            color = PanelTheme.amber
        } else {
            color = PanelTheme.text2
        }
        countLabel.textColor = color
    }

    private func renderPreview() {
        let text = editor.string.trimmed
        if text.isEmpty {
            preview.textStorage?.setAttributedString(NSAttributedString(
                string: ContextSheet.emptyPreview,
                attributes: [
                    .font: PanelTheme.sans(13),
                    .foregroundColor: PanelTheme.muted,
                ]
            ))
        } else {
            let styler = MarkdownStyler(style: MarkdownStyle(fontSize: 13))
            preview.textStorage?.setAttributedString(styler.solutionMarkdown(text))
        }
        previewScroll.contentView.scroll(to: .zero)
        previewScroll.reflectScrolledClipView(previewScroll.contentView)
    }

    // MARK: - Ввод: Tab/Shift-Tab, Esc, лимит

    func textDidChange(_ notification: Notification) {
        refreshCounter()
    }

    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard textView === editor else { return false }
        if commandSelector == #selector(NSResponder.insertTab(_:)) {
            indentSelection(shift: false)
            return true
        }
        if commandSelector == #selector(NSResponder.insertBacktab(_:)) {
            indentSelection(shift: true)
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            onCancel?()
            return true
        }
        return false
    }

    func textView(
        _ textView: NSTextView,
        shouldChangeTextIn affectedCharRange: NSRange,
        replacementString: String?
    ) -> Bool {
        guard textView === editor, let replacement = replacementString else { return true }
        return ContextSheet.canReplace(
            currentLength: textView.string.utf16.count,
            rangeLength: affectedCharRange.length,
            replacementLength: replacement.utf16.count,
            limit: limit
        )
    }

    /// Сдвиг выделенных строк (эталон: `indentContext`).
    private func indentSelection(shift: Bool) {
        let source = editor.string as NSString
        let selection = editor.selectedRange()

        if !shift, selection.length == 0 {
            // Одиночный Tab — два пробела в позицию курсора.
            let indent = ContextSheet.indentStep
            guard ContextSheet.canReplace(
                currentLength: source.length,
                rangeLength: 0,
                replacementLength: indent.utf16.count,
                limit: limit
            ) else { return }
            editor.insertText(indent, replacementRange: selection)
            return
        }

        let lineStart = source.lineRange(for: NSRange(location: selection.location, length: 0)).location
        let lineEndRange = source.lineRange(for: NSRange(location: selection.location + selection.length, length: 0))
        let lineEnd = lineEndRange.location + lineEndRange.length
        // Не захватываем перевод строки в конце блока (как `indexOf('\n', end)` эталона).
        let blockRange = NSRange(location: lineStart, length: max(0, lineEnd - lineStart))
        var blockEnd = blockRange.location + blockRange.length
        if blockEnd > blockRange.location, source.character(at: blockEnd - 1) == 10 {
            blockEnd -= 1
        }
        let block = source.substring(with: NSRange(location: lineStart, length: max(0, blockEnd - lineStart)))
        let next = ContextSheet.indenting(block, shift: shift)
        let replacementRange = NSRange(location: lineStart, length: max(0, blockEnd - lineStart))

        let delta = next.utf16.count - replacementRange.length
        guard ContextSheet.canReplace(
            currentLength: source.length,
            rangeLength: replacementRange.length,
            replacementLength: next.utf16.count,
            limit: limit
        ) else { return }

        editor.insertText(next, replacementRange: replacementRange)
        let newLength = max(0, blockEnd - lineStart + delta)
        editor.setSelectedRange(NSRange(location: lineStart, length: newLength))
        refreshCounter()
    }

    // MARK: - Раскладка

    override func layoutCard() {
        let width = card.bounds.width
        let height = card.bounds.height
        let pad = Self.cardPadding
        let gap = Self.sectionGap

        // Шапка: заголовок | Write/Preview | ×
        let writeSize = writeButton.intrinsicContentSize
        let previewSize = previewButton.intrinsicContentSize
        let switchWidth = writeSize.width + 2 + previewSize.width + 4
        let switchHeight = writeSize.height + 4
        layoutHead(
            trailingControl: switchBox,
            trailingSize: NSSize(width: switchWidth, height: switchHeight)
        )
        writeButton.frame = NSRect(x: 2, y: 2, width: writeSize.width, height: writeSize.height)
        previewButton.frame = NSRect(
            x: writeButton.frame.maxX + 2,
            y: 2,
            width: previewSize.width,
            height: previewSize.height
        )

        // Низ: кнопки, над ними — заметка и счётчик.
        let saveSize = saveButton.intrinsicContentSize
        let cancelSize = cancelButton.intrinsicContentSize
        let actionsY = height - pad - Self.actionHeight
        saveButton.frame = NSRect(
            x: width - pad - saveSize.width,
            y: actionsY + ((Self.actionHeight - saveSize.height) / 2).rounded(),
            width: saveSize.width,
            height: saveSize.height
        )
        cancelButton.frame = NSRect(
            x: saveButton.frame.minX - 6 - cancelSize.width,
            y: actionsY + ((Self.actionHeight - cancelSize.height) / 2).rounded(),
            width: cancelSize.width,
            height: cancelSize.height
        )

        let countWidth = max(60, ceil(countLabel.attributedStringValue.size().width) + 2)
        let countHeight = ceil(countLabel.attributedStringValue.size().height)
        let noteWidth = max(0, width - pad * 2 - countWidth - 10)
        let noteHeight = Self.textHeight(noteLabel.attributedStringValue, width: noteWidth)
        let metaHeight = max(noteHeight, countHeight)
        let metaY = actionsY - gap - metaHeight
        countLabel.frame = NSRect(
            x: width - pad - countWidth,
            y: metaY + (metaHeight - countHeight),
            width: countWidth,
            height: countHeight
        )
        noteLabel.frame = NSRect(x: pad, y: metaY, width: noteWidth, height: noteHeight)

        // Тело: редактор или предпросмотр.
        let bodyY = pad + headHeight + gap
        let bodyHeight = max(0, metaY - gap - bodyY)
        let bodyRect = NSRect(x: pad, y: bodyY, width: max(0, width - pad * 2), height: bodyHeight)
        editorBox.frame = bodyRect
        previewScroll.frame = bodyRect

        let editorFrame = NSRect(x: 0, y: 0, width: editorBox.bounds.width, height: editorBox.bounds.height)
        editorScroll.frame = editorFrame
        let clipSize = editorScroll.contentSize
        if editor.frame.width < clipSize.width || editor.frame.height < clipSize.height {
            let width = max(clipSize.width, editor.frame.width)
            let height = max(clipSize.height, editor.frame.height)
            editor.frame = NSRect(x: 0, y: 0, width: width, height: height)
        }
        previewScroll.documentView?.frame = NSRect(
            x: 0,
            y: 0,
            width: previewScroll.contentSize.width,
            height: max(preview.frame.height, previewScroll.contentSize.height)
        )
    }

    private static func textHeight(_ text: NSAttributedString, width: CGFloat) -> CGFloat {
        guard width > 1, text.length > 0 else { return 0 }
        let rect = text.boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        return ceil(rect.height)
    }
}
