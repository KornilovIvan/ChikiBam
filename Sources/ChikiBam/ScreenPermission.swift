import AppKit
import CoreGraphics
import ScreenCaptureKit

/// Разрешение на запись экрана (TCC): проверка, запрос, панель настроек, перезапуск.
enum ScreenPermission {

    /// Есть ли разрешение у текущего процесса (без показа диалога).
    static var isGranted: Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// Показать системный запрос разрешения (диалог появляется один раз).
    @discardableResult
    static func request() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    /// Функциональная проба: удаётся ли получить контент через ScreenCaptureKit.
    /// `true` — захват уже работает, перезапуск не нужен.
    static func probeScreenCapture() async -> Bool {
        do {
            _ = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            return true
        } catch {
            return false
        }
    }

    /// Открыть Privacy & Security → Screen Recording (на macOS 15 — Screen & System Audio Recording).
    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"),
           NSWorkspace.shared.open(url) {
            return
        }
        if let url = URL(string: "x-apple.systempreferences:") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Запустить новый экземпляр приложения после выхода текущего
    /// (вызывающий должен сразу выполнить `NSApp.terminate`).
    static func relaunch() {
        let path = Bundle.main.bundleURL.path
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 0.6; open -n '\(path)'"]
        try? task.run()
    }
}
