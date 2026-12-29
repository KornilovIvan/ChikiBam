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
            styleMask: [
                .titled, .closable, .miniaturizable, .resizable,
                .nonactivatingPanel, .fullSizeContentView
            ],
            backing: .buffered,
            defer: false
        )
        configure()

        // contentView собирает AppDelegate на шаге 22: PanelRootView
        // (шапка-drag + контент + нижняя панель).
    }

    private func configure() {
        // Заголовок не рисуем: окно остаётся оверлеем, а в левом верхнем углу
        // видны системные кнопки (красная прячет панель, зелёная — zoom).
        // Жёлтую прячем: приложению без Dock-иконки сворачиваться некуда.
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        title = ""
        titlebarSeparatorStyle = .none
        standardWindowButton(.miniaturizeButton)?.isHidden = true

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

    /// Красная кнопка не закрывает окно (приложение живёт без Dock-иконки,
    /// панель — его единственное окно), а прячет её; вернуть — хоткей ⌃⌥Space.
    override func performClose(_ sender: Any?) {
        hide()
    }
}
