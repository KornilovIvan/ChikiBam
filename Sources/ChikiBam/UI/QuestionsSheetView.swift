import AppKit
import ChikiBamCore

/// Окно вопросов интервьюера (эталон: `#questions-modal`): заголовок с числом,
/// «Copy», крестик, нумерованный список или пустое состояние.
@MainActor
final class QuestionsSheetView: SheetCardView {
    let copyButton = PanelButton(title: "Copy", style: .small)
    let emptyLabel = NSTextField(labelWithString: QuestionsSheet.emptyMessage)
    let scrollView = SmoothScrollView()
    let listView: NSTextView

    /// «Copy»: аргумент — список вопросов для буфера обмена.
    var onCopy: (([String]) -> Void)?

    private(set) var questions: [String] = []

    override var cardHeightShare: CGFloat { 0.72 }
    override var headHeight: CGFloat { 26 }

    override init(frame frameRect: NSRect) {
        listView = TranscriptTextView.make(inset: NSSize(width: 8, height: 4))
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
        applySheetTheme()
        emptyLabel.textColor = PanelTheme.muted
        copyButton.applyTheme()
        listView.textStorage?.setAttributedString(render(questions: questions))
        needsDisplay = true
    }

    // MARK: - Разметка

    private func configure() {
        titleLabel.stringValue = QuestionsSheet.defaultTitle

        copyButton.translatesAutoresizingMaskIntoConstraints = true
        copyButton.onClick = { [weak self] in
            guard let self, !self.questions.isEmpty else { return }
            self.onCopy?(self.questions)
        }
        card.addSubview(copyButton)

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

    // MARK: - Раскладка

    override func layoutCard() {
        let width = card.bounds.width
        let height = card.bounds.height
        let pad = Self.cardPadding
        let gap = Self.sectionGap

        layoutHead(trailingControl: copyButton)

        let bodyY = pad + headHeight + gap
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
