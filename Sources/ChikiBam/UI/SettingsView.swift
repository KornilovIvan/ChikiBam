import AppKit
import ChikiBamCore

/// Поле ввода настроек (эталон: `.settings input`): прозрачное поле внутри
/// бокса `--sunken` с рамкой `--line`, hover → `--line-2`, фокус → `--accent`.
@MainActor
final class SettingField: NSView {
    let textField: NSTextField

    var value: String {
        get { textField.stringValue }
        set { textField.stringValue = newValue }
    }

    /// Enter в поле (например, сохранить настройки).
    var onSubmit: (() -> Void)?

    private var focused = false
    private var hovering = false
    private let secure: Bool

    static let height: CGFloat = 32
    private static let horizontalInset: CGFloat = 10

    init(placeholder: String, secure: Bool = false) {
        self.secure = secure
        textField = secure
            ? SecureSettingsField(frame: .zero)
            : SettingsTextField(frame: .zero)
        super.init(frame: .zero)
        configure(placeholder: placeholder)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func configure(placeholder: String) {
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.backgroundColor = PanelTheme.sunken.cgColor
        layer?.borderWidth = 1
        layer?.borderColor = PanelTheme.line.cgColor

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
        if let field = textField as? SettingsTextField {
            field.onFocusChange = { [weak self] focused in self?.setFocused(focused) }
            field.onEscape = { [weak self] in self?.window?.makeFirstResponder(nil) }
        } else if let field = textField as? SecureSettingsField {
            field.onFocusChange = { [weak self] focused in self?.setFocused(focused) }
            field.onEscape = { [weak self] in self?.window?.makeFirstResponder(nil) }
        }
        addSubview(textField)
    }

    override var acceptsFirstResponder: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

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

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        refreshBorder()
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        refreshBorder()
    }

    private func setFocused(_ value: Bool) {
        focused = value
        refreshBorder()
    }

    private func refreshBorder() {
        let color: NSColor
        if focused {
            color = PanelTheme.accent
        } else if hovering {
            color = PanelTheme.line2
        } else {
            color = PanelTheme.line
        }
        layer?.borderColor = color.cgColor
    }

    /// Перечитать цвета темы (при смене темы).
    func applyTheme() {
        layer?.backgroundColor = PanelTheme.sunken.cgColor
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

/// Поле с хуками фокуса и Esc (обычное).
@MainActor
final class SettingsTextField: NSTextField {
    var onFocusChange: ((Bool) -> Void)?
    var onEscape: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        if result { onFocusChange?(true) }
        return result
    }

    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        if result { onFocusChange?(false) }
        return result
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

/// Поле с хуками фокуса и Esc (пароль: API-ключи).
@MainActor
final class SecureSettingsField: NSSecureTextField {
    var onFocusChange: ((Bool) -> Void)?
    var onEscape: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        if result { onFocusChange?(true) }
        return result
    }

    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        if result { onFocusChange?(false) }
        return result
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

/// Выпадающий список настроек (эталон: `select`): бокс как у поля, подпись и
/// «▾», по клику — `NSMenu` с вариантами.
@MainActor
final class SettingSelect: NSView {
    var options: [SettingsOption] = []
    private(set) var value: String = ""
    var onChange: ((String) -> Void)?

    private let label = NSTextField(labelWithString: "")
    private let chevron = NSTextField(labelWithString: "▾")
    private var hovering = false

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
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.backgroundColor = PanelTheme.sunken.cgColor
        layer?.borderWidth = 1
        layer?.borderColor = PanelTheme.line.cgColor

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

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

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

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        layer?.borderColor = PanelTheme.line2.cgColor
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        layer?.borderColor = PanelTheme.line.cgColor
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
        layer?.backgroundColor = PanelTheme.sunken.cgColor
        layer?.borderColor = (hovering ? PanelTheme.line2 : PanelTheme.line).cgColor
        label.font = PanelTheme.sans(13)
        label.textColor = PanelTheme.text
        chevron.font = PanelTheme.sans(11)
        chevron.textColor = PanelTheme.muted
        needsLayout = true
    }
}

/// Строка «подпись + контрол» в столбик (эталон: `.settings label`):
/// подпись 12/600 `--text-2`, зазор 4, контрол на всю ширину.
@MainActor
final class SettingLabeledControl: NSView {
    let label = NSTextField(labelWithString: "")
    let control: NSView

    private let gap: CGFloat = 4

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

    var measuredHeight: CGFloat {
        ceil(label.attributedStringValue.size().height) + gap + Self.controlHeight(control)
    }

    static func controlHeight(_ view: NSView) -> CGFloat {
        if view is SettingField { return SettingField.height }
        if view is SettingSelect { return SettingSelect.height }
        return ceil(view.bounds.height)
    }

    override func layout() {
        super.layout()
        let labelHeight = ceil(label.attributedStringValue.size().height)
        label.frame = NSRect(x: 0, y: 0, width: bounds.width, height: labelHeight)
        control.frame = NSRect(
            x: 0,
            y: labelHeight + gap,
            width: bounds.width,
            height: Self.controlHeight(control)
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

/// Ряд действий (эталон: `.settings-actions`): «Check keys» слева, «Save» справа
/// (`#btn-save { margin-left: auto }`).
@MainActor
final class SettingsActionsRow: NSView {
    let leading: PanelButton
    let trailing: PanelButton

    static let height: CGFloat = 32

    init(leading: PanelButton, trailing: PanelButton) {
        self.leading = leading
        self.trailing = trailing
        super.init(frame: .zero)
        addSubview(leading)
        addSubview(trailing)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        let leadSize = leading.intrinsicContentSize
        leading.frame = NSRect(
            x: 0,
            y: ((bounds.height - leadSize.height) / 2).rounded(),
            width: leadSize.width,
            height: leadSize.height
        )
        let trailSize = trailing.intrinsicContentSize
        trailing.frame = NSRect(
            x: max(0, bounds.width - trailSize.width),
            y: ((bounds.height - trailSize.height) / 2).rounded(),
            width: trailSize.width,
            height: trailSize.height
        )
    }
}

/// Содержимое окна настроек (прокручиваемое): вертикальный поток блоков
/// с зазором 10 px (эталон: `.settings { gap: 10px; padding: 14px 16px 16px }`).
@MainActor
final class SettingsContentView: NSView {
    static let gap: CGFloat = 10
    static let padding = NSEdgeInsets(top: 14, left: 16, bottom: 16, right: 16)
    static let groupMarginTop: CGFloat = 16
    static let firstGroupMarginTop: CGFloat = 4

    private enum Block {
        case fixed(NSView, CGFloat, CGFloat) // view, height, marginTop
        case wrapped(NSTextField, Bool, CGFloat) // view, isNote, marginTop
    }

    private var blocks: [Block] = []
    private var order: [NSView] = []

    override var isFlipped: Bool { true }

    func setBlocks(_ items: [(view: NSView, height: CGFloat, wrapped: Bool, marginTop: CGFloat)]) {
        for view in order { view.removeFromSuperview() }
        order = []
        blocks = []
        for item in items {
            if item.wrapped {
                blocks.append(.wrapped(item.view as! NSTextField, true, item.marginTop))
            } else {
                blocks.append(.fixed(item.view, item.height, item.marginTop))
            }
            addSubview(item.view)
            order.append(item.view)
            if item.wrapped, let field = item.view as? NSTextField {
                field.isHidden = field.attributedStringValue.length == 0
            }
        }
        needsLayout = true
    }

    /// Скрыть/показать блок (например, строку «Check hidden»).
    func setBlockHidden(_ view: NSView, _ hidden: Bool) {
        view.isHidden = hidden
    }

    override func layout() {
        _ = layoutBlocks(width: bounds.width)
    }

    /// Разложить блоки по заданной ширине; возвращает полную высоту.
    @discardableResult
    func layoutBlocks(width: CGFloat) -> CGFloat {
        let contentWidth = max(0, width - Self.padding.left - Self.padding.right)
        var y = Self.padding.top
        var first = true
        for block in blocks {
            let view: NSView
            let height: CGFloat
            let marginTop: CGFloat
            switch block {
            case .fixed(let v, let h, let m):
                view = v
                height = h
                marginTop = m
            case .wrapped(let field, _, let m):
                view = field
                marginTop = m
                height = field.isHidden
                    ? 0
                    : Self.textHeight(field.attributedStringValue, width: contentWidth)
            }
            if view.isHidden, height == 0 {
                view.frame = NSRect(x: Self.padding.left, y: y, width: contentWidth, height: 0)
                continue
            }
            if !first { y += Self.gap }
            first = false
            y += marginTop
            view.frame = NSRect(x: Self.padding.left, y: y, width: contentWidth, height: height)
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
    private let topBorder = NSView()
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

    /// Заполнить форму значениями настроек.
    func load(_ form: SettingsForm) {
        speechBaseUrl.value = form.speechBaseUrl
        speechApiKey.value = form.speechApiKey
        textBaseUrl.value = form.textBaseUrl
        textApiKey.value = form.textApiKey
        visionBaseUrl.value = form.visionBaseUrl
        visionApiKey.value = form.visionApiKey
        chatModel.value = form.chatModel
        visionModel.value = form.visionModel
        sttModel.value = form.sttModel
        contextLimit.value = form.contextLimit
        languageSelect.setValue(form.normalizedLanguage)
        themeSelect.setValue(form.normalizedTheme)
        fontSize = SettingsForm.clampFont(form.fontSize)
        fontSizeLabel.stringValue = "\(fontSize)px"
        setKeyCheckMessage("", bad: false)
    }

    /// Текущие значения формы (как их прочитал бы Save).
    var form: SettingsForm {
        var result = SettingsForm(settings: AppSettings())
        result.speechBaseUrl = speechBaseUrl.value
        result.speechApiKey = speechApiKey.value
        result.textBaseUrl = textBaseUrl.value
        result.textApiKey = textApiKey.value
        result.visionBaseUrl = visionBaseUrl.value
        result.visionApiKey = visionApiKey.value
        result.chatModel = chatModel.value
        result.visionModel = visionModel.value
        result.sttModel = sttModel.value
        result.language = languageSelect.value
        result.contextLimit = contextLimit.value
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
        topBorder.layer?.backgroundColor = PanelTheme.line.cgColor
        for field in headingFields { field.textColor = PanelTheme.text }
        for field in noteFields { field.textColor = PanelTheme.muted }
        for field in fieldLabels { field.textColor = PanelTheme.text2 }
        for field in [speechBaseUrl, speechApiKey, sttModel, textBaseUrl, textApiKey, chatModel,
                      contextLimit, visionBaseUrl, visionApiKey, visionModel] {
            field.applyTheme()
        }
        for select in [themeSelect, languageSelect] { select.applyTheme() }
        for button in [backButton, fontDownButton, fontUpButton, checkHiddenButton, checkKeysButton, saveButton] {
            button.applyTheme()
        }
        fontSizeLabel.textColor = PanelTheme.text2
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

        topBorder.wantsLayer = true
        topBorder.layer?.backgroundColor = PanelTheme.line.cgColor
        addSubview(topBorder)

        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.documentView = contentView
        addSubview(scrollView)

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
        for field in [speechBaseUrl, speechApiKey, sttModel, textBaseUrl, textApiKey, chatModel,
                      contextLimit, visionBaseUrl, visionApiKey, visionModel] {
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
        contentView.needsLayout = true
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
        typealias Item = (view: NSView, height: CGFloat, wrapped: Bool, marginTop: CGFloat)
        var items: [Item] = []

        func add(_ view: NSView, _ height: CGFloat, wrapped: Bool = false, marginTop: CGFloat = 0) {
            items.append((view, height, wrapped, marginTop))
        }

        func addLabeled(_ title: String, _ control: NSView) {
            let block = labeled(title, control)
            add(block, block.measuredHeight)
        }

        func addHeading(_ text: String, first: Bool = false) {
            let field = heading(text)
            add(
                field,
                ceil(field.attributedStringValue.size().height),
                marginTop: first ? SettingsContentView.firstGroupMarginTop : SettingsContentView.groupMarginTop
            )
        }

        // Appearance
        let backRow = SettingRow()
        backRow.setItems([backButton])
        add(backRow, SettingRow.height)
        addHeading("Appearance", first: true)
        addLabeled("Theme", themeSelect)

        let textSizeRow = SettingRow()
        let rowLabel = NSTextField(labelWithString: "Text size")
        rowLabel.font = PanelTheme.sans(12, weight: .semibold)
        rowLabel.textColor = PanelTheme.text2
        fieldLabels.append(rowLabel)
        textSizeRow.setItems([rowLabel, fontDownButton, fontSizeLabel, fontUpButton])
        add(textSizeRow, SettingRow.height)

        let hiddenRow = SettingRow()
        hiddenRow.setItems([checkHiddenButton])
        add(hiddenRow, SettingRow.height)

        // Language
        addHeading("Language")
        addLabeled("They speak", languageSelect)

        // Servers
        addHeading("Servers")
        add(note("Speech, text and images each use their own server. A blank field keeps the shared Groq URL and key."), 0, wrapped: true)

        addHeading("Speech")
        addLabeled("API base URL", speechBaseUrl)
        addLabeled("API key", speechApiKey)
        addLabeled("Speech-to-text model", sttModel)
        add(
            note("DeepSeek: URL https://api.deepseek.com and the same sk- key as Text. The model field is ignored. Groq still uses /audio/transcriptions and the Whisper name."),
            0,
            wrapped: true
        )

        addHeading("Text")
        addLabeled("API base URL", textBaseUrl)
        addLabeled("API key", textApiKey)
        addLabeled("Chat model", chatModel)
        addLabeled("Context limit per chat", contextLimit)
        add(
            note("Characters each chat can keep. On the model page, take the window in tokens and multiply by 2 for Russian, or by 4 for English. Leave some of that for the answer. Under 4,000 characters stays fast."),
            0,
            wrapped: true
        )

        addHeading("Images")
        addLabeled("API base URL", visionBaseUrl)
        addLabeled("API key", visionApiKey)
        addLabeled("Vision model", visionModel)

        add(SettingsActionsRow(leading: checkKeysButton, trailing: saveButton), SettingsActionsRow.height, marginTop: 4)
        add(keyCheckLabel, 0, wrapped: true)

        contentView.setBlocks(items)
    }

    // MARK: - Раскладка

    override func layout() {
        super.layout()
        let width = bounds.width
        let height = bounds.height

        topBorder.frame = NSRect(x: 0, y: 0, width: width, height: 1)
        scrollView.frame = NSRect(x: 0, y: 1, width: width, height: max(0, height - 1))

        let contentWidth = scrollView.contentSize.width
        let total = contentView.layoutBlocks(width: contentWidth)
        contentView.frame = NSRect(x: 0, y: 0, width: contentWidth, height: total)
    }
}
