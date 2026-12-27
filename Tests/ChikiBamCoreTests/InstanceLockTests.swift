import Foundation
import Testing
@testable import ChikiBamCore

@Suite("InstanceLock")
struct InstanceLockTests {

    private func makeTempLockURL() throws -> (URL, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("chikibam-lock-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (dir, dir.appendingPathComponent("instance.lock"))
    }

    @Test func secondLockFailsWhileFirstIsHeld() throws {
        let (dir, url) = try makeTempLockURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        let first = InstanceLock(fileURL: url)
        let second = InstanceLock(fileURL: url)

        #expect(first.tryAcquire())
        #expect(!second.tryAcquire())

        first.release()
        #expect(second.tryAcquire())
        second.release()
    }

    @Test func acquireIsIdempotent() throws {
        let (dir, url) = try makeTempLockURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        let lock = InstanceLock(fileURL: url)
        #expect(lock.tryAcquire())
        #expect(lock.tryAcquire())
        lock.release()
    }

    @Test func lockFileContainsPID() throws {
        let (dir, url) = try makeTempLockURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        let lock = InstanceLock(fileURL: url)
        #expect(lock.tryAcquire())
        defer { lock.release() }

        let content = try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(content == "\(getpid())")
    }

    @Test func releaseAllowsAnotherInstance() throws {
        let (dir, url) = try makeTempLockURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        let first = InstanceLock(fileURL: url)
        #expect(first.tryAcquire())
        first.release()

        let second = InstanceLock(fileURL: url)
        #expect(second.tryAcquire())
        second.release()
    }
}
