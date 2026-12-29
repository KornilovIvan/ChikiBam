import AppKit
import ChikiBamCore

/// Общий «бокс» настроек: скруглённая подложка `--sunken` с рамкой и hover
/// (у поля ввода и выпадающего списка одинаковый вид).
@MainActor
class SettingBoxView: NSView {
    private(set) var hovering = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.backgroundColor = PanelTheme.sunken.cgColor
        layer?.borderWidth = 1
        layer?.borderColor = PanelTheme.line.cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        refreshHoverTracking()
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        refreshBorder()
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        refreshBorder()
    }

    /// Цвет рамки: hover → `--line-2`, иначе `--line` (фокус добавляет наследник).
    var borderColor: NSColor {
        hovering ? PanelTheme.line2 : PanelTheme.line
    }

    func refreshBorder() {
        layer?.borderColor = borderColor.cgColor
    }

    /// Перечитать цвета темы для подложки и рамки.
    func applyThemeBox() {
        layer?.backgroundColor = PanelTheme.sunken.cgColor
        refreshBorder()
    }
}

/// Хуки поля настроек: фокус (рамка) и Esc (снять фокус). Через делегата
/// `NSTextField`, чтобы обычное поле и поле пароля не заводили по классу.
@MainActor
final class SettingsFieldHooks: NSObject, NSTextFieldDelegate {
    var onFocusChange: ((Bool) -> Void)?
    var onEscape: (() -> Void)?

    func controlTextDidBeginEditing(_ obj: Notification) {
        onFocusChange?(true)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        onFocusChange?(false)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard commandSelector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        onEscape?()
        return true
    }
}

/// Поле ввода настроек (эталон: `.settings input`): прозрачное поле внутри
/// бокса `--sunken` с рамкой `--line`, hover → `--line-2`, фокус → `--accent`.
@MainActor
final class SettingField: SettingBoxView {
    let textField: NSTextField

    var value: String {
        get { textField.stringValue }
        set { textField.stringValue = newValue }
    }

    /// Enter в поле (например, сохранить настройки).
    var onSubmit: (() -> Void)?

    private var focused = false
    private let hooks = SettingsFieldHooks()

    static let height: CGFloat = 32
    private static let horizontalInset: CGFloat = 10

    init(placeholder: String, secure: Bool = false) {
        textField = secure ? NSSecureTextField(frame: .zero) : NSTextField(frame: .zero)
        super.init(frame: .zero)
        configure(placeholder: placeholder)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func configure(placeholder: String) {
        textField.translatesAutoresizingMaskIntoConstraints = true
        textField.isBordered = false
        textField.drawsBackground = false
        textField.focusRingType = .none
        textField.font = PanelTheme.sans(13)
        textField.textColor = PanelTheme.text
        textField.isEditable = true
        textField.isSelectable = true
        textField.usesSingleLineMode = true
        textField.lineBreakMode = .byTruncatingTail
        textField.cell?.isScrollable = true
        textField.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [
                .font: PanelTheme.sans(13),
                .foregroundColor: PanelTheme.muted,
            ]
        )
        textField.target = self
        textField.action = #selector(handleSubmit)
        textField.delegate = hooks
        hooks.onFocusChange = { [weak self] focused in self?.setFocused(focused) }
        hooks.onEscape = { [weak self] in self?.window?.makeFirstResponder(nil) }
        addSubview(textField)
    }

    override var acceptsFirstResponder: Bool { false }

    @objc private func handleSubmit() {
        onSubmit?()
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(textField)
    }

    override func layout() {
        super.layout()
        let height = ceil(textField.attributedStringValue.size().height)
        textField.frame = NSRect(
            x: Self.horizontalInset,
            y: ((bounds.height - height) / 2).rounded(),
            width: max(0, bounds.width - Self.horizontalInset * 2),
            height: height
        )
    }

    override var borderColor: NSColor {
        focused ? PanelTheme.accent : super.borderColor
    }

    private func setFocused(_ value: Bool) {
        focused = value
        refreshBorder()
    }

    /// Перечитать цвета темы (при смене темы).
    func applyTheme() {
        applyThemeBox()
        textField.font = PanelTheme.sans(13)
        textField.textColor = PanelTheme.text
        if let placeholder = textField.placeholderAttributedString {
            let text = placeholder.string
            textField.placeholderAttributedString = NSAttributedString(
                string: text,
                attributes: [
                    .font: PanelTheme.sans(13),
                    .foregroundColor: PanelTheme.muted,
                ]
            )
        }
        refreshBorder()
    }
}

/// Выпадающий список настроек (эталон: `select`): бокс как у поля, подпись и
/// «▾», по клику — `NSMenu` с вариантами.
@MainActor
final class SettingSelect: SettingBoxView {
    var options: [SettingsOption] = []
    private(set) var value: String = ""
    var onChange: ((String) -> Void)?

    private let label = NSTextField(labelWithString: "")
    private let chevron = NSTextField(labelWithString: "▾")

    static let height: CGFloat = 32

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var selectedLabel: String {
        options.first(where: { $0.value == value })?.label ?? options.first?.label ?? ""
    }

    /// Ширина по самому длинному варианту (180…360), чтобы текст не обрезался.
    var preferredWidth: CGFloat {
        let font = PanelTheme.sans(13)
        let widest = options
            .map { ($0.label as NSString).size(withAttributes: [.font: font]).width }
            .max() ?? 0
        return min(max(180, ceil(widest) + 48), 360)
    }

    /// Программно выбрать значение (заполнение формы, проверки).
    func setValue(_ value: String) {
        self.value = value
        label.stringValue = selectedLabel
        needsLayout = true
    }

    /// Выбор варианта как из меню (используется и в CLI-проверках).
    func pick(value newValue: String) {
        guard options.contains(where: { $0.value == newValue }) else { return }
        guard newValue != value else { return }
        setValue(newValue)
        onChange?(newValue)
    }

    private func configure() {
        label.font = PanelTheme.sans(13)
        label.textColor = PanelTheme.text
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.cell?.usesSingleLineMode = true
        addSubview(label)

        chevron.font = PanelTheme.sans(11)
        chevron.textColor = PanelTheme.muted
        chevron.alignment = .center
        addSubview(chevron)
    }

    override func layout() {
        super.layout()
        let labelHeight = ceil(label.attributedStringValue.size().height)
        let chevronWidth: CGFloat = 12
        chevron.frame = NSRect(
            x: bounds.width - 10 - chevronWidth,
            y: ((bounds.height - labelHeight) / 2).rounded(),
            width: chevronWidth,
            height: labelHeight
        )
        label.frame = NSRect(
            x: 10,
            y: ((bounds.height - labelHeight) / 2).rounded(),
            width: max(0, bounds.width - 10 - 16 - chevronWidth),
            height: labelHeight
        )
    }

    override func mouseDown(with event: NSEvent) {
        guard !options.isEmpty else { return }
        let menu = NSMenu()
        for option in options {
            let item = NSMenuItem(title: option.label, action: #selector(handlePick(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = option.value
            item.state = option.value == value ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.height + 2), in: self)
    }

    @objc private func handlePick(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String else { return }
        pick(value: value)
    }

    func applyTheme() {
        applyThemeBox()
        label.font = PanelTheme.sans(13)
        label.textColor = PanelTheme.text
        chevron.font = PanelTheme.sans(11)
        chevron.textColor = PanelTheme.muted
        needsLayout = true
    }
}

/// Строка настроек «подпись + контрол»: в широком окне — две колонки
/// (подпись слева фиксированной ширины, контрол справа), в узком — в столбик.
/// Выпадающий список не растягивается на всю строку.
@MainActor
final class SettingLabeledControl: NSView {
    let label = NSTextField(labelWithString: "")
    let control: NSView

    override var isFlipped: Bool { true }

    init(title: String, control: NSView) {
        self.control = control
        super.init(frame: .zero)
        label.font = PanelTheme.sans(12, weight: .semibold)
        label.textColor = PanelTheme.text2
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.cell?.usesSingleLineMode = true
        label.stringValue = title
        addSubview(label)
        addSubview(control)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    static func controlHeight(_ view: NSView) -> CGFloat {
        if view is SettingField { return SettingField.height }
        if view is SettingSelect { return SettingSelect.height }
        if view is SettingRow { return SettingRow.height }
        return ceil(view.bounds.height)
    }

    private var labelHeight: CGFloat { ceil(label.attributedStringValue.size().height) }

    private var stacked: Bool { bounds.width < SettingsContentView.rowBreakpoint }

    /// Высота строки при данной ширине (для потока блоков).
    func height(for width: CGFloat) -> CGFloat {
        let controlHeight = Self.controlHeight(control)
        guard width >= SettingsContentView.rowBreakpoint else {
            return labelHeight + SettingsContentView.stackedGap + controlHeight
        }
        return max(labelHeight, controlHeight)
    }

    override func layout() {
        super.layout()
        let controlHeight = Self.controlHeight(control)
        if stacked {
            label.frame = NSRect(x: 0, y: 0, width: bounds.width, height: labelHeight)
            control.frame = NSRect(
                x: 0,
                y: labelHeight + SettingsContentView.stackedGap,
                width: bounds.width,
                height: controlHeight
            )
            return
        }
        let labelWidth = SettingsContentView.labelColumn - SettingsContentView.columnGap
        label.frame = NSRect(
            x: 0,
            y: ((bounds.height - labelHeight) / 2).rounded(),
            width: labelWidth,
            height: labelHeight
        )
        let x = SettingsContentView.labelColumn
        let available = max(0, bounds.width - x)
        let width: CGFloat
        if let select = control as? SettingSelect {
            width = min(select.preferredWidth, available)
        } else {
            width = available
        }
        control.frame = NSRect(
            x: x,
            y: ((bounds.height - controlHeight) / 2).rounded(),
            width: width,
            height: controlHeight
        )
    }
}

/// Горизонтальный ряд (эталон: `.settings .row`): подпись/кнопки, зазор 6.
@MainActor
final class SettingRow: NSView {
    private(set) var items: [NSView] = []
    static let gap: CGFloat = 6
    static let height: CGFloat = 32

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setItems(_ items: [NSView]) {
        for view in self.items { view.removeFromSuperview() }
        self.items = items
        for view in items { addSubview(view) }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        var x: CGFloat = 0
        let centerY = bounds.height / 2
        for view in items {
            let size: NSSize
            if let button = view as? PanelButton {
                size = button.intrinsicContentSize
            } else if let label = view as? NSTextField {
                label.sizeToFit()
                size = label.frame.size
            } else {
                size = view.frame.size
            }
            view.frame = NSRect(
                x: x,
                y: (centerY - size.height / 2).rounded(),
                width: size.width,
                height: size.height
            )
            x += size.width + Self.gap
        }
    }
}

/// Липкий низ окна настроек: результат проверки ключей и кнопки
/// «Check keys / Check hidden» слева, «Save» справа. Не скроллится.
@MainActor
final class SettingsFooterView: NSView {
    let checkKeysButton: PanelButton
    let checkHiddenButton: PanelButton
    let saveButton: PanelButton
    let resultLabel: NSTextField

    static let padding = NSEdgeInsets(top: 8, left: 16, bottom: 12, right: 16)
    static let buttonRowHeight: CGFloat = 32
    private static let gapAfterResult: CGFloat = 8
    private static let buttonGap: CGFloat = 6

    override var isFlipped: Bool { true }

    init(checkKeys: PanelButton, checkHidden: PanelButton, save: PanelButton, result: NSTextField) {
        checkKeysButton = checkKeys
        checkHiddenButton = checkHidden
        saveButton = save
        resultLabel = result
        super.init(frame: .zero)
        for view in [resultLabel, checkKeysButton, checkHiddenButton, saveButton] as [NSView] {
            addSubview(view)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Высота футера: строка результата (может переноситься) + ряд кнопок.
    func height(for width: CGFloat) -> CGFloat {
        let column = SettingsContentView.column(for: width)
        var height = Self.padding.top
        if !resultLabel.isHidden {
            height += SettingsContentView.textHeight(resultLabel.attributedStringValue, width: column.width)
                + Self.gapAfterResult
        }
        return height + Self.buttonRowHeight + Self.padding.bottom
    }

    func applyTheme() {
        resultLabel.textColor = PanelTheme.muted
        for button in [checkKeysButton, checkHiddenButton, saveButton] {
            button.applyTheme()
        }
    }

    override func layout() {
        super.layout()
        let column = SettingsContentView.column(for: bounds.width)
        var y = Self.padding.top
        if resultLabel.isHidden {
            resultLabel.frame = .zero
        } else {
            let textHeight = SettingsContentView.textHeight(resultLabel.attributedStringValue, width: column.width)
            resultLabel.frame = NSRect(x: column.x, y: y, width: column.width, height: textHeight)
            y += textHeight + Self.gapAfterResult
        }
        var x = column.x
        for button in [checkKeysButton, checkHiddenButton] {
            let size = button.intrinsicContentSize
            button.frame = NSRect(
                x: x,
                y: y + ((Self.buttonRowHeight - size.height) / 2).rounded(),
                width: size.width,
                height: size.height
            )
            x += size.width + Self.buttonGap
        }
        let saveSize = saveButton.intrinsicContentSize
        saveButton.frame = NSRect(
            x: max(column.x, column.x + column.width - saveSize.width),
            y: y + ((Self.buttonRowHeight - saveSize.height) / 2).rounded(),
            width: saveSize.width,
            height: saveSize.height
        )
    }
}

/// Содержимое окна настроек (прокручиваемое): вертикальный поток блоков
/// в колонке не шире `maxWidth`, отцентрированной в окне.
@MainActor
final class SettingsContentView: NSView {
    static let gap: CGFloat = 10
    static let padding = NSEdgeInsets(top: 14, left: 16, bottom: 16, right: 16)
    static let groupMarginTop: CGFloat = 16
    static let firstGroupMarginTop: CGFloat = 4
    /// Колонка контента: дальше не растягивается и встаёт по центру окна.
    static let maxWidth: CGFloat = 600
    /// Подпись и контрол — в одну строку, пока колонка не уже этого.
    static let rowBreakpoint: CGFloat = 480
    /// Ширина колонки подписи в строке «подпись — контрол».
    static let labelColumn: CGFloat = 150
    static let columnGap: CGFloat = 12
    static let stackedGap: CGFloat = 4

    typealias Item = (
        view: NSView,
        height: (CGFloat) -> CGFloat,
        marginTop: CGFloat,
        indent: (CGFloat) -> CGFloat
    )

    private struct Block {
        let view: NSView
        /// Высота при ширине, которую получит блок (уже без отступа).
        let height: (CGFloat) -> CGFloat
        let marginTop: CGFloat
        /// Отступ слева внутри колонки (пояснения встают под контролом).
        let indent: (CGFloat) -> CGFloat
    }

    private var blocks: [Block] = []
    private var order: [NSView] = []

    override var isFlipped: Bool { true }

    /// Колонка контента для ширины окна: `x` — левый край, `width` — ширина.
    static func column(for width: CGFloat) -> (x: CGFloat, width: CGFloat) {
        let available = max(0, width - padding.left - padding.right)
        let columnWidth = min(maxWidth - padding.left - padding.right, available)
        return (padding.left + (available - columnWidth) / 2, columnWidth)
    }

    func setBlocks(_ items: [Item]) {
        for view in order { view.removeFromSuperview() }
        order = []
        blocks = []
        for item in items {
            blocks.append(Block(view: item.view, height: item.height, marginTop: item.marginTop, indent: item.indent))
            addSubview(item.view)
            order.append(item.view)
        }
        needsLayout = true
    }

    override func layout() {
        _ = layoutBlocks(width: bounds.width)
    }

    /// Разложить блоки по заданной ширине; возвращает полную высоту.
    @discardableResult
    func layoutBlocks(width: CGFloat) -> CGFloat {
        let column = Self.column(for: width)
        var y = Self.padding.top
        var first = true
        for block in blocks {
            let indent = block.indent(column.width)
            let blockWidth = max(0, column.width - indent)
            let height = block.view.isHidden ? 0 : block.height(blockWidth)
            if height <= 0 {
                block.view.frame = NSRect(x: column.x + indent, y: y, width: blockWidth, height: 0)
                continue
            }
            if !first { y += Self.gap }
            first = false
            y += block.marginTop
            block.view.frame = NSRect(x: column.x + indent, y: y, width: blockWidth, height: height)
            y += height
        }
        return y + Self.padding.bottom
    }

    static func textHeight(_ text: NSAttributedString, width: CGFloat) -> CGFloat {
        guard width > 0, text.length > 0 else { return 0 }
        let rect = text.boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        return ceil(rect.height)
    }
}

/// Окно настроек (эталон: `section#settings`): заполняет всё под шапкой,
/// показывается вместо ленты и нижней панели; сайдбар остаётся.
@MainActor
final class SettingsView: NSView, NSTextFieldDelegate {
    // Appearance
    let backButton = PanelButton(title: "← Back to chat", style: .ctl)
    let themeSelect = SettingSelect()
    let fontDownButton = PanelButton(title: "A−", style: .small)
    let fontUpButton = PanelButton(title: "A+", style: .small)
    let fontSizeLabel = NSTextField(labelWithString: "16px")
    let checkHiddenButton = PanelButton(title: "Check hidden", style: .ctl)

    // Language
    let languageSelect = SettingSelect()

    // Servers
    let speechBaseUrl = SettingField(placeholder: "https://api.deepseek.com")
    let speechApiKey = SettingField(placeholder: "sk-...", secure: true)
    let sttModel = SettingField(placeholder: "whisper-large-v3-turbo")
    let textBaseUrl = SettingField(placeholder: "https://api.groq.com/openai/v1")
    let textApiKey = SettingField(placeholder: "gsk_...", secure: true)
    let chatModel = SettingField(placeholder: "openai/gpt-oss-120b")
    let contextLimit = SettingField(placeholder: "16000")
    let visionBaseUrl = SettingField(placeholder: "https://api.groq.com/openai/v1")
    let visionApiKey = SettingField(placeholder: "gsk_...", secure: true)
    let visionModel = SettingField(placeholder: "qwen/qwen3.8-27b")

    // Actions
    let checkKeysButton = PanelButton(title: "Check keys", style: .ctl)
    let saveButton = PanelButton(title: "Save", style: .primary)
    let keyCheckLabel = NSTextField(wrappingLabelWithString: "")

    var onBack: (() -> Void)?
    var onSave: (() -> Void)?
    var onCheckKeys: (() -> Void)?
    var onCheckHidden: (() -> Void)?
    var onThemeChange: ((String) -> Void)?
    var onFontSizeChange: ((Int) -> Void)?

    let scrollView = SmoothScrollView()
    private let contentView = SettingsContentView()
    private lazy var footerView = SettingsFooterView(
        checkKeys: checkKeysButton,
        checkHidden: checkHiddenButton,
        save: saveButton,
        result: keyCheckLabel
    )
    private var headingFields: [NSTextField] = []
    private var noteFields: [NSTextField] = []
    private var fieldLabels: [NSTextField] = []
    private var keyCheckLines: [KeyCheckLine] = []
    private var keyCheckMessage = ""
    private var keyCheckMessageBad = false
    private(set) var fontSize = SettingsForm.defaultFontSize
    private(set) var isCheckingKeys = false

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - API

    /// Пары «поле ввода → ключ формы» (единственный список текстовых полей).
    private var fieldBindings: [(field: SettingField, keyPath: WritableKeyPath<SettingsForm, String>)] {
        [
            (speechBaseUrl, \.speechBaseUrl),
            (speechApiKey, \.speechApiKey),
            (textBaseUrl, \.textBaseUrl),
            (textApiKey, \.textApiKey),
            (visionBaseUrl, \.visionBaseUrl),
            (visionApiKey, \.visionApiKey),
            (chatModel, \.chatModel),
            (visionModel, \.visionModel),
            (sttModel, \.sttModel),
            (contextLimit, \.contextLimit),
        ]
    }

    private var fields: [SettingField] { fieldBindings.map(\.field) }

    /// Заполнить форму значениями настроек.
    func load(_ form: SettingsForm) {
        for (field, keyPath) in fieldBindings { field.value = form[keyPath: keyPath] }
        languageSelect.setValue(form.normalizedLanguage)
        themeSelect.setValue(form.normalizedTheme)
        fontSize = SettingsForm.clampFont(form.fontSize)
        fontSizeLabel.stringValue = "\(fontSize)px"
        setKeyCheckMessage("", bad: false)
    }

    /// Текущие значения формы (как их прочитал бы Save).
    var form: SettingsForm {
        var result = SettingsForm(settings: AppSettings())
        for (field, keyPath) in fieldBindings { result[keyPath: keyPath] = field.value }
        result.language = languageSelect.value
        result.theme = themeSelect.value
        result.fontSize = fontSize
        return result
    }

    /// Строки «Check keys» (`Speech: Key works` …): ok — `--muted`, ошибка — `--danger`.
    func setKeyCheck(_ lines: [KeyCheckLine]) {
        keyCheckLines = lines
        keyCheckMessage = ""
        keyCheckMessageBad = false
        renderKeyCheck()
    }

    /// Статус проверки: «Checking…», ошибка запроса или пусто.
    func setKeyCheckMessage(_ text: String, bad: Bool) {
        keyCheckLines = []
        keyCheckMessage = text
        keyCheckMessageBad = bad
        renderKeyCheck()
    }

    /// Запретить «Check keys» на время запроса (эталон: `btn.disabled = true`).
    func setCheckingKeys(_ busy: Bool) {
        isCheckingKeys = busy
        checkKeysButton.isEnabled = !busy
        guard busy else { return }
        setKeyCheckMessage("Checking…", bad: false)
    }

    func applyTheme() {
        for field in headingFields { field.textColor = PanelTheme.text }
        for field in noteFields { field.textColor = PanelTheme.muted }
        for field in fieldLabels { field.textColor = PanelTheme.text2 }
        for field in fields { field.applyTheme() }
        for select in [themeSelect, languageSelect] { select.applyTheme() }
        for button in [backButton, fontDownButton, fontUpButton, checkHiddenButton, checkKeysButton, saveButton] {
            button.applyTheme()
        }
        fontSizeLabel.textColor = PanelTheme.text2
        footerView.applyTheme()
        renderKeyCheck()
    }

    /// Для проверок `--settings-test`.
    var displayedKeyCheck: String { keyCheckLabel.stringValue }
    var keyCheckIsBad: Bool {
        keyCheckMessageBad || keyCheckLines.contains(where: { !$0.ok })
    }
    var displayedFontSize: String { fontSizeLabel.stringValue }
    var displayedTheme: String { themeSelect.value }
    var displayedLanguage: String { languageSelect.value }
    var contentHeight: CGFloat { contentView.frame.height }

    // MARK: - Разметка

    private func configure() {
        wantsLayer = true
        layer?.backgroundColor = .clear

        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.documentView = contentView
        addSubview(scrollView)
        _ = footerView
        addSubview(footerView)

        configureControls()
        configureBlocks()
        wireActions()
    }

    private func configureControls() {
        themeSelect.options = SettingsForm.themeOptions
        themeSelect.setValue(AppearanceTheme.dark.rawValue)
        languageSelect.options = SettingsForm.languageOptions
        languageSelect.setValue(Language.auto.rawValue)

        fontSizeLabel.font = PanelTheme.sans(12)
        fontSizeLabel.textColor = PanelTheme.text2
        fontSizeLabel.alignment = .center
        fontSizeLabel.frame = NSRect(x: 0, y: 0, width: 34, height: 15)

        keyCheckLabel.font = PanelTheme.sans(12)
        keyCheckLabel.textColor = PanelTheme.muted
        keyCheckLabel.isHidden = true
    }

    private func wireActions() {
        backButton.onClick = { [weak self] in self?.onBack?() }
        saveButton.onClick = { [weak self] in self?.onSave?() }
        checkKeysButton.onClick = { [weak self] in self?.onCheckKeys?() }
        checkHiddenButton.onClick = { [weak self] in self?.onCheckHidden?() }
        themeSelect.onChange = { [weak self] value in self?.onThemeChange?(value) }
        languageSelect.onChange = { [weak self] _ in self?.onLanguageChange?() }
        fontDownButton.onClick = { [weak self] in self?.stepFont(-1) }
        fontUpButton.onClick = { [weak self] in self?.stepFont(+1) }
        for field in fields {
            field.onSubmit = { [weak self] in self?.onSave?() }
        }
    }

    /// Язык поменяли — сообщаем наружу (нужен ли перезапуск промптов — нет, но
    /// состояние формы меняется).
    var onLanguageChange: (() -> Void)?

    private func stepFont(_ delta: Int) {
        let next = SettingsForm.steppingFont(fontSize, by: delta)
        guard next != fontSize else { return }
        fontSize = next
        fontSizeLabel.stringValue = "\(next)px"
        onFontSizeChange?(next)
    }

    private func renderKeyCheck() {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = 1.4
        let font = PanelTheme.sans(12)
        let result = NSMutableAttributedString()

        if keyCheckLines.isEmpty {
            if !keyCheckMessage.isEmpty {
                result.append(NSAttributedString(
                    string: keyCheckMessage,
                    attributes: [
                        .font: font,
                        .foregroundColor: keyCheckMessageBad ? PanelTheme.danger : PanelTheme.muted,
                        .paragraphStyle: paragraph,
                    ]
                ))
            }
        } else {
            for (index, line) in keyCheckLines.enumerated() {
                let text = "\(line.label): \(line.message)" + (index < keyCheckLines.count - 1 ? "\n" : "")
                result.append(NSAttributedString(
                    string: text,
                    attributes: [
                        .font: font,
                        .foregroundColor: line.ok ? PanelTheme.muted : PanelTheme.danger,
                        .paragraphStyle: paragraph,
                    ]
                ))
            }
        }

        keyCheckLabel.isHidden = result.length == 0
        keyCheckLabel.attributedStringValue = result
        footerView.needsLayout = true
        needsLayout = true
    }

    // MARK: - Блоки

    private func heading(_ text: String) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = PanelTheme.sans(15, weight: .bold)
        field.textColor = PanelTheme.text
        field.lineBreakMode = .byTruncatingTail
        field.maximumNumberOfLines = 1
        headingFields.append(field)
        return field
    }

    private func labeled(_ title: String, _ control: NSView) -> SettingLabeledControl {
        let block = SettingLabeledControl(title: title, control: control)
        fieldLabels.append(block.label)
        return block
    }

    private func note(_ text: String) -> NSTextField {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = 1.4
        let field = NSTextField(wrappingLabelWithString: "")
        field.attributedStringValue = NSAttributedString(
            string: text,
            attributes: [
                .font: PanelTheme.sans(12),
                .foregroundColor: PanelTheme.muted,
                .paragraphStyle: paragraph,
            ]
        )
        field.isHidden = false
        noteFields.append(field)
        return field
    }

    private func configureBlocks() {
        var items: [SettingsContentView.Item] = []

        func add(
            _ view: NSView,
            _ height: @escaping (CGFloat) -> CGFloat,
            marginTop: CGFloat = 0,
            indent: @escaping (CGFloat) -> CGFloat = { _ in 0 }
        ) {
            items.append((view, height, marginTop, indent))
        }

        func addFixed(_ view: NSView, _ height: CGFloat, marginTop: CGFloat = 0) {
            add(view, { _ in height }, marginTop: marginTop)
        }

        func addLabeled(_ title: String, _ control: NSView) {
            let block = labeled(title, control)
            add(block, { block.height(for: $0) })
        }

        func addHeading(_ text: String, first: Bool = false) {
            let field = heading(text)
            let height = ceil(field.attributedStringValue.size().height)
            addFixed(
                field,
                height,
                marginTop: first ? SettingsContentView.firstGroupMarginTop : SettingsContentView.groupMarginTop
            )
        }

        /// Пояснение встаёт под колонкой контролов (в широком окне).
        func addNote(_ text: String) {
            let field = note(text)
            add(
                field,
                { width in SettingsContentView.textHeight(field.attributedStringValue, width: width) },
                indent: { width in width >= SettingsContentView.rowBreakpoint ? SettingsContentView.labelColumn : 0 }
            )
        }

        // Appearance
        let backRow = SettingRow()
        backRow.setItems([backButton])
        addFixed(backRow, SettingRow.height)
        addHeading("Appearance", first: true)
        addLabeled("Theme", themeSelect)

        let textSizeRow = SettingRow()
        textSizeRow.setItems([fontDownButton, fontSizeLabel, fontUpButton])
        addLabeled("Text size", textSizeRow)

        // Language
        addHeading("Language")
        addLabeled("They speak", languageSelect)

        // Servers
        addHeading("Servers")
        addNote("Speech, text and images each use their own server. A blank field keeps the shared Groq URL and key.")

        addHeading("Speech")
        addLabeled("API base URL", speechBaseUrl)
        addLabeled("API key", speechApiKey)
        addLabeled("Speech-to-text model", sttModel)
        addNote(
            "DeepSeek: URL https://api.deepseek.com and the same sk- key as Text. The model field is ignored. Groq still uses /audio/transcriptions and the Whisper name."
        )

        addHeading("Text")
        addLabeled("API base URL", textBaseUrl)
        addLabeled("API key", textApiKey)
        addLabeled("Chat model", chatModel)
        addLabeled("Context limit per chat", contextLimit)
        addNote(
            "Characters each chat can keep. On the model page, take the window in tokens and multiply by 2 for Russian, or by 4 for English. Leave some of that for the answer. Under 4,000 characters stays fast."
        )

        addHeading("Images")
        addLabeled("API base URL", visionBaseUrl)
        addLabeled("API key", visionApiKey)
        addLabeled("Vision model", visionModel)

        contentView.setBlocks(items)
    }

    // MARK: - Раскладка

    override func layout() {
        super.layout()
        let width = bounds.width
        let height = bounds.height

        // Липкий футер внизу: результат проверки ключей и кнопки всегда на виду.
        let footerHeight = footerView.height(for: width)
        footerView.frame = NSRect(x: 0, y: height - footerHeight, width: width, height: footerHeight)
        scrollView.frame = NSRect(x: 0, y: 0, width: width, height: max(0, height - footerHeight))

        let contentWidth = scrollView.contentSize.width
        let total = contentView.layoutBlocks(width: contentWidth)
        contentView.frame = NSRect(x: 0, y: 0, width: contentWidth, height: total)
        footerView.needsLayout = true
    }
}
