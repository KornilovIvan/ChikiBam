import Foundation
import Testing
@testable import ChikiBamCore

@Suite("AppLog")
struct AppLogTests {

    private func makeTempLogURL() -> (dir: URL, url: URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("chikibam-log-\(UUID().uuidString)", isDirectory: true)
        return (dir, dir.appendingPathComponent("nested/chikibam.log"))
    }

    @Test func writeAppendsLinesAndCreatesDirectory() throws {
        let (dir, url) = makeTempLogURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        let log = AppLog(fileURL: url)
        log.write("first")
        log.write("second")

        let content = try String(contentsOf: url, encoding: .utf8)
        #expect(content.contains("first"))
        #expect(content.contains("second"))
        #expect(content.split(separator: "\n").count == 2)
    }

    @Test func lineHasTimestampAndMessage() throws {
        let (dir, url) = makeTempLogURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        let log = AppLog(fileURL: url)
        log.write("SHORTCUT NOT AVAILABLE: live ⌃⌥⌘L")

        let content = try String(contentsOf: url, encoding: .utf8)
        #expect(content.hasPrefix("["))
        #expect(content.hasSuffix("] SHORTCUT NOT AVAILABLE: live ⌃⌥⌘L\n"))
    }
}
