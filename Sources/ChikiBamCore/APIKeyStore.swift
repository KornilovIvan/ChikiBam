import Foundation
import Security

/// Три ключа API по каналам (секреты; на диск в `settings.json` не пишутся).
public struct APIKeys: Codable, Equatable, Sendable {
    public var speech: String
    public var text: String
    public var vision: String

    public init(speech: String = "", text: String = "", vision: String = "") {
        self.speech = speech
        self.text = text
        self.vision = vision
    }

    public var isEmpty: Bool {
        speech.isEmpty && text.isEmpty && vision.isEmpty
    }

    /// Сколько непустых ключей (для итогов импорта).
    public var count: Int {
        [speech, text, vision].filter { !$0.isEmpty }.count
    }

    public subscript(kind: EndpointKind) -> String {
        get {
            switch kind {
            case .speech: return speech
            case .text: return text
            case .vision: return vision
            }
        }
        set {
            switch kind {
            case .speech: speech = newValue
            case .text: text = newValue
            case .vision: vision = newValue
            }
        }
    }

    /// Ключи из настроек (для переноса в Keychain / импорта).
    public init(settings: AppSettings) {
        self.speech = settings.speechApiKey
        self.text = settings.textApiKey
        self.vision = settings.visionApiKey
    }

    /// Проставляет ключи в настройки.
    public func applied(to settings: AppSettings) -> AppSettings {
        var result = settings
        result.speechApiKey = speech
        result.textApiKey = text
        result.visionApiKey = vision
        return result
    }
}

/// Ошибка работы с хранилищем ключей.
public struct APIKeyStoreError: Error, Equatable, Sendable {
    public var status: OSStatus
    public var operation: String

    public init(status: OSStatus, operation: String) {
        self.status = status
        self.operation = operation
    }
}

/// Хранилище ключей API.
public protocol APIKeyStore: AnyObject {
    /// Текущие ключи; пустые, если доступа нет или ключи не заданы.
    func load() -> APIKeys
    /// Сохранить ключи; пустой набор удаляет запись.
    func save(_ keys: APIKeys) throws
}

/// Keychain macOS: одна запись (generic password) со всеми тремя ключами.
/// Один item → один возможный запрос доступа после пересборки ad-hoc сборки.
public final class KeychainAPIKeyStore: APIKeyStore, @unchecked Sendable {
    public static let defaultService = AppInfo.bundleIdentifier
    public static let defaultAccount = "apiKeys"

    private let service: String
    private let account: String

    public init(service: String = KeychainAPIKeyStore.defaultService, account: String = KeychainAPIKeyStore.defaultAccount) {
        self.service = service
        self.account = account
    }

    public func load() -> APIKeys {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let keys = try? JSONDecoder().decode(APIKeys.self, from: data) else {
            return APIKeys()
        }
        return keys
    }

    public func save(_ keys: APIKeys) throws {
        if keys.isEmpty {
            let status = SecItemDelete(baseQuery() as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw APIKeyStoreError(status: status, operation: "delete")
            }
            return
        }

        let data = try JSONEncoder().encode(keys)
        let query = baseQuery()
        let attributes: [String: Any] = [kSecValueData as String: data]

        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrLabel as String] = "ChikiBam API keys"
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            throw APIKeyStoreError(status: status, operation: "save")
        }
    }

    private func baseQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}

/// Хранилище в памяти (тесты, превью).
public final class MemoryAPIKeyStore: APIKeyStore, @unchecked Sendable {
    public var keys: APIKeys
    /// Имитация отказа Keychain (проверка порядка записи и ошибок).
    public var failOnSave = false

    public init(keys: APIKeys = APIKeys()) {
        self.keys = keys
    }

    public func load() -> APIKeys {
        keys
    }

    public func save(_ keys: APIKeys) throws {
        if failOnSave {
            throw APIKeyStoreError(status: errSecNotAvailable, operation: "save")
        }
        self.keys = keys
    }
}
