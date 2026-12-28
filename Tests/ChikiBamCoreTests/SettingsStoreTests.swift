import Foundation
import Testing
@testable import ChikiBamCore

@Suite("SettingsMigration")
struct SettingsMigrationTests {

    private func normalize(_ raw: [String: Any]) -> SettingsMigration.Normalized {
        SettingsMigration.normalize(raw: raw)
    }

    @Test("Пустой файл → дефолты и пометка к перезаписи")
    func emptyFileDefaults() {
        let result = normalize([:])
        #expect(result.settings.speechBaseUrl == Endpoints.defaultBaseURL)
        #expect(result.settings.textBaseUrl == Endpoints.defaultBaseURL)
        #expect(result.settings.visionBaseUrl == Endpoints.defaultBaseURL)
        #expect(result.settings.chatModel == "openai/gpt-oss-120b")
        #expect(result.settings.visionModel == "qwen/qwen3.8-27b")
        #expect(result.settings.sttModel == "whisper-large-v3-turbo")
        #expect(result.settings.language == "auto")
        #expect(result.settings.contextLimit == 16000)
        #expect(result.settings.chatUpgraded == false)
        #expect(result.settings.importedFromEasySobes == false)
        #expect(result.fileKeys.isEmpty)
        #expect(result.dirty)
    }

    @Test("Легаси baseUrl/apiKey раскладываются по пустым каналам")
    func legacySharedKeys() {
        let result = normalize([
            "baseUrl": "https://api.groq.com/openai/v1",
            "apiKey": "gsk_x",
        ])
        #expect(result.settings.speechBaseUrl == "https://api.groq.com/openai/v1")
        #expect(result.settings.textApiKey == "gsk_x")
        #expect(result.settings.visionApiKey == "gsk_x")
        #expect(result.fileKeys == APIKeys(speech: "gsk_x", text: "gsk_x", vision: "gsk_x"))
        #expect(result.dirty)
    }

    @Test("Явные каналы не перетираются легаси-значениями")
    func explicitChannelsWin() {
        let result = normalize([
            "baseUrl": "https://api.groq.com/openai/v1",
            "apiKey": "gsk_old",
            "speechBaseUrl": "https://api.deepseek.com",
            "speechApiKey": "sk-speech",
            "textBaseUrl": "https://api.deepseek.com/",
            "textApiKey": "sk-text",
        ])
        #expect(result.settings.speechBaseUrl == "https://api.deepseek.com")
        #expect(result.settings.speechApiKey == "sk-speech")
        #expect(result.settings.textBaseUrl == "https://api.deepseek.com")
        #expect(result.settings.visionBaseUrl == "https://api.groq.com/openai/v1")
        #expect(result.settings.visionApiKey == "gsk_old")
    }

    @Test("contextLimit: число, строка, кламп, мусор")
    func contextLimit() {
        #expect(normalize(["contextLimit": 40_000]).settings.contextLimit == 40_000)
        #expect(normalize(["contextLimit": "40000"]).settings.contextLimit == 40_000)
        #expect(normalize(["contextLimit": 10]).settings.contextLimit == 500)
        #expect(normalize(["contextLimit": 9_000_000_000]).settings.contextLimit == 4_000_000)
        #expect(normalize(["contextLimit": "abc"]).settings.contextLimit == 16_000)
        #expect(normalize(["contextLimit": 15_999.6 as Any]).settings.contextLimit == 16_000)
        #expect(normalize([:]).settings.contextLimit == 16_000)
    }

    @Test("chatUpgraded: qwen на Groq → gpt-oss один раз")
    func chatUpgrade() {
        let legacy = normalize([
            "textBaseUrl": "https://api.groq.com/openai/v1",
            "chatModel": "qwen/qwen3.8-27b",
        ])
        #expect(legacy.settings.chatModel == "openai/gpt-oss-120b")
        #expect(legacy.settings.chatUpgraded)
        #expect(legacy.dirty)

        let already = normalize([
            "textBaseUrl": "https://api.groq.com/openai/v1",
            "chatModel": "qwen/qwen3.8-27b",
            "chatUpgraded": true,
            "version": 1,
        ])
        #expect(already.settings.chatModel == "qwen/qwen3.8-27b")
        #expect(already.settings.chatUpgraded)

        let custom = normalize([
            "textBaseUrl": "https://api.groq.com/openai/v1",
            "chatModel": "llama-3.3-70b",
            "version": 1,
        ])
        #expect(custom.settings.chatModel == "llama-3.3-70b")
        #expect(custom.dirty == false)

        let deepSeek = normalize([
            "textBaseUrl": "https://api.deepseek.com",
            "chatModel": "qwen/qwen3.8-27b",
        ])
        #expect(deepSeek.settings.chatModel == "qwen/qwen3.8-27b")
        #expect(deepSeek.settings.chatUpgraded == false)
    }

    @Test("Язык: неизвестный → auto, регистр нормализуется")
    func languageFallback() {
        #expect(normalize(["language": "xx"]).settings.language == "auto")
        #expect(normalize(["language": "RU"]).settings.language == "ru")
        #expect(normalize(["language": "hinglish"]).settings.language == "hinglish")
        #expect(normalize([:]).settings.language == "auto")
    }

    @Test("Устаревшие поля помечают файл к перезаписи")
    func obsoleteKeys() {
        #expect(normalize(["version": 1, "context": "old"]).dirty)
        #expect(normalize(["version": 1, "sessions": [String]()]).dirty)
        #expect(normalize(["version": 1, "activeSessionId": "1"]).dirty)
        #expect(normalize(["version": 1, "expandedHeight": 100]).dirty)
        #expect(normalize(["version": 1, "profile": ["name": "Ivan"]]).dirty)
        #expect(normalize(["version": 1, "chatModel": "openai/gpt-oss-120b"]).dirty == false)
        // Нет version → файл переписывается.
        #expect(normalize(["chatModel": "openai/gpt-oss-120b"]).dirty)
    }

    @Test("maxTokens читается, только если это число")
    func maxTokens() {
        #expect(normalize(["maxTokens": 300]).settings.maxTokens == 300)
        #expect(normalize(["maxTokens": "300"]).settings.maxTokens == 300)
        #expect(normalize(["maxTokens": "много"]).settings.maxTokens == nil)
        #expect(normalize(["maxTokens": 10]).settings.maxTokens == 10)
        #expect(normalize([:]).settings.maxTokens == nil)
    }

    @Test("normalizedForSave: обрезка, кламп, канонический язык")
    func canonicalSave() {
        let messy = AppSettings(
            speechBaseUrl: "  https://api.deepseek.com ",
            speechApiKey: " sk-speech ",
            textBaseUrl: " https://api.deepseek.com/ ",
            textApiKey: " sk-t ",
            visionBaseUrl: "https://api.deepseek.com",
            visionApiKey: " sk-v",
            chatModel: " deepseek-flash ",
            visionModel: " qwen ",
            sttModel: " whisper ",
            language: "RU",
            contextLimit: 10
        )
        let clean = SettingsMigration.normalizedForSave(messy)
        #expect(clean.speechBaseUrl == "https://api.deepseek.com")
        #expect(clean.speechApiKey == "sk-speech")
        #expect(clean.textBaseUrl == "https://api.deepseek.com/")
        #expect(clean.chatModel == "deepseek-flash")
        #expect(clean.visionModel == "qwen")
        #expect(clean.sttModel == "whisper")
        #expect(clean.language == "ru")
        #expect(clean.contextLimit == 500)
    }
}

@Suite("SettingsStore")
struct SettingsStoreTests {

    private func tempDir() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("chikibam-settings-\(UUID().uuidString)", isDirectory: true)
    }

    @Test("Запись/чтение: ключи в Keychain, в файле их нет")
    func roundTrip() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let keyStore = MemoryAPIKeyStore()
        let store = SettingsStore(fileURL: dir.appendingPathComponent(AppInfo.settingsFileName), keyStore: keyStore)

        let saved = try store.save(AppSettings(
            speechBaseUrl: " https://api.deepseek.com ",
            speechApiKey: "sk-speech",
            textBaseUrl: "https://api.deepseek.com",
            textApiKey: "sk-text",
            visionBaseUrl: "https://api.deepseek.com",
            visionApiKey: "sk-vision",
            chatModel: "deepseek-flash",
            language: "RU",
            contextLimit: 99,
            maxTokens: 300
        ))
        #expect(saved.language == "ru")
        #expect(saved.contextLimit == 500)
        #expect(saved.speechBaseUrl == "https://api.deepseek.com")
        #expect(keyStore.keys == APIKeys(speech: "sk-speech", text: "sk-text", vision: "sk-vision"))

        let json = try #require(
            try JSONSerialization.jsonObject(with: Data(contentsOf: store.fileURL)) as? [String: Any]
        )
        #expect(json["version"] as? Int == 1)
        #expect(json["speechApiKey"] == nil)
        #expect(json["textApiKey"] == nil)
        #expect(json["visionApiKey"] == nil)
        #expect(json["apiKey"] == nil)
        #expect(json["chatModel"] as? String == "deepseek-flash")
        #expect(json["maxTokens"] as? Int == 300)

        let loaded = store.load()
        #expect(loaded == saved)
        #expect(loaded.speechApiKey == "sk-speech")
        #expect(loaded.contextLimit == 500)
    }

    @Test("update() сохраняет остальные поля и ключи")
    func updateKeepsEverything() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let keyStore = MemoryAPIKeyStore()
        let store = SettingsStore(fileURL: dir.appendingPathComponent(AppInfo.settingsFileName), keyStore: keyStore)

        try store.save(AppSettings(textApiKey: "sk-text", language: "en", contextLimit: 20_000))
        let updated = try store.update { $0.language = "ru" }
        #expect(updated.language == "ru")
        #expect(updated.textApiKey == "sk-text")
        #expect(updated.contextLimit == 20_000)
        #expect(store.load().textApiKey == "sk-text")
    }

    @Test("Нет файла или он битый → дефолты + ключи из Keychain")
    func missingOrCorruptFallsBack() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let keyStore = MemoryAPIKeyStore(keys: APIKeys(text: "sk-text"))
        let store = SettingsStore(fileURL: dir.appendingPathComponent(AppInfo.settingsFileName), keyStore: keyStore)

        let missing = store.load()
        #expect(missing.chatModel == AppSettings.defaultChatModel)
        #expect(missing.textApiKey == "sk-text")
        #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))

        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{oops".utf8).write(to: store.fileURL)
        let corrupt = store.load()
        #expect(corrupt.chatModel == AppSettings.defaultChatModel)
        #expect(corrupt.textApiKey == "sk-text")
    }

    @Test("Ключи из старого файла переезжают в Keychain и исчезают из файла")
    func migratesKeysFromFile() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fileURL = dir.appendingPathComponent(AppInfo.settingsFileName)
        let legacy: [String: Any] = [
            "baseUrl": "https://api.groq.com/openai/v1",
            "apiKey": "gsk_old",
            "speechBaseUrl": "https://api.deepseek.com",
            "speechApiKey": "sk-speech",
            "context": "old notes",
        ]
        try JSONSerialization.data(withJSONObject: legacy).write(to: fileURL)

        let keyStore = MemoryAPIKeyStore()
        let store = SettingsStore(fileURL: fileURL, keyStore: keyStore)

        let loaded = store.load()
        #expect(loaded.speechApiKey == "sk-speech")
        #expect(loaded.textApiKey == "gsk_old")
        #expect(loaded.visionApiKey == "gsk_old")
        #expect(keyStore.keys == APIKeys(speech: "sk-speech", text: "gsk_old", vision: "gsk_old"))

        let json = try #require(
            try JSONSerialization.jsonObject(with: Data(contentsOf: fileURL)) as? [String: Any]
        )
        #expect(json["speechApiKey"] == nil)
        #expect(json["apiKey"] == nil)
        #expect(json["baseUrl"] == nil)
        #expect(json["context"] == nil)
        #expect(json["version"] as? Int == 1)
        #expect(json["chatModel"] as? String == AppSettings.defaultChatModel)

        // Повторное чтение файла уже ничего не меняет.
        let again = store.load()
        #expect(again == loaded)
    }

    @Test("Пустые ключи в файле не затирают Keychain")
    func emptyFileKeysKeepKeychain() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fileURL = dir.appendingPathComponent(AppInfo.settingsFileName)
        try JSONSerialization.data(withJSONObject: ["speechApiKey": "", "textApiKey": ""]).write(to: fileURL)

        let keyStore = MemoryAPIKeyStore(keys: APIKeys(speech: "k1", text: "k2", vision: "k3"))
        let store = SettingsStore(fileURL: fileURL, keyStore: keyStore)
        let loaded = store.load()
        #expect(loaded.speechApiKey == "k1")
        #expect(loaded.textApiKey == "k2")
        #expect(loaded.visionApiKey == "k3")
        #expect(keyStore.keys == APIKeys(speech: "k1", text: "k2", vision: "k3"))
    }

    @Test("Отказ Keychain прерывает сохранение — файл не пишется")
    func keychainFailureAbortsSave() {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let keyStore = MemoryAPIKeyStore()
        keyStore.failOnSave = true
        let store = SettingsStore(fileURL: dir.appendingPathComponent(AppInfo.settingsFileName), keyStore: keyStore)
        #expect(throws: APIKeyStoreError.self) {
            try store.save(AppSettings(textApiKey: "sk"))
        }
        #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))
    }

    @Test("Права settings.json — только владелец")
    func filePermissions() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SettingsStore(fileURL: dir.appendingPathComponent(AppInfo.settingsFileName), keyStore: MemoryAPIKeyStore())
        try store.save(AppSettings())
        let attributes = try FileManager.default.attributesOfItem(atPath: store.fileURL.path)
        let permissions = try #require(attributes[.posixPermissions] as? NSNumber)
        #expect(permissions.intValue == 0o600)
    }
}
