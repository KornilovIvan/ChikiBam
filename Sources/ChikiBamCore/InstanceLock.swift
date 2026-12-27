import Foundation

/// Эксклюзивная неблокирующая блокировка файла (flock) для контроля единственного экземпляра.
public final class InstanceLock {
    private let path: String
    private var fd: Int32 = -1

    public init(fileURL: URL) {
        self.path = fileURL.path
    }

    /// Пытается взять блокировку без ожидания. `true` — блокировка наша.
    public func tryAcquire() -> Bool {
        if fd >= 0 { return true }
        let descriptor = open(path, O_CREAT | O_RDWR, 0o644)
        guard descriptor >= 0 else { return false }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            close(descriptor)
            return false
        }
        fd = descriptor
        // PID в файле — для диагностики.
        _ = ftruncate(fd, 0)
        let pid = "\(getpid())\n"
        _ = pid.withCString { write(fd, $0, strlen($0)) }
        return true
    }

    public func release() {
        guard fd >= 0 else { return }
        _ = flock(fd, LOCK_UN)
        close(fd)
        fd = -1
    }

    deinit {
        release()
    }
}
