import AppKit
import ChikiBamCore

/// Неактивирующая безрамочная панель-оверлей.
/// Видна на всех Space и поверх полноэкранных приложений, но не забирает активацию у приложения под ней;
/// не попадает в запись экрана и шаринг (`sharingType = .none`).
final class OverlayPanel: NSPanel {

    static let overlayCollectionBehavior: NSWindow.CollectionBehavior = [
        .canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle
    ]

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(
            contentRect: NSRect(origin: .zero, size: OverlayGeometry.defaultSize),
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: false
        )
        configure()

        // Временная drag-зона на всё окно; на шаге 21 её заменит шапка Header.
        let dragView = DragAreaView(frame: NSRect(origin: .zero, size: OverlayGeometry.defaultSize))
        dragView.autoresizingMask = [.width, .height]
        contentView = dragView
    }

    private func configure() {
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        minSize = OverlayGeometry.minSize
        pinOverlay(level: .statusBar)
    }

    /// Закрепляет оверлей: уровень окна, поведение на всех Space и поверх фуллскрина,
    /// невидимость при записи/шаринге.
    ///
    /// Порядок важен: `sharingType = .none` ставится последним — Zoom и ScreenCaptureKit
    /// сбрасывают его при смене уровня. Вызывать при показе, смене уровня, смене конфигурации
    /// дисплеев и после сна.
    ///
    /// - Parameter level: новый уровень окна; `nil` — переприменить защиту на текущем уровне.
    func pinOverlay(level: NSWindow.Level? = nil) {
        if let level {
            self.level = level
        }
        collectionBehavior = Self.overlayCollectionBehavior
        sharingType = .none
    }

    /// Сменить уровень окна с повторным применением защиты.
    func setOverlayLevel(_ level: NSWindow.Level) {
        pinOverlay(level: level)
    }

    /// Показать панель, не активируя приложение и не забирая фокус (аналог Electron `showInactive`).
    func show() {
        pinOverlay()
        orderFrontRegardless()
    }

    /// Синоним `show()` для паритета с Electron-эталоном.
    func showInactive() {
        show()
    }

    /// Сделать панель key (фокус ввода) без активации приложения.
    func focus() {
        makeKey()
    }

    func hide() {
        orderOut(nil)
    }
}
