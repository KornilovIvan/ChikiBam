import Foundation

/// Минимальный файловый лог `chikibam.log` (ротация — шаг 27).
public final class AppLog: @unchecked Sendable {
    public static let shared = AppLog()

    private let fileURL: URL
    private let lock = NSLock()

    public init(fileURL: URL = AppInfo.dataDirectory.appendingPathComponent(AppInfo.logFileName)) {
        self.fileURL = fileURL
    }

    /// Дописывает строку с ISO-таймстампом: `[2026-12-27T13:00:00Z] сообщение`.
    public func write(_ message: String) {
        let line = "[\(Self.timestamp())] \(message)\n"
        lock.lock()
        defer { lock.unlock() }
        do {
            let directory = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: fileURL.path) {
                FileManager.default.createFile(atPath: fileURL.path, contents: nil)
            }
            let handle = try FileHandle(forWritingTo: fileURL)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(line.utf8))
        } catch {
            NSLog("ChikiBam: не удалось записать в лог: \(error)")
        }
    }

    private static func timestamp() -> String {
        ISO8601DateFormatter().string(from: Date())
    }
}
