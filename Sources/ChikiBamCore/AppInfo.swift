import Foundation

/// Общие константы приложения: имена, пути, версия.
public enum AppInfo {
    public static let name = "ChikiBam"
    public static let bundleIdentifier = "com.chikibam.app"
    public static let version = "0.1.0"

    /// `~/Library/Application Support/ChikiBam/`
    public static var dataDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(name, isDirectory: true)
    }

    public static let settingsFileName = "settings.json"
    public static let chatsFileName = "chats.json"
    public static let windowStateFileName = "window-state.json"
    public static let logFileName = "chikibam.log"
    /// Ключи API для ad-hoc (dev) сборок; в подписанном релизе — Keychain.
    public static let keysFileName = "keys.json"
}
