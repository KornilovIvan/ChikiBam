import AppKit

/// Кнопка оверлея в стиле эталона (`button`, `.ctl`, `.primary`, `.actions button`).
/// Рисуется слоем (заливка/рамка/радиус) — без системного bezel, чтобы совпасть с CSS.
@MainActor
final class PanelButton: NSButton {
    enum Style {
        /// Кнопка-иконка в шапке: 28×26, радиус 8.
        case icon
        /// Кнопка нижней панели: высота 32, радиус 10, поля 10.
        case ctl
        /// Основная кнопка (Send): светлая заливка, поля 12.
        case primary
        /// Вкладка Talk/Solution: прозрачная, высота 26, радиус 8, поля 9.
        case tab
        /// Маленькая кнопка (`×` в панели решения): высота 22, поля 8.
        case small
        /// Прозрачная иконка (кнопка скрытия сайдбара): 28×26, без рамки и фона.
        case ghost
        /// Сегмент переключателя (Write/Preview в окне контекста): высота 24,
        /// радиус 6, поля 8, вкл — заливка `--text` и текст `--on-fill`.
        case seg
    }

    var onClick: (() -> Void)?
    private let style: Style
    private var hovering = false
    private var isOn = false

    init(title: String = "", symbol: String? = nil, style: Style) {
        self.style = style
        super.init(frame: .zero)
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        target = self
        action = #selector(handleClick)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = style == .icon || style == .ghost
            ? 8
            : (style == .tab || style == .small ? 8 : (style == .seg ? 6 : 10))
        layer?.borderWidth = 1
        if let symbol, let image = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
            image.isTemplate = true
            self.image = image
            imagePosition = .imageOnly
        }
        self.title = title
        updateAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Сменить подпись (например, «Send» → «…», «Live» → «Stop»).
    func setTitleText(_ text: String) {
        guard title != text else { return }
        title = text
        updateAppearance()
        invalidateIntrinsicContentSize()
    }

    /// Подсветка активного состояния (кнопка Live во время прослушивания).
    func setOn(_ on: Bool) {
        guard on != isOn else { return }
        isOn = on
        updateAppearance()
    }

    override var isEnabled: Bool {
        didSet { updateAppearance() }
    }

    override var intrinsicContentSize: NSSize {
        switch style {
        case .icon, .ghost:
            return PanelTheme.iconButtonSize
        case .ctl, .primary:
            let width = ceil(attributedTitle.size().width)
            let padding: CGFloat = style == .primary ? 12 : 10
            return NSSize(width: width + padding * 2, height: PanelTheme.controlHeight)
        case .tab:
            let width = ceil(attributedTitle.size().width)
            return NSSize(width: width + 18, height: 26)
        case .small:
            let width = ceil(attributedTitle.size().width)
            return NSSize(width: width + 16, height: 22)
        case .seg:
            let width = ceil(attributedTitle.size().width)
            return NSSize(width: width + 16, height: 24)
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    @objc private func handleClick() {
        onClick?()
    }

    /// Перечитать цвета из текущей темы (после `PanelTheme.apply`).
    func applyTheme() {
        updateAppearance()
    }

    // MARK: - Вид

    private func updateAppearance() {
        var background = PanelTheme.surface2
        var border = PanelTheme.line
        var color = PanelTheme.text

        switch style {
        case .primary:
            background = hovering ? PanelTheme.accentHi : PanelTheme.accent
            border = background
            color = PanelTheme.onFill
        case .icon:
            if hovering {
                background = PanelTheme.surface3
                border = PanelTheme.line2
                color = PanelTheme.text
            } else {
                color = PanelTheme.text2
            }
        case .ctl:
            if hovering {
                background = PanelTheme.surface3
                border = PanelTheme.line2
            }
        case .tab:
            background = .clear
            border = .clear
            color = hovering ? PanelTheme.text : PanelTheme.text2
        case .small:
            if hovering {
                background = PanelTheme.surface3
                border = PanelTheme.line2
            }
        case .ghost:
            background = .clear
            border = .clear
            color = hovering ? PanelTheme.text : PanelTheme.text2
        case .seg:
            background = isOn ? PanelTheme.text : .clear
            border = .clear
            color = isOn ? PanelTheme.onFill : (hovering ? PanelTheme.text : PanelTheme.text2)
        }

        if isOn {
            switch style {
            case .tab:
                background = .clear
                border = PanelTheme.line2
                color = PanelTheme.text
            case .seg:
                break
            default:
                background = PanelTheme.listen
                border = PanelTheme.listen
                color = PanelTheme.onFill
            }
        }
        if !isEnabled {
            color = color.withAlphaComponent(0.45)
        }

        layer?.backgroundColor = background.cgColor
        layer?.borderColor = border.cgColor
        contentTintColor = color
        applyTitle(color: color)
    }

    private func applyTitle(color: NSColor) {
        let size: CGFloat = style == .icon || style == .ghost ? 13 : (style == .seg ? 12 : 12.5)
        let weight: NSFont.Weight
        switch style {
        case .icon, .ghost:
            weight = .regular
        case .tab:
            weight = .semibold
        case .ctl, .primary, .small, .seg:
            weight = .semibold
        }
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: PanelTheme.sans(size, weight: weight),
                .foregroundColor: color,
            ]
        )
    }

    // MARK: - Наведение

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas {
            removeTrackingArea(area)
        }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        updateAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        updateAppearance()
    }
}
