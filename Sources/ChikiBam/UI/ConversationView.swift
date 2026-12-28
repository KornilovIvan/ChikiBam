import AppKit
import ChikiBamCore

/// Лента транскрипта на TextKit 2: `NSTextView(usingTextLayoutManager: true)`
/// в `NSScrollView` (не редактируется, текст выделяется).
///
/// Обновление — только хвост: `ConversationDiff` говорит, с какого блока
/// перерисовать (стрим дописывает последний bot-блок, не трогая остальное).
/// Автопистон — `AutoscrollPolicy` (прилипание к низу, пока пользователь не
/// отмотал вверх).
@MainActor
final class ConversationView: NSView, NSTextViewDelegate {
    let scrollView = SmoothScrollView()
    let textView: NSTextView

    /// Чипы «Answer» / «Copy» и переходы по ссылкам.
    var onAction: ((ConversationAction) -> Void)?
    var styler = MarkdownStyler()
    /// Подсказка по хоткеям на пустом экране (эталон: `.hint` в `#output`).
    let hintView = HintView()

    private let separator = NSView()
    private var blocks: [ConversationBlock] = []
    private var ranges: [NSRange] = []
    private var policy = AutoscrollPolicy()
    /// Кэш полной высоты ленты (ширина, высота): `ensureLayout(for:)` по всему
    /// документу — дорого, а высота нужна на каждом пине и на каждом событии
    /// прокрутки. Сбрасывается при правке текста, смене темы и смене ширины.
    private var contentHeightCache: (width: CGFloat, height: CGFloat)?
    private var boundsObserver: NSObjectProtocol?

    override init(frame frameRect: NSRect) {
        textView = NSTextView(usingTextLayoutManager: true)
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - API

    /// Обновить ленту по модели транскрипта (перерисовать изменившийся хвост).
    func update(model: TranscriptModel) {
        let next = model.conversationBlocks
        // Подсказка видна, только пока в чате нет ни одного блока.
        hintView.isHidden = !next.isEmpty
        guard let start = ConversationDiff.tailStart(previous: blocks, current: next) else { return }
        let full = start == 0
        apply(next, from: start)
        if full { policy.reset() }
        if full {
            pinToBottom()
            // После полной перерисовки и прокрутки снова «прилипаем».
            policy.reset()
        } else {
            pinIfNeeded()
        }
    }

    /// Текст ленты (для проверок `--conversation-test`).
    var renderedText: String { textView.string }
    var renderedBlockCount: Int { blocks.count }
    var renderedRanges: [NSRange] { ranges }
    var isStuckToBottom: Bool { policy.isStuck }
    /// Видна ли подсказка на пустом экране.
    var isHintVisible: Bool { !hintView.isHidden }

    /// Снова прилипнуть к низу (после того как пользователь отматывал вверх).
    func stickToBottom() {
        policy.reset()
        pinToBottom()
    }

    /// Смена темы/размера шрифта: сбросить отрисованное, чтобы следующий
    /// `update(model:)` перерисовал ленту целиком с новыми атрибутами.
    func applyTheme() {
        separator.layer?.backgroundColor = PanelTheme.line.cgColor
        styler = MarkdownStyler()
        textView.font = PanelTheme.sans(PanelTheme.fontSize)
        textView.textColor = PanelTheme.text
        textView.selectedTextAttributes = [.backgroundColor: PanelTheme.selection]
        hintView.applyTheme()
        blocks = []
        ranges = []
        textView.textStorage?.setAttributedString(NSAttributedString())
        contentHeightCache = nil
        policy.reset()
    }

    // MARK: - Разметка

    private func configure() {
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        separator.translatesAutoresizingMaskIntoConstraints = false
        separator.wantsLayer = true
        separator.layer?.backgroundColor = PanelTheme.line.cgColor
        addSubview(separator)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.verticalScrollElasticity = .allowed
        addSubview(scrollView)

        textView.frame = NSRect(x: 0, y: 0, width: scrollView.contentSize.width, height: 0)
        textView.autoresizingMask = [.width]
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.drawsBackground = false
        textView.backgroundColor = .clear
        textView.textContainerInset = NSSize(width: 14, height: 6)
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.usesFontPanel = false
        textView.usesFindBar = false
        textView.isIncrementalSearchingEnabled = false
        textView.allowsUndo = false
        textView.delegate = self
        // Чипы рисуем своими атрибутами (у ссылок нет подчёркивания и цвета ссылок).
        textView.linkTextAttributes = [:]
        textView.selectedTextAttributes = [.backgroundColor: PanelTheme.selection]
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
        textView.defaultParagraphStyle = {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineHeightMultiple = 1.5
            return paragraph
        }()
        textView.font = PanelTheme.sans(styler.style.fontSize)
        textView.textColor = PanelTheme.text
        scrollView.documentView = textView

        hintView.translatesAutoresizingMaskIntoConstraints = true
        addSubview(hintView)

        NSLayoutConstraint.activate([
            separator.topAnchor.constraint(equalTo: topAnchor),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1),

            scrollView.topAnchor.constraint(equalTo: separator.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    // MARK: - Обновление текста

    private func apply(_ next: [ConversationBlock], from start: Int) {
        guard let storage = textView.textStorage else { return }
        let location: Int
        if start >= blocks.count {
            location = storage.length
        } else {
            location = ranges[start].location
        }

        let insert = NSMutableAttributedString()
        var newRanges: [NSRange] = []
        var cursor = location
        if start < next.count {
            for index in start..<next.count {
                let piece = styler.attributed(for: next[index])
                newRanges.append(NSRange(location: cursor, length: piece.length))
                insert.append(piece)
                cursor += piece.length
            }
        }

        let replaced = NSRange(location: location, length: max(0, storage.length - location))
        storage.beginEditing()
        storage.replaceCharacters(in: replaced, with: insert)
        storage.endEditing()

        blocks = next
        ranges = Array(ranges.prefix(start)) + newRanges
        contentHeightCache = nil
    }

    // MARK: - Автопистон

    /// Полная высота содержимого ленты. Дорогой `ensureLayout(for: document)`
    /// выполняется только когда текст или ширина изменились.
    private func contentHeight() -> CGFloat {
        if let cache = contentHeightCache, cache.width == bounds.width {
            return cache.height
        }
        let height: CGFloat
        if let layout = textView.textLayoutManager, let document = layout.textContentManager?.documentRange {
            layout.ensureLayout(for: document)
            height = layout.usageBoundsForTextContainer.height + textView.textContainerInset.height * 2
        } else {
            height = textView.frame.height
        }
        contentHeightCache = (bounds.width, height)
        return height
    }

    private func pinToBottom() {
        let viewport = scrollView.contentView.bounds.height
        guard viewport > 0 else { return }
        let target = max(0, contentHeight() - viewport)
        if abs(scrollView.contentView.bounds.origin.y - target) > 0.5 {
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: target))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }

    private func pinIfNeeded() {
        let viewport = scrollView.contentView.bounds.height
        guard viewport > 0 else { return }
        let content = contentHeight()
        let offset = scrollView.contentView.bounds.origin.y
        guard policy.shouldPin(
            contentHeight: Double(content),
            viewportHeight: Double(viewport),
            offsetY: Double(offset)
        ) else { return }
        pinToBottom()
    }

    private func handleScroll() {
        let viewport = scrollView.contentView.bounds.height
        guard viewport > 0 else { return }
        policy.userScrolled(
            contentHeight: Double(contentHeight()),
            viewportHeight: Double(viewport),
            offsetY: Double(scrollView.contentView.bounds.origin.y)
        )
    }

    override func layout() {
        super.layout()
        // Подсказка прижата к верху ленты (под разделителем), не мешая скроллу.
        let hintHeight = hintView.requiredHeight(width: bounds.width)
        hintView.frame = NSRect(
            x: 0,
            y: max(0, bounds.height - 1 - hintHeight),
            width: bounds.width,
            height: hintHeight
        )
        if policy.isStuck, scrollView.contentView.bounds.height > 0 {
            pinIfNeeded()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            if let boundsObserver {
                NotificationCenter.default.removeObserver(boundsObserver)
                self.boundsObserver = nil
            }
            return
        }
        guard boundsObserver == nil else { return }
        scrollView.contentView.postsBoundsChangedNotifications = true
        boundsObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: scrollView.contentView,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleScroll()
            }
        }
        if policy.isStuck { pinToBottom() }
    }

    // MARK: - Клики по чипам

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        let url: URL?
        if let value = link as? URL {
            url = value
        } else if let value = link as? String {
            url = URL(string: value)
        } else {
            url = nil
        }
        guard let url, let action = ConversationLink.action(from: url) else { return false }
        onAction?(action)
        return true
    }
}
