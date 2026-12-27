import Testing
@testable import ChikiBamCore

@Suite("AppInfo")
struct AppInfoTests {

    @Test func bundleIdentifier() {
        #expect(AppInfo.bundleIdentifier == "com.chikibam.app")
    }

    @Test func dataDirectoryPath() {
        let path = AppInfo.dataDirectory.path
        #expect(path.hasSuffix("/Library/Application Support/ChikiBam"), "неожиданный путь данных: \(path)")
    }

    @Test func fileNames() {
        #expect(AppInfo.settingsFileName == "settings.json")
        #expect(AppInfo.chatsFileName == "chats.json")
        #expect(AppInfo.windowStateFileName == "window-state.json")
        #expect(AppInfo.logFileName == "chikibam.log")
    }
}
