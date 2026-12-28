import AppKit
import ChikiBamCore

/// Панель решения (эталон: `aside#artifact`): полоса «Solution» + `×` и
/// отдельный нередактируемый текст-вью на TextKit 2 с Markdown решения.
@MainActor
final class SolutionPanel: NSView {
    let closeButton = PanelButton(title: "×", style: .small)
    let scrollView = SmoothScrollView()
    let textView: NSTextView

    /// «×» — закрыть панель.
    var onClose: (() -> Void)?

    private let titleLabel = NSTextField(labelWithString: "Solution")
    private let topBorder = NSView()
    private let leftBorder = NSView()
    private let barSeparator = NSView()
    private var styler = MarkdownStyler()
    private var shownMarkdown: String?

    private static let barHeight: CGFloat = 38
    private static let bodyInset = NSSize(width: 12, height: 10)

    override var isFlipped: Bool { true }

    /// Левая граница — только когда панель стоит рядом с лентой (не на всю ширину).
    var showsLeftBorder: Bool {
        get { !leftBorder.isHidden }
        set { leftBorder.isHidden = !newValue }
    }

    /// Текст панели (для проверок `--stage-test`).
    var renderedText: String { textView.string }

    override init(frame frameRect: NSRect) {
        textView = NSTextView(usingTextLayoutManager: true)
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - API

    /// Показать решение (Markdown). Текст перерисовывается только при изменении.
    func update(markdown: String) {
        guard markdown != shownMarkdown else { return }
        shownMarkdown = markdown
        render()
    }

    /// Смена темы/размера шрифта: перерисовать решение с новыми атрибутами.
    func applyTheme() {
        layer?.backgroundColor = PanelTheme.sunken.cgColor
        topBorder.layer?.backgroundColor = PanelTheme.line.cgColor
        leftBorder.layer?.backgroundColor = PanelTheme.line.cgColor
        barSeparator.layer?.backgroundColor = PanelTheme.line.cgColor
        titleLabel.textColor = PanelTheme.text2
        textView.selectedTextAttributes = [.backgroundColor: PanelTheme.selection]
        closeButton.applyTheme()
        styler = MarkdownStyler()
        guard let markdown = shownMarkdown else { return }
        shownMarkdown = nil
        update(markdown: markdown)
    }

    private func render() {
        guard let shownMarkdown else { return }
        let styled = styler.solutionMarkdown(shownMarkdown)
        textView.textStorage?.setAttributedString(styled)
        // Новая версия решения — к началу (эталон заменяет `innerHTML` целиком).
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    // MARK: - Разметка

    private func configure() {
        wantsLayer = true
        layer?.backgroundColor = PanelTheme.sunken.cgColor

        for border in [topBorder, leftBorder, barSeparator] {
            border.wantsLayer = true
            border.layer?.backgroundColor = PanelTheme.line.cgColor
            addSubview(border)
        }
        leftBorder.isHidden = true

        titleLabel.translatesAutoresizingMaskIntoConstraints = true
        titleLabel.font = PanelTheme.sans(12, weight: .semibold)
        titleLabel.textColor = PanelTheme.text2
        titleLabel.lineBreakMode = .byTruncatingTail
        addSubview(titleLabel)

        closeButton.translatesAutoresizingMaskIntoConstraints = true
        closeButton.onClick = { [weak self] in self?.onClose?() }
        addSubview(closeButton)

        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        addSubview(scrollView)

        textView.frame = NSRect(x: 0, y: 0, width: scrollView.contentSize.width, height: 0)
        textView.autoresizingMask = [.width]
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.drawsBackground = false
        textView.backgroundColor = .clear
        textView.textContainerInset = Self.bodyInset
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.usesFontPanel = false
        textView.usesFindBar = false
        textView.isIncrementalSearchingEnabled = false
        textView.allowsUndo = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.heightTracksTextView = false
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.selectedTextAttributes = [.backgroundColor: PanelTheme.selection]
        scrollView.documentView = textView
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let height = bounds.height

        topBorder.frame = NSRect(x: 0, y: 0, width: width, height: 1)
        leftBorder.frame = NSRect(x: 0, y: 0, width: 1, height: height)

        let barY: CGFloat = 1
        titleLabel.sizeToFit()
        let labelSize = titleLabel.frame.size
        titleLabel.frame = NSRect(
            x: 10,
            y: barY + ((Self.barHeight - labelSize.height) / 2).rounded(),
            width: labelSize.width,
            height: labelSize.height
        )
        let closeSize = closeButton.intrinsicContentSize
        closeButton.frame = NSRect(
            x: width - 10 - closeSize.width,
            y: barY + ((Self.barHeight - closeSize.height) / 2).rounded(),
            width: closeSize.width,
            height: closeSize.height
        )
        barSeparator.frame = NSRect(x: 0, y: barY + Self.barHeight, width: width, height: 1)

        let bodyY = barY + Self.barHeight + 1
        scrollView.frame = NSRect(x: 0, y: bodyY, width: width, height: max(0, height - bodyY))
    }
}
