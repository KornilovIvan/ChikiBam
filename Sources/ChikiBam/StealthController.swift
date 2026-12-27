import AppKit
import ChikiBamCore

/// Управляет «стелс»-настройками окна: click-through (`ignoresMouseEvents`) и прозрачностью (`alphaValue`).
/// UI (индикатор stealth в шапке, шаг 21) подписывается на `onChange`.
@MainActor
final class StealthController {
    private let panel: OverlayPanel
    private let windowState: OverlayWindowState
    private var settings: StealthSettings

    /// Вызывается при каждом изменении настроек (хоткеи подключаются на шаге 8).
    var onChange: ((StealthStatus) -> Void)?

    var status: StealthStatus {
        Self.status(for: settings, message: "")
    }

    init(panel: OverlayPanel, windowState: OverlayWindowState) {
        self.panel = panel
        self.windowState = windowState
        self.settings = StealthSettings(opacity: windowState.opacity)
        applyInitial()
    }

    /// Включить/выключить click-through (хоткей ⌃⌥⌘T, шаг 8).
    func toggleClickThrough() {
        settings = settings.togglingClickThrough()
        apply(message: settings.clickThrough ? "Click-through ON (⌃⌥⌘T to exit)" : "Click-through OFF")
    }

    /// Изменить непрозрачность на шаг 0.1 или на произвольную величину (хоткеи ⌃⌥⌘[ / ⌃⌥⌘], шаг 8).
    func adjustOpacity(by delta: Double) {
        let next = settings.adjustingOpacity(by: delta)
        guard next.opacity != settings.opacity else { return }
        settings = next
        apply(message: "Opacity \(Int((settings.opacity * 100).rounded()))%")
    }

    func setOpacity(_ value: Double) {
        let next = StealthSettings(clickThrough: settings.clickThrough, opacity: value)
        guard next.opacity != settings.opacity else { return }
        settings = next
        apply(message: "Opacity \(Int((settings.opacity * 100).rounded()))%")
    }

    // MARK: - Применение

    private func applyInitial() {
        panel.ignoresMouseEvents = settings.clickThrough
        panel.alphaValue = CGFloat(settings.opacity)
    }

    private func apply(message: String) {
        panel.ignoresMouseEvents = settings.clickThrough
        panel.alphaValue = CGFloat(settings.opacity)
        if settings.clickThrough {
            // Не оставляем клавиатурный фокус у окна, «прозрачного» для мыши.
            panel.resignKey()
        }
        windowState.setOpacity(settings.opacity)
        onChange?(Self.status(for: settings, message: message))
    }

    private static func status(for settings: StealthSettings, message: String) -> StealthStatus {
        StealthStatus(clickThrough: settings.clickThrough, opacity: settings.opacity, message: message)
    }
}
