import AppKit
import ChikiBamCore

/// Точка входа в жизненный цикл приложения. UI (панель-оверлей) появится на следующих шагах.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {

    private let singleInstance = SingleInstance()
    private var panel: NSPanel?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Второй экземпляр просит первый показать окно и сразу выходит.
        guard singleInstance.claim() else {
            exit(EXIT_SUCCESS)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Приложение — фоновый оверлей: без иконки в Dock и без главного меню.
        NSApp.setActivationPolicy(.accessory)
        observeShowRequests()
        showPanel()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    // MARK: - Панель (пустая заглушка; настоящий оверлей — шаг 4)

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 280),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        panel.title = "ChikiBam"
        panel.center()
        return panel
    }

    private func showPanel() {
        if panel == nil {
            panel = makePanel()
        }
        panel?.makeKeyAndOrderFront(nil)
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
