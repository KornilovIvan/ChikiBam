import AppKit
import ChikiBamCore

/// Обвязка состояния окна: восстановление фрейма, подгонка под экраны, сохранение с задержкой.
@MainActor
final class OverlayWindowState {
    private let panel: OverlayPanel
    private let store: WindowStateStore

    private var saveTimer: Timer?
    private var lastSavedState: WindowState?

    /// Непрозрачность окна; применяется и сохраняется через `StealthController`.
    private(set) var opacity: Double = 1
    /// Боковая панель чатов открыта (эталон: `localStorage.chatsOpen`).
    private(set) var chatsOpen: Bool = true

    init(panel: OverlayPanel, store: WindowStateStore = WindowStateStore()) {
        self.panel = panel
        self.store = store
    }

    /// Восстанавливает фрейм из `window-state.json` или ставит стартовый:
    /// правый верх экрана, на котором курсор (иначе первый).
    func restoreOrPlaceInitial(screens: [NSScreen] = NSScreen.screens) {
        let visibleFrames = screens.map(\.visibleFrame)

        if let saved = store.load() {
            opacity = saved.opacity
            chatsOpen = saved.chatsOpen
            let frame = OverlayGeometry.restoredFrame(saved.frame.rect, in: visibleFrames)
            panel.setFrame(frame, display: false)
        } else if let screen = Self.screenUnderCursor(screens) ?? screens.first {
            let frame = OverlayGeometry.initialFrame(visibleFrame: screen.visibleFrame)
            panel.setFrame(frame, display: false)
        }

        lastSavedState = currentState()
    }

    /// Клампит окно в видимую область подходящего экрана (при смене/отключении дисплеев, после сна).
    func fitToVisibleScreens(screens: [NSScreen] = NSScreen.screens) {
        let frame = panel.frame
        let fitted = OverlayGeometry.restoredFrame(frame, in: screens.map(\.visibleFrame))
        guard fitted != frame else { return }
        panel.setFrame(fitted, display: true)
        scheduleSave()
    }

    /// Сдвиг окна хоткеями по 40 px с клампом в видимую область (стрелка вверх → dy = +40).
    func moveBy(dx: CGFloat, dy: CGFloat, screens: [NSScreen] = NSScreen.screens) {
        let frame = panel.frame
        let moved = OverlayGeometry.moved(frame, dx: dx, dy: dy, in: screens.map(\.visibleFrame))
        guard moved != frame else { return }
        panel.setFrame(moved, display: true)
        scheduleSave()
    }

    /// Обновить непрозрачность и сохранить состояние (с задержкой).
    func setOpacity(_ value: Double) {
        guard value != opacity else { return }
        opacity = value
        scheduleSave()
    }

    /// Запомнить, свернут ли список чатов.
    func setChatsOpen(_ open: Bool) {
        guard open != chatsOpen else { return }
        chatsOpen = open
        scheduleSave()
    }

    /// Перезаписать `window-state.json` с задержкой 500 мс (как в эталоне) — при перетаскивании/ресайзе/смене opacity.
    func scheduleSave() {
        saveTimer?.invalidate()
        let timer = Timer(timeInterval: 0.5, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.saveNow()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        saveTimer = timer
    }

    /// Немедленно сохранить (на выходе из приложения).
    func flushSave() {
        saveTimer?.invalidate()
        saveTimer = nil
        saveNow()
    }

    private func saveNow() {
        let state = currentState()
        guard state != lastSavedState else { return }
        do {
            try store.save(state)
            lastSavedState = state
        } catch {
            NSLog("ChikiBam: не удалось сохранить window-state.json: \(error)")
        }
    }

    private func currentState() -> WindowState {
        WindowState(frame: WindowFrame(panel.frame), opacity: opacity, chatsOpen: chatsOpen)
    }

    private static func screenUnderCursor(_ screens: [NSScreen]) -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return screens.first { $0.frame.contains(mouse) }
    }
}
