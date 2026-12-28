import AppKit
import ChikiBamCore

/// Окно вопросов интервьюера (эталон: `#questions-modal`): заголовок с числом,
/// «Copy», крестик, нумерованный список или пустое состояние.
@MainActor
final class QuestionsSheetView: NSView {
    let titleLabel = NSTextField(labelWithString: QuestionsSheet.defaultTitle)
    let copyButton = PanelButton(title: "Copy", style: .small)
    let closeButton = PanelButton(title: "×", style: .small)
    let emptyLabel = NSTextField(labelWithString: QuestionsSheet.emptyMessage)
    let scrollView = SmoothScrollView()
    let listView: NSTextView

    /// Закрыть (× / Esc / клик по затемнению).
    var onClose: (() -> Void)?
    /// «Copy»: аргумент — список вопросов для буфера обмена.
    var onCopy: (([String]) -> Void)?

    let card = FlippedView()
    private(set) var questions: [String] = []

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    static let backdropInset: CGFloat = 16
    static let cardWidthShare: CGFloat = 0.84
    static let cardHeightShare: CGFloat = 0.72
    static let cardPadding: CGFloat = 12
    static let headHeight: CGFloat = 26
    static let sectionGap: CGFloat = 8

    override init(frame frameRect: NSRect) {
        listView = NSTextView(usingTextLayoutManager: true)
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - API

    /// Показать список вопросов (эталон: `openQuestions`).
    func open(questions: [String]) {
        self.questions = questions
        titleLabel.stringValue = QuestionsSheet.title(count: questions.count)
        copyButton.isEnabled = !questions.isEmpty
        emptyLabel.isHidden = !questions.isEmpty
        listView.textStorage?.setAttributedString(render(questions: questions))
        scrollView.isHidden = questions.isEmpty
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
        needsLayout = true
    }

    // Для проверок `--sheet-test`.
    var displayedTitle: String { titleLabel.stringValue }
    var displayedList: String { listView.string }
    var isCopyEnabled: Bool { copyButton.isEnabled }
    var isEmptyMessageVisible: Bool { !emptyLabel.isHidden }
    var displayedQuestions: [String] { questions }

    func applyTheme() {
        card.layer?.backgroundColor = PanelTheme.background.cgColor
        card.layer?.borderColor = PanelTheme.line2.cgColor
        titleLabel.textColor = PanelTheme.text
        emptyLabel.textColor = PanelTheme.muted
        copyButton.applyTheme()
        closeButton.applyTheme()
        listView.textStorage?.setAttributedString(render(questions: questions))
        needsDisplay = true
    }

    // MARK: - Разметка

    private func configure() {
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0, alpha: 0.45).cgColor

        card.wantsLayer = true
        card.layer?.cornerRadius = 12
        card.layer?.backgroundColor = PanelTheme.background.cgColor
        card.layer?.borderWidth = 1
        card.layer?.borderColor = PanelTheme.line2.cgColor
        addSubview(card)

        titleLabel.font = PanelTheme.sans(14, weight: .semibold)
        titleLabel.textColor = PanelTheme.text
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.cell?.usesSingleLineMode = true
        card.addSubview(titleLabel)

        copyButton.translatesAutoresizingMaskIntoConstraints = true
        copyButton.onClick = { [weak self] in
            guard let self, !self.questions.isEmpty else { return }
            self.onCopy?(self.questions)
        }
        card.addSubview(copyButton)

        closeButton.translatesAutoresizingMaskIntoConstraints = true
        closeButton.onClick = { [weak self] in self?.onClose?() }
        card.addSubview(closeButton)

        emptyLabel.font = PanelTheme.sans(13.5)
        emptyLabel.textColor = PanelTheme.muted
        emptyLabel.lineBreakMode = .byWordWrapping
        card.addSubview(emptyLabel)

        card.addSubview(scrollView)
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay

        listView.autoresizingMask = [.width]
        listView.isEditable = false
        listView.isSelectable = true
        listView.isRichText = true
        listView.drawsBackground = false
        listView.backgroundColor = .clear
        listView.textContainerInset = NSSize(width: 8, height: 4)
        listView.isAutomaticQuoteSubstitutionEnabled = false
        listView.isAutomaticDataDetectionEnabled = false
        listView.isAutomaticLinkDetectionEnabled = false
        listView.isAutomaticTextReplacementEnabled = false
        listView.isAutomaticSpellingCorrectionEnabled = false
        listView.usesFontPanel = false
        listView.usesFindBar = false
        listView.isIncrementalSearchingEnabled = false
        listView.allowsUndo = false
        listView.isVerticallyResizable = true
        listView.isHorizontallyResizable = false
        listView.minSize = NSSize(width: 0, height: 0)
        listView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        listView.textContainer?.lineFragmentPadding = 0
        listView.textContainer?.widthTracksTextView = true
        listView.textContainer?.heightTracksTextView = false
        listView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        scrollView.documentView = listView
        scrollView.isHidden = true
    }

    /// Нумерованный список `1. …` (эталон: `<ol class="questions-list">`):
    /// 13.5 px, межстрочный 1.45, отступ 8 между пунктами, номер висит слева.
    private func render(questions: [String]) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let font = PanelTheme.sans(13.5)
        for (index, question) in questions.enumerated() {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineHeightMultiple = 1.45
            paragraph.paragraphSpacing = 8
            paragraph.firstLineHeadIndent = 0
            paragraph.headIndent = 22
            paragraph.tabStops = [NSTextTab(textAlignment: .left, location: 22)]
            let text = "\(index + 1).\t\(question)" + (index < questions.count - 1 ? "\n" : "")
            result.append(NSAttributedString(
                string: text,
                attributes: [
                    .font: font,
                    .foregroundColor: PanelTheme.text,
                    .paragraphStyle: paragraph,
                ]
            ))
        }
        return result
    }

    // MARK: - Мышь и клавиши

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if !card.frame.contains(point) {
            onClose?()
        } else {
            super.mouseDown(with: event)
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onClose?()
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onClose?()
    }

    // MARK: - Раскладка

    override func layout() {
        super.layout()
        let bounds = self.bounds
        let maxWidth = max(0, bounds.width - Self.backdropInset * 2)
        let maxHeight = max(0, bounds.height - Self.backdropInset * 2)
        let cardWidth = min(maxWidth, (bounds.width * Self.cardWidthShare).rounded())
        let cardHeight = min(maxHeight, (bounds.height * Self.cardHeightShare).rounded())
        card.frame = NSRect(
            x: ((bounds.width - cardWidth) / 2).rounded(),
            y: ((bounds.height - cardHeight) / 2).rounded(),
            width: cardWidth,
            height: cardHeight
        )
        layoutCard()
    }

    private func layoutCard() {
        let width = card.bounds.width
        let height = card.bounds.height
        let pad = Self.cardPadding
        let gap = Self.sectionGap

        let closeSize = closeButton.intrinsicContentSize
        let copySize = copyButton.intrinsicContentSize
        let headY = pad
        closeButton.frame = NSRect(
            x: width - pad - closeSize.width,
            y: headY + ((Self.headHeight - closeSize.height) / 2).rounded(),
            width: closeSize.width,
            height: closeSize.height
        )
        copyButton.frame = NSRect(
            x: closeButton.frame.minX - gap - copySize.width,
            y: headY + ((Self.headHeight - copySize.height) / 2).rounded(),
            width: copySize.width,
            height: copySize.height
        )
        let titleWidth = max(0, copyButton.frame.minX - gap - pad)
        let titleHeight = ceil(titleLabel.attributedStringValue.size().height)
        titleLabel.frame = NSRect(
            x: pad,
            y: headY + ((Self.headHeight - titleHeight) / 2).rounded(),
            width: titleWidth,
            height: titleHeight
        )

        let bodyY = pad + Self.headHeight + gap
        let bodyRect = NSRect(x: pad, y: bodyY, width: max(0, width - pad * 2), height: max(0, height - pad - bodyY))
        scrollView.frame = bodyRect

        let emptyText = NSAttributedString(
            string: emptyLabel.stringValue,
            attributes: [.font: emptyLabel.font ?? PanelTheme.sans(13.5)]
        )
        emptyLabel.frame = NSRect(
            x: pad,
            y: bodyY,
            width: bodyRect.width,
            height: ceil(emptyText.size().height)
        )

        let clipSize = scrollView.contentSize
        if clipSize.width > 0 {
            listView.frame = NSRect(
                x: 0,
                y: 0,
                width: clipSize.width,
                height: max(listView.frame.height, clipSize.height)
            )
        }
    }
}
