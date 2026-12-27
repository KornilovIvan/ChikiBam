import Foundation
import Testing
@testable import ChikiBamCore

@Suite("Info.plist")
struct InfoPlistTests {

    enum FixtureError: Error {
        case unreadable
    }

    private static func loadPlist() throws -> [String: Any] {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // ChikiBamCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // корень пакета
        let url = root.appendingPathComponent("Resources/Info.plist")
        let data = try Data(contentsOf: url)
        guard let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw FixtureError.unreadable
        }
        return plist
    }

    @Test func bundleIdentifier() throws {
        let plist = try Self.loadPlist()
        #expect(plist["CFBundleIdentifier"] as? String == AppInfo.bundleIdentifier)
    }

    @Test func uiElementOnly() throws {
        let plist = try Self.loadPlist()
        #expect(plist["LSUIElement"] as? Bool == true)
    }

    @Test func minimumSystemVersion() throws {
        let plist = try Self.loadPlist()
        #expect(plist["LSMinimumSystemVersion"] as? String == "14.2")
    }

    @Test func usageDescriptions() throws {
        let plist = try Self.loadPlist()
        #expect(plist["NSScreenCaptureUsageDescription"] as? String != nil)
        #expect(plist["NSAudioCaptureUsageDescription"] as? String != nil)
    }

    @Test func iconFile() throws {
        let plist = try Self.loadPlist()
        #expect(plist["CFBundleIconFile"] as? String == "AppIcon")
    }
}
