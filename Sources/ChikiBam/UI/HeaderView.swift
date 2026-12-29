import AppKit
import ChikiBamCore

/// Шапка оверлея (эталон: `header.drag` + `#micbar`, `#stealth-ind`, `.actions`).
///
/// Вся шапка — drag-зона (`performDrag`), кроме кнопок: клик по любому другому
/// подвью начинает перетаскивание окна (аналог `.no-drag` на контролах).
@MainActor
final class HeaderView: NSView {
    let settingsButton = PanelButton(symbol: "gearshape", style: .icon)
    let hideButton = PanelButton(title: "—", style: .icon)
    /// Показать список чатов (видна, когда сайдбар свёрнут; эталон: `.chats-show`).
    let chatsButton = PanelButton(symbol: "sidebar.left", style: .icon)

    private let dot = StatusDotView()
    private let meter = MeterView()
    private let labelField = HeaderView.makeLabel(font: PanelTheme.sans(13, weight: .semibold))
    private let subField = HeaderView.makeLabel(font: PanelTheme.sans(11.5))
    private let timeField = HeaderView.makeLabel(font: PanelTheme.mono(11))
    private let stealthField = HeaderView.makeLabel(font: PanelTheme.sans(11.5))

    /// Ширина под системные кнопки окна (закрыть / zoom) в левом верхнем углу:
    /// их правый край ≈ 61 pt, плюс зазор до точки статуса.
    static let trafficLightsInset: CGFloat = 70

    private var lastSnapshot: Snapshot?
    private var dotLeadingToRoot: NSLayoutConstraint?
    private var dotLeadingToChats: NSLayoutConstraint?
    private var chatsLeading: NSLayoutConstraint?
    private var labelTop: NSLayoutConstraint?
    private var labelCenter: NSLayoutConstraint?
    private var subTop: NSLayoutConstraint?
    private var subBottom: NSLayoutConstraint?
    private var subVisible = false

    private struct Snapshot: Equatable {
        var label: String
        var labelColor: NSColor
        var sub: String
        var subColor: NSColor
        var signal: MicSignal
        var filled: Bool
        var pulses: Bool
        var period: Double
        var lit: [Bool]
        var meterAlpha: CGFloat
        var time: String
        var stealth: String
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        configure()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Состояние

    /// Применить состояние шапки. Повторный вызов с теми же данными ничего не делает.
    func apply(mic: MicState, notice: String, noticeBusy: Bool, stealthText: String, now: Double) {
        let signal = MicStatus.signal(for: mic)
        let accent = PanelTheme.color(for: signal)
        let idle = mic.mode == .off && mic.phase != .transcribing
        let trimmedNotice = notice.trimmed
        let sub = trimmedNotice.isEmpty ? MicStatus.sub(for: mic) : trimmedNotice
        let subColor: NSColor = trimmedNotice.isEmpty
            ? PanelTheme.muted
            : (noticeBusy ? PanelTheme.amber : PanelTheme.text)

        let snapshot = Snapshot(
            label: MicStatus.label(for: mic),
            labelColor: idle ? PanelTheme.text2 : accent,
            sub: sub,
            subColor: subColor,
            signal: signal,
            filled: MicStatus.dotFilled(for: mic),
            pulses: MicStatus.pulses(for: mic),
            period: MicStatus.pulsePeriod(for: mic),
            lit: MicStatus.litBars(for: mic),
            meterAlpha: CGFloat(MicStatus.meterAlpha(for: mic)),
            time: MicStatus.time(for: mic, now: now),
            stealth: stealthText
        )
        guard snapshot != lastSnapshot else { return }
        lastSnapshot = snapshot

        labelField.stringValue = snapshot.label
        labelField.textColor = snapshot.labelColor
        subField.stringValue = snapshot.sub
        subField.textColor = snapshot.subColor
        setSubVisible(!snapshot.sub.isEmpty)
        timeField.stringValue = snapshot.time
        timeField.textColor = accent
        stealthField.stringValue = snapshot.stealth
        stealthField.isHidden = snapshot.stealth.isEmpty
        dot.update(color: accent, filled: snapshot.filled, pulses: snapshot.pulses, period: snapshot.period)
        meter.update(lit: snapshot.lit, color: accent, alpha: snapshot.meterAlpha)
    }

    // Для проверок (`--panel-test`) и будущих шагов.
    var displayedLabel: String { labelField.stringValue }
    var displayedSub: String { subField.stringValue }
    var displayedTime: String { timeField.stringValue }
    var displayedStealth: String { stealthField.stringValue }

    /// Смена темы: кнопки перекрашиваются, подписи получат цвета при следующем `apply`.
    func applyTheme() {
        lastSnapshot = nil
        settingsButton.applyTheme()
        hideButton.applyTheme()
        chatsButton.applyTheme()
    }

    // MARK: - Разметка

    /// Отступ слева под системные кнопки окна: нужен, только когда шапка
    /// упирается в левый край (сайдбар свёрнут).
    func setLeadingInset(_ inset: CGFloat) {
        chatsLeading?.constant = inset
        dotLeadingToRoot?.constant = inset
    }

    /// Вторая строка есть — подпись уходит вверх (две строки), нет — по центру.
    private func setSubVisible(_ visible: Bool) {
        guard visible != subVisible else { return }
        subVisible = visible
        subField.isHidden = !visible
        subTop?.isActive = visible
        subBottom?.isActive = visible
        labelTop?.isActive = visible
        labelCenter?.isActive = !visible
    }

    /// Показать/скрыть кнопку «Show chats» (она сдвигает точку статуса вправо).
    func setChatsButtonVisible(_ visible: Bool) {
        chatsButton.isHidden = !visible
        dotLeadingToRoot?.isActive = !visible
        dotLeadingToChats?.isActive = visible
    }

    private func configure() {
        for view in [chatsButton, dot, labelField, subField, meter, timeField, stealthField, settingsButton, hideButton] as [NSView] {
            addSubview(view)
        }
        stealthField.isHidden = true
        chatsButton.isHidden = true
        chatsButton.toolTip = "Show chats"
        hideButton.toolTip = "Hide"
        settingsButton.toolTip = "Settings"

        let dotLeadingToRoot = dot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12)
        let dotLeadingToChats = dot.leadingAnchor.constraint(equalTo: chatsButton.trailingAnchor, constant: 8)
        let chatsLeading = chatsButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12)
        self.dotLeadingToRoot = dotLeadingToRoot
        self.dotLeadingToChats = dotLeadingToChats
        self.chatsLeading = chatsLeading

        // Две раскладки блока подписи: с второй строкой (подпись сверху) и без неё
        // (подпись ровно по центру шапки). Переключает `setSubVisible(_:)`.
        let labelTop = labelField.topAnchor.constraint(equalTo: topAnchor, constant: 7)
        let labelCenter = labelField.centerYAnchor.constraint(equalTo: centerYAnchor)
        let subTop = subField.topAnchor.constraint(equalTo: labelField.bottomAnchor, constant: 0)
        let subBottom = subField.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -6)
        self.labelTop = labelTop
        self.labelCenter = labelCenter
        self.subTop = subTop
        self.subBottom = subBottom
        subField.leadingAnchor.constraint(equalTo: labelField.leadingAnchor).isActive = true

        NSLayoutConstraint.activate([
            chatsLeading,
            chatsButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            chatsButton.widthAnchor.constraint(equalToConstant: PanelTheme.iconButtonSize.width),
            chatsButton.heightAnchor.constraint(equalToConstant: PanelTheme.iconButtonSize.height),

            dotLeadingToRoot,
            dot.centerYAnchor.constraint(equalTo: centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: PanelTheme.dotSize),
            dot.heightAnchor.constraint(equalToConstant: PanelTheme.dotSize),

            labelField.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 8),

            meter.leadingAnchor.constraint(equalTo: labelField.trailingAnchor, constant: 8),
            meter.centerYAnchor.constraint(equalTo: centerYAnchor),
            meter.widthAnchor.constraint(equalToConstant: PanelTheme.meterSize.width),
            meter.heightAnchor.constraint(equalToConstant: PanelTheme.meterSize.height),

            timeField.leadingAnchor.constraint(equalTo: meter.trailingAnchor, constant: 8),
            timeField.centerYAnchor.constraint(equalTo: centerYAnchor),
            timeField.widthAnchor.constraint(greaterThanOrEqualToConstant: PanelTheme.timeMinWidth),

            stealthField.leadingAnchor.constraint(equalTo: timeField.trailingAnchor, constant: 8),
            stealthField.centerYAnchor.constraint(equalTo: centerYAnchor),

            settingsButton.leadingAnchor.constraint(equalTo: stealthField.trailingAnchor, constant: 8),
            settingsButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            settingsButton.widthAnchor.constraint(equalToConstant: PanelTheme.iconButtonSize.width),
            settingsButton.heightAnchor.constraint(equalToConstant: PanelTheme.iconButtonSize.height),

            hideButton.leadingAnchor.constraint(equalTo: settingsButton.trailingAnchor, constant: 4),
            hideButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            hideButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            hideButton.widthAnchor.constraint(equalToConstant: PanelTheme.iconButtonSize.width),
            hideButton.heightAnchor.constraint(equalToConstant: PanelTheme.iconButtonSize.height),
        ])

        // Стартовое состояние: второй строки нет, подпись по центру шапки.
        subField.isHidden = true
        labelTop.isActive = false
        labelCenter.isActive = true
        // Стартуем как при свёрнутом сайдбаре — с отступом под кнопки окна.
        setLeadingInset(Self.trafficLightsInset)

        // Справа плотная группа метр → таймер → stealth → кнопки; свободное место
        // забирает текстовый блок (как `.mic-text { flex: 1 }` в эталоне).
        timeField.alignment = .right
        timeField.setContentCompressionResistancePriority(.required, for: .horizontal)
        timeField.setContentHuggingPriority(.required, for: .horizontal)
        stealthField.setContentCompressionResistancePriority(.required, for: .horizontal)
        stealthField.setContentHuggingPriority(.required, for: .horizontal)
        meter.setContentHuggingPriority(.required, for: .horizontal)
        labelField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        subField.setContentHuggingPriority(.defaultLow, for: .horizontal)
    }

    private static func makeLabel(font: NSFont) -> NSTextField {
        let field = NSTextField(labelWithString: "")
        field.translatesAutoresizingMaskIntoConstraints = false
        field.font = font
        field.textColor = PanelTheme.muted
        field.lineBreakMode = .byTruncatingTail
        field.maximumNumberOfLines = 1
        field.cell?.usesSingleLineMode = true
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return field
    }

    // MARK: - Перетаскивание (drag-зона)

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Клик по шапке (кроме кнопок) тянет окно; подписи и метр событий мыши не получают.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit is NSButton ? hit : self
    }

    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}
