import Foundation
import Testing
@testable import ChikiBamCore

@Suite("APIKeyStore")
struct APIKeyStoreTests {

    @Test("APIKeys: применить/извлечь, подсчёт, подписи")
    func apiKeysHelpers() {
        let settings = AppSettings(speechApiKey: "s", textApiKey: "t", visionApiKey: "v")
        let keys = APIKeys(settings: settings)
        #expect(keys == APIKeys(speech: "s", text: "t", vision: "v"))
        #expect(keys.count == 3)
        #expect(keys.applied(to: AppSettings()).textApiKey == "t")
        #expect(keys.isEmpty == false)
        #expect(APIKeys().isEmpty == true)
        #expect(keys[.speech] == "s")
        #expect(APIKeys(speech: "s").count == 1)
    }

    @Test("Память: запись, чтение, пустой набор очищает")
    func memoryStore() throws {
        let store = MemoryAPIKeyStore()
        #expect(store.load().isEmpty)
        try store.save(APIKeys(speech: "a", text: "b", vision: "c"))
        #expect(store.load() == APIKeys(speech: "a", text: "b", vision: "c"))
        try store.save(APIKeys())
        #expect(store.load().isEmpty)
    }

    @Test("Keychain: запись, чтение, обновление, удаление")
    func keychainRoundTrip() throws {
        // Уникальный service — чтобы не задеть настоящие ключи приложения.
        let store = KeychainAPIKeyStore(service: "com.chikibam.app.tests.\(UUID().uuidString)")
        defer { try? store.save(APIKeys()) }

        #expect(store.load().isEmpty)

        try store.save(APIKeys(speech: "sk-s", text: "sk-t", vision: "sk-v"))
        #expect(store.load() == APIKeys(speech: "sk-s", text: "sk-t", vision: "sk-v"))

        try store.save(APIKeys(speech: "sk-s2", text: "sk-t", vision: "sk-v"))
        #expect(store.load().speech == "sk-s2")

        try store.save(APIKeys())
        #expect(store.load().isEmpty)
        // Повторное удаление не ошибка.
        try store.save(APIKeys())
    }
}
