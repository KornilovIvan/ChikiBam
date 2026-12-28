import Foundation

/// Разбор и миграции `settings.json` (порт `loadSettings` из эталона).
public enum SettingsMigration {
    public static let currentVersion = 1
    /// Прежняя дефолтная модель чата (однократная миграция на gpt-oss).
    public static let previousChatModel = "qwen/qwen3.8-27b"
    /// Ключи, которых в нашем формате быть не должно.
    public static let obsoleteKeys = ["context", "sessions", "activeSessionId", "expandedHeight", "profile"]
    /// Легаси-поля общего эндпоинта и ключи, переезжающие в Keychain.
    public static let secretKeys = ["speechApiKey", "textApiKey", "visionApiKey", "apiKey"]
    public static let legacySharedKeys = ["baseUrl", "apiKey"]

    public struct Normalized: Equatable, Sendable {
        /// Настройки после merge с дефолтами и миграций (ключи — из файла).
        public var settings: AppSettings
        /// Ключи, найденные в файле (подлежат переносу в Keychain).
        public var fileKeys: APIKeys
        /// Файл нужно переписать (миграция, устаревшие поля, ключи в файле, нет version).
        public var dirty: Bool
    }

    /// Приводит сырой JSON настроек к `AppSettings`.
    public static func normalize(raw: [String: Any]) -> Normalized {
        var dirty = false

        func string(_ key: String, default fallback: String) -> String {
            guard let any = raw[key] else { return fallback }
            if let value = any as? String { return value.trimmed }
            if any is Bool { return fallback }
            if let number = any as? NSNumber { return number.stringValue }
            return fallback
        }

        var settings = AppSettings(
            speechBaseUrl: string("speechBaseUrl", default: ""),
            speechApiKey: string("speechApiKey", default: ""),
            textBaseUrl: string("textBaseUrl", default: ""),
            textApiKey: string("textApiKey", default: ""),
            visionBaseUrl: string("visionBaseUrl", default: ""),
            visionApiKey: string("visionApiKey", default: ""),
            chatModel: string("chatModel", default: AppSettings.defaultChatModel),
            visionModel: string("visionModel", default: AppSettings.defaultVisionModel),
            sttModel: string("sttModel", default: AppSettings.defaultSTTModel),
            language: string("language", default: AppSettings.defaultLanguage),
            contextLimit: AppSettings.defaultContextLimit,
            maxTokens: number(raw["maxTokens"]),
            chatUpgraded: bool(raw["chatUpgraded"]) ?? false,
            importedFromEasySobes: bool(raw["importedFromEasySobes"]) ?? false,
            theme: AppearanceTheme(rawOrDark: string("theme", default: AppSettings.defaultTheme)).rawValue,
            fontSize: fontSize(raw["fontSize"]),
            hotkeys: hotkeys(raw["hotkeys"])
        )

        // Пустые каналы заполняются общим base URL и ключом (легаси `baseUrl`/`apiKey`).
        let legacyBase = string("baseUrl", default: "")
        let legacyKey = string("apiKey", default: "")
        settings = Endpoints.fillEmptyChannels(
            settings,
            sharedBaseURL: legacyBase.isEmpty ? nil : legacyBase,
            sharedKey: legacyKey.isEmpty ? nil : legacyKey
        )

        // Язык: неизвестное значение → auto.
        let language = Language(rawOrAuto: settings.language).rawValue
        if language != settings.language {
            settings.language = language
            dirty = true
        }

        // contextLimit: число (в т.ч. строкой), кламп 500…4 000 000.
        if let rawLimit = raw["contextLimit"] {
            let parsed = number(rawLimit)
            let clamped = Endpoints.contextLimit(parsed)
            settings.contextLimit = clamped
            if parsed != clamped { dirty = true }
        }

        // Однократный переход со старой модели чата.
        if Endpoints.isGroqURL(settings.textBaseUrl),
           !settings.chatUpgraded,
           settings.chatModel == previousChatModel {
            settings.chatModel = AppSettings.defaultChatModel
            settings.chatUpgraded = true
            dirty = true
        }

        // Устаревшие поля и легаси-ключи из файла убираем.
        if obsoleteKeys.contains(where: { raw[$0] != nil }) { dirty = true }
        if legacySharedKeys.contains(where: { raw[$0] != nil }) { dirty = true }
        if secretKeys.contains(where: { raw[$0] != nil }) { dirty = true }

        // Тема и размер шрифта: отсутствие в файле — не повод его переписывать
        // (дозапишутся при следующем сохранении); невалидные значения — повод.
        if raw["theme"] != nil,
           settings.theme != string("theme", default: AppSettings.defaultTheme) {
            dirty = true
        }
        if let fontRaw = raw["fontSize"], SettingsForm.clampFont(number(fontRaw)) != number(fontRaw) {
            dirty = true
        }

        // Версия формата.
        if number(raw["version"]) != currentVersion { dirty = true }

        return Normalized(settings: settings, fileKeys: APIKeys(settings: settings), dirty: dirty)
    }

    /// Канонизация перед записью: обрезка пробелов, кламп, известный язык.
    public static func normalizedForSave(_ settings: AppSettings) -> AppSettings {
        var result = settings
        result.speechBaseUrl = settings.speechBaseUrl.trimmed
        result.textBaseUrl = settings.textBaseUrl.trimmed
        result.visionBaseUrl = settings.visionBaseUrl.trimmed
        result.speechApiKey = settings.speechApiKey.trimmed
        result.textApiKey = settings.textApiKey.trimmed
        result.visionApiKey = settings.visionApiKey.trimmed
        result.chatModel = settings.chatModel.trimmed
        result.visionModel = settings.visionModel.trimmed
        result.sttModel = settings.sttModel.trimmed
        result.language = Language(rawOrAuto: settings.language).rawValue
        result.contextLimit = Endpoints.contextLimit(settings.contextLimit)
        result.theme = AppearanceTheme(rawOrDark: settings.theme).rawValue
        result.fontSize = SettingsForm.clampFont(settings.fontSize)
        result.hotkeys = settings.hotkeys.reduce(into: [String: String]()) { result, item in
            let key = item.key.trimmed
            let value = item.value.trimmed
            guard !key.isEmpty, !value.isEmpty else { return }
            result[key] = value
        }
        return result
    }

    // MARK: - Разбор JSON-значений

    /// Размер шрифта из файла: число или строка, кламп 10…26, мусор → 16.
    static func fontSize(_ any: Any?) -> Int {
        SettingsForm.clampFont(number(any))
    }

    /// Переопределения хоткеев: `{"live": "⌘⇧L"}`; не строки игнорируются.
    static func hotkeys(_ any: Any?) -> [String: String] {
        guard let dictionary = any as? [String: Any] else { return [:] }
        var result: [String: String] = [:]
        for (action, raw) in dictionary {
            guard let spec = raw as? String else { continue }
            let key = action.trimmed
            let value = spec.trimmed
            guard !key.isEmpty, !value.isEmpty else { continue }
            result[key] = value
        }
        return result
    }

    static func number(_ any: Any?) -> Int? {
        guard let any else { return nil }
        if any is Bool { return nil }
        if let value = any as? NSNumber {
            let double = value.doubleValue
            return double.isFinite ? Int(double.rounded()) : nil
        }
        if let text = any as? String {
            guard let double = Double(text.trimmed), double.isFinite else { return nil }
            return Int(double.rounded())
        }
        return nil
    }

    static func bool(_ any: Any?) -> Bool? {
        guard let any else { return nil }
        if let value = any as? Bool { return value }
        if let value = any as? NSNumber { return value.boolValue }
        if let text = any as? String {
            switch text.trimmed.lowercased() {
            case "true", "1": return true
            case "false", "0": return false
            default: return nil
            }
        }
        return nil
    }
}

/// Настройки на диске: `settings.json` (без ключей) + ключи в Keychain.
/// Состояние неизменяемое (`fileURL` + хранилище ключей), поэтому безопасен
/// для чтения из `@Sendable`-замыканий.
public final class SettingsStore: @unchecked Sendable {
    /// Формат `settings.json` (секретов здесь нет).
    struct File: Codable {
        var version: Int
        var speechBaseUrl: String
        var textBaseUrl: String
        var visionBaseUrl: String
        var chatModel: String
        var visionModel: String
        var sttModel: String
        var language: String
        var contextLimit: Int
        var theme: String
        var fontSize: Int
        /// Пишется только если есть переопределения (иначе ключа в файле нет).
        var hotkeys: [String: String]?
        var maxTokens: Int?
        var chatUpgraded: Bool
        var importedFromEasySobes: Bool

        init(settings: AppSettings) {
            version = SettingsMigration.currentVersion
            speechBaseUrl = settings.speechBaseUrl
            textBaseUrl = settings.textBaseUrl
            visionBaseUrl = settings.visionBaseUrl
            chatModel = settings.chatModel
            visionModel = settings.visionModel
            sttModel = settings.sttModel
            language = settings.language
            contextLimit = settings.contextLimit
            theme = settings.theme
            fontSize = settings.fontSize
            hotkeys = settings.hotkeys.isEmpty ? nil : settings.hotkeys
            maxTokens = settings.maxTokens
            chatUpgraded = settings.chatUpgraded
            importedFromEasySobes = settings.importedFromEasySobes
        }
    }

    public let fileURL: URL
    private let keyStore: APIKeyStore

    public init(
        fileURL: URL = AppInfo.dataDirectory.appendingPathComponent(AppInfo.settingsFileName),
        keyStore: APIKeyStore
    ) {
        self.fileURL = fileURL
        self.keyStore = keyStore
    }

    /// Настройки с диска; при необходимости файл переписывается (миграция).
    /// Ключи — из файла (если там остались) поверх Keychain; после чтения
    /// они переносятся в Keychain и из файла исчезают.
    public func load() -> AppSettings {
        guard let raw = readRaw() else {
            // Файла нет или он битый — дефолты + ключи из Keychain.
            return keyStore.load().applied(to: AppSettings())
        }

        let normalized = SettingsMigration.normalize(raw: raw)
        let keychainKeys = keyStore.load()
        let merged = APIKeys(
            speech: normalized.fileKeys.speech.isEmpty ? keychainKeys.speech : normalized.fileKeys.speech,
            text: normalized.fileKeys.text.isEmpty ? keychainKeys.text : normalized.fileKeys.text,
            vision: normalized.fileKeys.vision.isEmpty ? keychainKeys.vision : normalized.fileKeys.vision
        )
        let settings = merged.applied(to: normalized.settings)

        if normalized.dirty {
            // Переносим ключи в Keychain и убираем их из файла.
            if merged != keychainKeys {
                try? keyStore.save(merged)
            }
            try? writeFile(settings)
        }
        return settings
    }

    /// Полная запись (ключи → Keychain, остальное → `settings.json`).
    @discardableResult
    public func save(_ settings: AppSettings) throws -> AppSettings {
        let canonical = SettingsMigration.normalizedForSave(settings)
        try keyStore.save(APIKeys(settings: canonical))
        try writeFile(canonical)
        return canonical
    }

    /// Безопасное частичное обновление: читаем с диска, меняем, пишем.
    @discardableResult
    public func update(_ mutate: (inout AppSettings) -> Void) throws -> AppSettings {
        var settings = load()
        mutate(&settings)
        return try save(settings)
    }

    // MARK: - Файл

    private func readRaw() -> [String: Any]? {
        guard let data = try? Data(contentsOf: fileURL),
              let object = JSONTextRepair.object(from: data),
              let dictionary = object as? [String: Any] else {
            return nil
        }
        return dictionary
    }

    private func writeFile(_ settings: AppSettings) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(File(settings: settings))
        try data.write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}
