import AppKit
import ChikiBamCore

/// Поле ввода с рамкой и подсветкой фокуса (эталон: `footer input`).
@MainActor
final class InputField: NSTextField {
    var onFocusChange: ((Bool) -> Void)?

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
}

/// Нижняя панель (эталон: `footer.no-drag`): Live / Send screen / Add context /
/// Questions, поле ввода и Send. Enter — отправить, Esc — снять фокус.
@MainActor
final class InputBarView: NSView, NSTextFieldDelegate {
    let liveButton = PanelButton(title: "◉ Live", style: .ctl)
    let screenButton = PanelButton(title: "🖥 Send screen", style: .ctl)
    let contextButton = PanelButton(title: "Add context", style: .ctl)
    let questionsButton = PanelButton(title: "Questions", style: .ctl)
    let sendButton = PanelButton(title: "Send", style: .primary)

    var onSend: (() -> Void)?
    var onSendScreen: (() -> Void)?
    var onToggleLive: (() -> Void)?
    var onContext: (() -> Void)?
    var onQuestions: (() -> Void)?
    var onTextChange: (() -> Void)?

    private let separator = NSView()
    private let fieldBox = NSView()
    private let field = InputField()
    private var compact = false
    private var contextCollapse: NSLayoutConstraint?
    private var questionsCollapse: NSLayoutConstraint?

    var text: String { field.stringValue }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        configure()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - API

    func update(_ state: InputBarState) {
        sendButton.setTitleText(state.sendTitle)
        sendButton.isEnabled = state.canSend
        liveButton.setTitleText("◉ " + state.liveTitle)
        liveButton.setOn(state.liveHighlighted)
    }

    func clearText() {
        field.stringValue = ""
    }

    func setText(_ value: String) {
        field.stringValue = value
    }

    /// Фокус в поле ввода (хоткей ⌃⌥⌘I).
    func focusField() {
        window?.makeFirstResponder(field)
    }

    /// Стоит ли курсор в поле (для проверок и будущего UI).
    var isFieldFocused: Bool { field.currentEditor() != nil }

    /// Перечитать цвета текущей темы.
    func applyTheme() {
        separator.layer?.backgroundColor = PanelTheme.line.cgColor
        fieldBox.layer?.backgroundColor = PanelTheme.sunken.cgColor
        fieldBox.layer?.borderColor = (isFieldFocused ? PanelTheme.accent : PanelTheme.line).cgColor
        field.textColor = PanelTheme.text
        field.placeholderAttributedString = NSAttributedString(
            string: InputBarState.placeholder,
            attributes: [
                .font: PanelTheme.sans(13.5),
                .foregroundColor: PanelTheme.muted,
            ]
        )
        for button in [liveButton, screenButton, contextButton, questionsButton, sendButton] {
            button.applyTheme()
        }
    }

    // MARK: - Разметка

    private func configure() {
        separator.translatesAutoresizingMaskIntoConstraints = false
        separator.wantsLayer = true
        separator.layer?.backgroundColor = PanelTheme.line.cgColor
        addSubview(separator)

        fieldBox.translatesAutoresizingMaskIntoConstraints = false
        fieldBox.wantsLayer = true
        fieldBox.layer?.cornerRadius = 10
        fieldBox.layer?.backgroundColor = PanelTheme.sunken.cgColor
        fieldBox.layer?.borderWidth = 1
        fieldBox.layer?.borderColor = PanelTheme.line.cgColor

        field.translatesAutoresizingMaskIntoConstraints = false
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = PanelTheme.sans(13.5)
        field.textColor = PanelTheme.text
        field.isEditable = true
        field.isSelectable = true
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.placeholderAttributedString = NSAttributedString(
            string: InputBarState.placeholder,
            attributes: [
                .font: PanelTheme.sans(13.5),
                .foregroundColor: PanelTheme.muted,
            ]
        )
        field.delegate = self
        field.onFocusChange = { [weak self] focused in self?.setFieldFocused(focused) }
        fieldBox.addSubview(field)

        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: fieldBox.leadingAnchor, constant: 12),
            field.trailingAnchor.constraint(equalTo: fieldBox.trailingAnchor, constant: -12),
            field.centerYAnchor.constraint(equalTo: fieldBox.centerYAnchor),
            fieldBox.heightAnchor.constraint(equalToConstant: PanelTheme.controlHeight),
        ])

        // Ряд кнопок и поля — цепочка ограничений без NSStackView: на минимальной
        // ширине окна (240 px) поле сжимается первым, затем кнопки (reference
        // просто обрезает ряд).
        for view in [liveButton, screenButton, contextButton, questionsButton, fieldBox, sendButton] as [NSView] {
            addSubview(view)
        }

        let centerY = bottomAnchor
        NSLayoutConstraint.activate([
            separator.topAnchor.constraint(equalTo: topAnchor),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1),

            liveButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            screenButton.leadingAnchor.constraint(equalTo: liveButton.trailingAnchor, constant: 6),
            contextButton.leadingAnchor.constraint(equalTo: screenButton.trailingAnchor, constant: 6),
            questionsButton.leadingAnchor.constraint(equalTo: contextButton.trailingAnchor, constant: 6),
            fieldBox.leadingAnchor.constraint(equalTo: questionsButton.trailingAnchor, constant: 6),
            sendButton.leadingAnchor.constraint(equalTo: fieldBox.trailingAnchor, constant: 6),
            sendButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),

            liveButton.centerYAnchor.constraint(equalTo: centerY, constant: -26),
            screenButton.centerYAnchor.constraint(equalTo: centerY, constant: -26),
            contextButton.centerYAnchor.constraint(equalTo: centerY, constant: -26),
            questionsButton.centerYAnchor.constraint(equalTo: centerY, constant: -26),
            fieldBox.centerYAnchor.constraint(equalTo: centerY, constant: -26),
            sendButton.centerYAnchor.constraint(equalTo: centerY, constant: -26),
        ])

        // Поле сжимается первым (как `footer input { flex: 1; min-width: 0 }`)
        // кнопки — только в крайнем случае; при узком окне лишние кнопки прячутся.
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(200), for: .horizontal)
        fieldBox.setContentHuggingPriority(.defaultLow, for: .horizontal)
        fieldBox.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(200), for: .horizontal)
        for button in [liveButton, screenButton, contextButton, questionsButton, sendButton] {
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(250), for: .horizontal)
        }
        contextCollapse = contextButton.widthAnchor.constraint(equalToConstant: 0)
        questionsCollapse = questionsButton.widthAnchor.constraint(equalToConstant: 0)

        liveButton.onClick = { [weak self] in self?.onToggleLive?() }
        screenButton.onClick = { [weak self] in self?.onSendScreen?() }
        contextButton.onClick = { [weak self] in self?.onContext?() }
        questionsButton.onClick = { [weak self] in self?.onQuestions?() }
        sendButton.onClick = { [weak self] in self?.onSend?() }
    }

    private func setFieldFocused(_ focused: Bool) {
        fieldBox.layer?.borderColor = (focused ? PanelTheme.accent : PanelTheme.line).cgColor
    }

    /// Компактный вид для узкого окна: прячем «Add context»/«Questions»,
    /// от «Send screen» оставляем иконку, чтобы все рабочие кнопки остались видны.
    override func layout() {
        super.layout()
        let shouldCompact = bounds.width < PanelTheme.inputCompactThreshold
        guard shouldCompact != compact else { return }
        compact = shouldCompact
        screenButton.setTitleText(compact ? "🖥" : "🖥 Send screen")
        contextButton.isHidden = compact
        questionsButton.isHidden = compact
        if compact {
            contextCollapse?.isActive = true
            questionsCollapse?.isActive = true
        } else {
            contextCollapse?.isActive = false
            questionsCollapse?.isActive = false
        }
        needsLayout = true
    }

    // MARK: - Ввод (Enter — отправить, Esc — снять фокус)

    func controlTextDidChange(_ obj: Notification) {
        onTextChange?()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            onSend?()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            window?.makeFirstResponder(nil)
            return true
        }
        return false
    }
}
