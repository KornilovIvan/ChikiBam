import Testing
@testable import ChikiBamCore

@Suite("AppInfo")
struct AppInfoTests {

    @Test func constants() {
        #expect(AppInfo.bundleIdentifier == "com.chikibam.app")
        #expect(AppInfo.dataDirectory.path.hasSuffix("/Library/Application Support/ChikiBam"))
        #expect(AppInfo.settingsFileName == "settings.json")
        #expect(AppInfo.chatsFileName == "chats.json")
        #expect(AppInfo.windowStateFileName == "window-state.json")
        #expect(AppInfo.logFileName == "chikibam.log")
    }
}
