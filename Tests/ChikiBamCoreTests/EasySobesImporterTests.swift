import Foundation
import Testing
@testable import ChikiBamCore

@Suite("EasySobesImporter")
struct EasySobesImporterTests {

    private func makeTempDir(_ tag: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("chikibam-import-\(tag)-\(UUID().uuidString)", isDirectory: true)
    }

    private func write(_ object: Any, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted]).write(to: url)
    }

    private func writeChats(_ payload: ChatsPayload, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(payload).write(to: url)
    }

    @Test("Импортирует настройки, ключи, чаты и заметку профиля")
    func importsEverything() throws {
        let ours = makeTempDir("ours")
        let legacy = makeTempDir("legacy")
        defer {
            try? FileManager.default.removeItem(at: ours)
            try? FileManager.default.removeItem(at: legacy)
        }

        try write([
            "baseUrl": "https://api.groq.com/openai/v1",
            "apiKey": "gsk_old",
            "speechBaseUrl": "https://api.deepseek.com",
            "speechApiKey": "sk-speech",
            "textBaseUrl": "https://api.deepseek.com",
            "textApiKey": "sk-text",
            "visionBaseUrl": "https://api.deepseek.com",
            "visionApiKey": "sk-vision",
            "chatModel": "deepseek-flash",
            "contextLimit": 40_000,
            "language": "ru",
            "profile": ["name": "Ivan", "role": "Go"],
        ], to: legacy.appendingPathComponent(AppInfo.settingsFileName))

        try writeChats(ChatsPayload(activeId: "c1", chats: [
            Chat(
                id: "c1", title: "Interview", updatedAt: 1000, summary: "sum",
                messages: [ChatMessage(kind: .bot, text: "hi")],
                turns: [ChatTurn(text: "Q?")],
                context: ""
            ),
            Chat(id: "c2", title: "Another", updatedAt: 900, context: "own notes"),
        ]), to: legacy.appendingPathComponent(AppInfo.chatsFileName))

        let keyStore = MemoryAPIKeyStore()
        let summary = EasySobesImporter.importIfNeeded(
            dataDirectory: ours,
            legacyDirectory: legacy,
            keyStore: keyStore,
            now: 5000
        )
        #expect(summary.didImport)
        #expect(summary.chats == 2)
        #expect(summary.keys == 3)
        #expect(keyStore.keys == APIKeys(speech: "sk-speech", text: "sk-text", vision: "sk-vision"))

        let mySettings = SettingsStore(
            fileURL: ours.appendingPathComponent(AppInfo.settingsFileName),
            keyStore: keyStore
        ).load()
        #expect(mySettings.importedFromEasySobes)
        #expect(mySettings.chatModel == "deepseek-flash")
        #expect(mySettings.contextLimit == 40_000)
        #expect(mySettings.language == "ru")
        #expect(mySettings.speechBaseUrl == "https://api.deepseek.com")
        #expect(mySettings.speechApiKey == "sk-speech")

        let myChats = ChatsStore(
            fileURL: ours.appendingPathComponent(AppInfo.chatsFileName),
            contextLimit: { 40_000 }
        ).load()
        #expect(myChats.activeId == "c1")
        #expect(myChats.chats.count == 2)
        #expect(myChats.chats[0].context == "Name: Ivan\nInterviewing for: Go")
        #expect(myChats.chats[1].context == "own notes")

        // Файл настроек ключей не содержит.
        let json = try #require(
            try JSONSerialization.jsonObject(
                with: Data(contentsOf: ours.appendingPathComponent(AppInfo.settingsFileName))
            ) as? [String: Any]
        )
        #expect(json["speechApiKey"] == nil)
        #expect(json["apiKey"] == nil)
        #expect(json["importedFromEasySobes"] as? Bool == true)
        #expect(json["version"] as? Int == 1)
    }

    @Test("Повторный запуск не переимпортирует")
    func noReimport() throws {
        let ours = makeTempDir("ours")
        let legacy = makeTempDir("legacy")
        defer {
            try? FileManager.default.removeItem(at: ours)
            try? FileManager.default.removeItem(at: legacy)
        }
        try write(["apiKey": "gsk_old"], to: legacy.appendingPathComponent(AppInfo.settingsFileName))

        let keyStore = MemoryAPIKeyStore()
        let first = EasySobesImporter.importIfNeeded(dataDirectory: ours, legacyDirectory: legacy, keyStore: keyStore)
        #expect(first.didImport)

        let second = EasySobesImporter.importIfNeeded(dataDirectory: ours, legacyDirectory: legacy, keyStore: keyStore)
        #expect(second.didImport == false)
        #expect(second.reason == "already has data")
    }

    @Test("Нет данных EasySobes — ничего не делаем")
    func noLegacyData() throws {
        let ours = makeTempDir("ours")
        let legacy = makeTempDir("legacy")
        defer {
            try? FileManager.default.removeItem(at: ours)
            try? FileManager.default.removeItem(at: legacy)
        }
        let summary = EasySobesImporter.importIfNeeded(
            dataDirectory: ours,
            legacyDirectory: legacy,
            keyStore: MemoryAPIKeyStore()
        )
        #expect(summary.didImport == false)
        #expect(summary.reason == "no EasySobes data")
        #expect(!FileManager.default.fileExists(atPath: ours.appendingPathComponent(AppInfo.settingsFileName).path))
    }

    @Test("Свои данные уже есть — импорт не выполняется")
    func skipWhenOursExist() throws {
        let ours = makeTempDir("ours")
        let legacy = makeTempDir("legacy")
        defer {
            try? FileManager.default.removeItem(at: ours)
            try? FileManager.default.removeItem(at: legacy)
        }
        try write(["apiKey": "gsk_old"], to: legacy.appendingPathComponent(AppInfo.settingsFileName))
        try write([String: Any](), to: ours.appendingPathComponent(AppInfo.settingsFileName))

        let summary = EasySobesImporter.importIfNeeded(
            dataDirectory: ours,
            legacyDirectory: legacy,
            keyStore: MemoryAPIKeyStore()
        )
        #expect(summary.didImport == false)
        #expect(summary.reason == "already has data")
    }

    @Test("Только настройки без чатов — чатовый файл не создаётся")
    func settingsOnly() throws {
        let ours = makeTempDir("ours")
        let legacy = makeTempDir("legacy")
        defer {
            try? FileManager.default.removeItem(at: ours)
            try? FileManager.default.removeItem(at: legacy)
        }
        try write(["apiKey": "gsk_old", "language": "en"], to: legacy.appendingPathComponent(AppInfo.settingsFileName))

        let keyStore = MemoryAPIKeyStore()
        let summary = EasySobesImporter.importIfNeeded(dataDirectory: ours, legacyDirectory: legacy, keyStore: keyStore)
        #expect(summary.didImport)
        #expect(summary.chats == 0)
        #expect(summary.keys == 3)
        #expect(!FileManager.default.fileExists(atPath: ours.appendingPathComponent(AppInfo.chatsFileName).path))

        let settings = SettingsStore(
            fileURL: ours.appendingPathComponent(AppInfo.settingsFileName),
            keyStore: keyStore
        ).load()
        #expect(settings.language == "en")
        #expect(settings.importedFromEasySobes)
    }

    @Test("Старые чаты без полей не роняют импорт, лишние отрезаются")
    func tolerantLegacyChats() throws {
        let ours = makeTempDir("ours")
        let legacy = makeTempDir("legacy")
        defer {
            try? FileManager.default.removeItem(at: ours)
            try? FileManager.default.removeItem(at: legacy)
        }
        try write(["apiKey": "gsk_old"], to: legacy.appendingPathComponent(AppInfo.settingsFileName))

        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        let legacyChats: [String: Any] = [
            "chats": [
                ["id": "ok", "title": "Kept", "messages": [["kind": "weird", "text": "x"]]],
                ["title": "no id"],
            ],
        ]
        try write(legacyChats, to: legacy.appendingPathComponent(AppInfo.chatsFileName))

        let keyStore = MemoryAPIKeyStore()
        let summary = EasySobesImporter.importIfNeeded(dataDirectory: ours, legacyDirectory: legacy, keyStore: keyStore, now: 7000)
        #expect(summary.didImport)
        #expect(summary.chats == 1)

        let chats = ChatsStore(
            fileURL: ours.appendingPathComponent(AppInfo.chatsFileName),
            contextLimit: { 16_000 }
        ).load()
        #expect(chats.chats.map(\.id) == ["ok"])
        #expect(chats.chats[0].messages[0].kind == .user)
        #expect(chats.activeId == "ok")
    }
}
