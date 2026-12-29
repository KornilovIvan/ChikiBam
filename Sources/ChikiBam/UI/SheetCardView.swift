import AppKit
import ChikiBamCore

/// Общая основа модальных шторок поверх панели (контекст, вопросы):
/// затемнение на всю панель, карточка по центру (84 % ширины), шапка с
/// заголовком и «×», закрытие по Esc и по клику мимо карточки.
@MainActor
class SheetCardView: NSView {
    let card = FlippedView()
    let titleLabel = NSTextField(labelWithString: "")
    let closeButton = PanelButton(title: "×", style: .small)

    /// Кнопка «×», Esc или клик по затемнению.
    var onClose: (() -> Void)?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    static let backdropInset: CGFloat = 16
    static let cardWidthShare: CGFloat = 0.84
    static let cardPadding: CGFloat = 12
    static let sectionGap: CGFloat = 8

    /// Доля высоты панели под карточку.
    var cardHeightShare: CGFloat { 0.80 }
    /// Высота шапки карточки.
    var headHeight: CGFloat { 28 }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureSheet()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func configureSheet() {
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

        closeButton.translatesAutoresizingMaskIntoConstraints = true
        closeButton.onClick = { [weak self] in self?.onClose?() }
        card.addSubview(closeButton)
    }

    /// Перекрасить карточку и шапку (наследники дополняют в `applyTheme`).
    func applySheetTheme() {
        card.layer?.backgroundColor = PanelTheme.background.cgColor
        card.layer?.borderColor = PanelTheme.line2.cgColor
        titleLabel.textColor = PanelTheme.text
        closeButton.applyTheme()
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
        let cardHeight = min(maxHeight, (bounds.height * cardHeightShare).rounded())
        card.frame = NSRect(
            x: ((bounds.width - cardWidth) / 2).rounded(),
            y: ((bounds.height - cardHeight) / 2).rounded(),
            width: cardWidth,
            height: cardHeight
        )
        layoutCard()
    }

    /// Разложить содержимое карточки — переопределяют наследники.
    func layoutCard() {}

    /// Шапка карточки: «×» справа, необязательный контрол слева от него
    /// (размер можно задать явно), заголовок занимает остаток слева.
    /// Возвращает левый край правых контролов.
    @discardableResult
    func layoutHead(trailingControl: NSView? = nil, trailingSize: NSSize? = nil) -> CGFloat {
        let width = card.bounds.width
        let pad = Self.cardPadding
        let gap = Self.sectionGap
        let headY = pad
        let closeSize = closeButton.intrinsicContentSize
        closeButton.frame = NSRect(
            x: width - pad - closeSize.width,
            y: headY + ((headHeight - closeSize.height) / 2).rounded(),
            width: closeSize.width,
            height: closeSize.height
        )
        var titleEnd = closeButton.frame.minX
        if let trailingControl {
            let size = trailingSize ?? trailingControl.intrinsicContentSize
            trailingControl.frame = NSRect(
                x: titleEnd - gap - size.width,
                y: headY + ((headHeight - size.height) / 2).rounded(),
                width: size.width,
                height: size.height
            )
            titleEnd = trailingControl.frame.minX
        }
        let titleWidth = max(0, titleEnd - gap - pad)
        let titleHeight = ceil(titleLabel.attributedStringValue.size().height)
        titleLabel.frame = NSRect(
            x: pad,
            y: headY + ((headHeight - titleHeight) / 2).rounded(),
            width: titleWidth,
            height: titleHeight
        )
        return titleEnd
    }
}
