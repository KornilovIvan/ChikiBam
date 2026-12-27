import Foundation
import ChikiBamCore

/// Единственный экземпляр приложения: lock-файл + распределённые уведомления.
@MainActor
final class SingleInstance {
    private let lock: InstanceLock

    init(directory: URL = AppInfo.dataDirectory) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        lock = InstanceLock(fileURL: directory.appendingPathComponent("instance.lock"))
    }

    /// `true` — этот процесс первый и держит блокировку.
    /// `false` — уже запущен другой экземпляр; ему отправлен запрос «показать окно».
    func claim() -> Bool {
        if lock.tryAcquire() {
            return true
        }
        DistributedNotificationCenter.default().postNotificationName(
            AppNotifications.showOverlay,
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
        return false
    }
}
