import AppKit
import ChikiBamCore

/// Точка входа в жизненный цикл приложения. UI (панель-оверлей) появится на следующих шагах.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {

    private let singleInstance = SingleInstance()
    private var panel: OverlayPanel?
    private var windowState: OverlayWindowState?
    private var stealth: StealthController?
    private var hotkeys: HotkeyCenter?
    private var screenPermission: ScreenPermissionController?
    private let screenshotService = ScreenshotService()
    private var stealthCheck: StealthCheckController?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Второй экземпляр просит первый показать окно и сразу выходит.
        guard singleInstance.claim() else {
            exit(EXIT_SUCCESS)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Приложение — фоновый оверлей: без иконки в Dock и без главного меню.
        NSApp.setActivationPolicy(.accessory)
        installEditMenu()
        observeShowRequests()
        observeSystemChanges()
        registerHotkeys()

        // Оверлей показываем после онбординга разрешения на запись экрана.
        let permission = ScreenPermissionController { [weak self] in
            self?.showPanel()
            self?.runStealthCheckOnStart()
        }
        screenPermission = permission
        permission.start()
    }

    /// Временный запуск StealthCheck при старте (кнопка в UI появится на шаге 26).
    private func runStealthCheckOnStart() {
        guard let panel else { return }
        let check = StealthCheckController()
        stealthCheck = check
        Task { await check.run(panel: panel) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotkeys?.unregisterAll()
        windowState?.flushSave()
    }

    // MARK: - Горячие клавиши

    private func registerHotkeys() {
        let center = HotkeyCenter { [weak self] action in
            self?.handleHotkey(action)
        }
        center.register(HotkeyDefaults.bindings)
        hotkeys = center
    }

    private func handleHotkey(_ action: HotkeyAction) {
        AppLog.shared.write("hotkey: \(action.rawValue)")
        switch action {
        case .toggleOverlay:
            toggleOverlay()
        case .focusInput:
            showPanel()
            panel?.focus()
        case .clickThrough:
            stealth?.toggleClickThrough()
        case .opacityDown:
            stealth?.adjustOpacity(by: -StealthSettings.opacityStep)
        case .opacityUp:
            stealth?.adjustOpacity(by: StealthSettings.opacityStep)
        case .moveUp:
            windowState?.moveBy(dx: 0, dy: 40)
        case .moveDown:
            windowState?.moveBy(dx: 0, dy: -40)
        case .moveLeft:
            windowState?.moveBy(dx: -40, dy: 0)
        case .moveRight:
            windowState?.moveBy(dx: 40, dy: 0)
        case .quit:
            NSApp.terminate(nil)
        case .screenshot:
            captureScreenshot()
        case .live, .recordNow, .clear:
            // Эти действия появятся на шагах 18/19/22 — пока только фиксируем в логе.
            break
        }
    }

    /// ⌃⌥⌘S: снять экран и записать результат в лог (отправка на vision — шаг 17).
    private func captureScreenshot() {
        Task {
            do {
                let shot = try await screenshotService.captureForQuestion()
                AppLog.shared.write(
                    "screenshot: \(shot.pixelWidth)×\(shot.pixelHeight) \(shot.sourceDescription), \(shot.jpegData.count) bytes"
                )
            } catch {
                AppLog.shared.write("screenshot failed: \(error)")
            }
        }
    }

    private func toggleOverlay() {
        guard let panel else { return }
        if panel.isVisible {
            panel.hide()
        } else {
            panel.show()
        }
    }

    // MARK: - Панель-оверлей

    private func showPanel() {
        if panel == nil {
            let panel = OverlayPanel()
            let state = OverlayWindowState(panel: panel)
            state.restoreOrPlaceInitial()
            let stealth = StealthController(panel: panel, windowState: state)
            self.panel = panel
            self.windowState = state
            self.stealth = stealth
            observeWindowChanges(panel)
        }
        panel?.show()
    }

    /// Перетаскивание/ресайз окна → сохраняем состояние с задержкой.
    private func observeWindowChanges(_ panel: OverlayPanel) {
        let center = NotificationCenter.default
        center.addObserver(
            self,
            selector: #selector(handleWindowMovedOrResized(_:)),
            name: NSWindow.didMoveNotification,
            object: panel
        )
        center.addObserver(
            self,
            selector: #selector(handleWindowMovedOrResized(_:)),
            name: NSWindow.didResizeNotification,
            object: panel
        )
    }

    @objc private nonisolated func handleWindowMovedOrResized(_ notification: Notification) {
        Task { @MainActor [weak self] in
            self?.windowState?.scheduleSave()
        }
    }

    // MARK: - Скрытое меню Edit (чтобы работали ⌘C/⌘V в полях)

    /// У .accessory-приложения нет меню-бара, но ⌘C/⌘V/⌘X/⌘A/⌘Z обрабатываются главным меню —
    /// поэтому ставим скрытое меню с пунктами Edit.
    private func installEditMenu() {
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let editItem = NSMenuItem()
        editItem.submenu = editMenu
        let mainMenu = NSMenu()
        mainMenu.addItem(editItem)
        NSApp.mainMenu = mainMenu
    }

    // MARK: - Смена конфигурации дисплеев и пробуждение

    private func observeSystemChanges() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleSystemChange(_:)),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleSystemChange(_:)),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
    }

    @objc private nonisolated func handleSystemChange(_ notification: Notification) {
        Task { @MainActor [weak self] in
            // Zoom/ScreenCaptureKit сбрасывают sharingType при смене окружения — переприменяем.
            self?.panel?.pinOverlay()
            // При смене/отключении дисплеев окно может оказаться вне экрана — подгоняем.
            self?.windowState?.fitToVisibleScreens()
        }
    }

    // MARK: - Запрос «показать окно» от второго экземпляра

    private func observeShowRequests() {
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleShowRequest(_:)),
            name: AppNotifications.showOverlay,
            object: nil,
            suspensionBehavior: .deliverImmediately
        )
    }

    @objc private nonisolated func handleShowRequest(_ notification: Notification) {
        Task { @MainActor [weak self] in
            self?.showPanel()
        }
    }
}
