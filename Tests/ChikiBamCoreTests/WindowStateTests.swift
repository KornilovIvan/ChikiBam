import CoreGraphics
import Foundation
import Testing
@testable import ChikiBamCore

@Suite("WindowState")
struct WindowStateTests {

    private func makeTempStore() throws -> (dir: URL, store: WindowStateStore) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("chikibam-state-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (dir, WindowStateStore(fileURL: dir.appendingPathComponent("window-state.json")))
    }

    @Test func saveThenLoadRoundTrip() throws {
        let (dir, store) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let state = WindowState(frame: WindowFrame(x: 640, y: 320, width: 780, height: 460), opacity: 0.7)
        try store.save(state)

        #expect(store.load() == state)
    }

    @Test func loadReturnsNilWhenFileIsMissing() throws {
        let (dir, store) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        #expect(store.load() == nil)
    }

    @Test func loadReturnsNilOnCorruptJSON() throws {
        let (dir, store) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        try Data("{ not json".utf8).write(to: dir.appendingPathComponent("window-state.json"))
        #expect(store.load() == nil)
    }

    @Test func savedFileHasExpectedSchema() throws {
        let (dir, store) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        try store.save(WindowState(frame: WindowFrame(x: 1, y: 2, width: 3, height: 4), opacity: 1))
        let data = try Data(contentsOf: dir.appendingPathComponent("window-state.json"))
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]

        #expect(json?["version"] as? Int == WindowState.currentVersion)
        #expect(json?["opacity"] as? Double == 1)
        let frame = json?["frame"] as? [String: Any]
        #expect(frame?["x"] as? Double == 1)
        #expect(frame?["y"] as? Double == 2)
        #expect(frame?["width"] as? Double == 3)
        #expect(frame?["height"] as? Double == 4)
    }

    @Test func saveCreatesMissingDirectory() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("chikibam-state-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = WindowStateStore(fileURL: dir.appendingPathComponent("nested/window-state.json"))
        try store.save(WindowState(frame: WindowFrame(x: 0, y: 0, width: 240, height: 160)))

        #expect(store.load() != nil)
    }

    @Test func windowFrameRoundTripsCGRect() {
        let rect = CGRect(x: 10.5, y: 20.5, width: 300, height: 200)
        #expect(WindowFrame(rect).rect == rect)
    }

    @Test func chatsOpenDefaultsTrueForOldFiles() throws {
        // Старый window-state.json без `chatsOpen` читается, список чатов открыт.
        let json = """
        {"version": 1, "frame": {"x": 1, "y": 2, "width": 3, "height": 4}, "opacity": 0.5}
        """
        let state = try JSONDecoder().decode(WindowState.self, from: Data(json.utf8))
        #expect(state.chatsOpen == true)
        #expect(state.opacity == 0.5)
        #expect(state.frame == WindowFrame(x: 1, y: 2, width: 3, height: 4))

        // Свёрнутый список сохраняется и читается обратно.
        let collapsed = WindowState(
            frame: WindowFrame(x: 1, y: 2, width: 3, height: 4),
            opacity: 1,
            chatsOpen: false
        )
        let data = try JSONEncoder().encode(collapsed)
        let decoded = try JSONDecoder().decode(WindowState.self, from: data)
        #expect(decoded == collapsed)
        #expect(decoded.chatsOpen == false)
    }
}
