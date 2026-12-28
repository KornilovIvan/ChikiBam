import Foundation

/// Тема окна (эталон: `data-theme` + `<select id="s-theme">`: Black / White).
public enum AppearanceTheme: String, CaseIterable, Codable, Sendable {
    case dark
    case light

    /// Неизвестное/пустое значение → `.dark` (как в эталоне: `theme === 'light' ? 'light' : 'dark'`).
    public init(rawOrDark value: String?) {
        self = AppearanceTheme(rawValue: (value ?? "").lowercased()) ?? .dark
    }

    /// Подпись в списке выбора.
    public var label: String {
        switch self {
        case .dark: return "Black"
        case .light: return "White"
        }
    }
}

/// Пункт выпадающего списка настроек (значение + подпись).
public struct SettingsOption: Equatable, Sendable {
    public var value: String
    public var label: String

    public init(value: String, label: String) {
        self.value = value
        self.label = label
    }
}

/// Форма окна настроек (порт `settings.js`: `SETTING_KEYS`, `FONT_MIN/MAX`, `applyFontSize`).
///
/// Держит значения полей как строки (как `<input>` эталона) и умеет применять
/// их к `AppSettings` для `SettingsStore.update`.
public struct SettingsForm: Equatable, Sendable {
    public static let fontMin = 10
    public static let fontMax = 26
    public static let defaultFontSize = AppSettings.defaultFontSize

    /// Темы (эталон: `<option value="dark">Black</option>`, `light` → White).
    public static let themeOptions: [SettingsOption] = AppearanceTheme.allCases.map {
        SettingsOption(value: $0.rawValue, label: $0.label)
    }

    /// Языки собеседников (подписи дословно из `index.html`).
    public static let languageOptions: [SettingsOption] = [
        SettingsOption(value: "auto", label: "Auto — answer in the language of the question"),
        SettingsOption(value: "en", label: "English"),
        SettingsOption(value: "ru", label: "Russian (русский)"),
        SettingsOption(value: "hi", label: "Hindi (हिंदी)"),
        SettingsOption(value: "hinglish", label: "Hinglish (Hindi + English mix)"),
    ]

    // Поля серверов (три блока: Speech, Text, Images).
    public var speechBaseUrl: String
    public var speechApiKey: String
    public var textBaseUrl: String
    public var textApiKey: String
    public var visionBaseUrl: String
    public var visionApiKey: String
    public var chatModel: String
    public var visionModel: String
    public var sttModel: String
    public var language: String
    public var contextLimit: String
    public var theme: String
    public var fontSize: Int

    public init(settings: AppSettings) {
        speechBaseUrl = settings.speechBaseUrl
        speechApiKey = settings.speechApiKey
        textBaseUrl = settings.textBaseUrl
        textApiKey = settings.textApiKey
        visionBaseUrl = settings.visionBaseUrl
        visionApiKey = settings.visionApiKey
        chatModel = settings.chatModel
        visionModel = settings.visionModel
        sttModel = settings.sttModel
        language = settings.language
        contextLimit = String(settings.contextLimit)
        theme = settings.theme
        fontSize = settings.fontSize
    }

    // MARK: - Правила

    /// Кламп размера шрифта: 10…26; мусор → 16 (эталон: `Math.min(26, Math.max(10, px))`).
    public static func clampFont(_ value: Int?) -> Int {
        guard let value else { return defaultFontSize }
        return min(fontMax, max(fontMin, value))
    }

    /// «A−» / «A+»: шаг ±1 с клампом.
    public static func steppingFont(_ current: Int, by delta: Int) -> Int {
        clampFont(clampFont(current) + delta)
    }

    /// `contextLimit` из текстового поля (эталон: `contextLimitOf(Number(value))`):
    /// пусто → 500 (как `Number('') = 0`), не число → 16000, иначе кламп 500…4 000 000.
    public static func contextLimit(from text: String) -> Int {
        let trimmed = text.trimmed
        if trimmed.isEmpty { return Endpoints.minContextLimit }
        guard let value = Double(trimmed), value.isFinite else {
            return Endpoints.defaultContextLimit
        }
        let rounded = value.rounded()
        if rounded <= Double(Endpoints.minContextLimit) { return Endpoints.minContextLimit }
        if rounded >= Double(Endpoints.maxContextLimit) { return Endpoints.maxContextLimit }
        return Int(rounded)
    }

    /// Значение `contextLimit` из поля формы.
    public var parsedContextLimit: Int { Self.contextLimit(from: contextLimit) }

    /// Известный язык (неизвестный → `auto`).
    public var normalizedLanguage: String { Language(rawOrAuto: language).rawValue }

    /// Известная тема (неизвестная → `dark`).
    public var normalizedTheme: String { AppearanceTheme(rawOrDark: theme).rawValue }

    // MARK: - Применение

    /// Записать значения формы в настройки (Save / Check keys).
    /// Строки обрезаются, как `.trim()` в эталоне; ключи и прочие поля
    /// (chatUpgraded, importedFromEasySobes, maxTokens) не трогаются.
    public func apply(to settings: inout AppSettings) {
        settings.speechBaseUrl = speechBaseUrl.trimmed
        settings.speechApiKey = speechApiKey.trimmed
        settings.textBaseUrl = textBaseUrl.trimmed
        settings.textApiKey = textApiKey.trimmed
        settings.visionBaseUrl = visionBaseUrl.trimmed
        settings.visionApiKey = visionApiKey.trimmed
        settings.chatModel = chatModel.trimmed
        settings.visionModel = visionModel.trimmed
        settings.sttModel = sttModel.trimmed
        settings.language = normalizedLanguage
        settings.contextLimit = parsedContextLimit
        settings.theme = normalizedTheme
        settings.fontSize = Self.clampFont(fontSize)
    }

    /// Настройки для «Check keys»: текущие + значения формы (в эталоне
    /// `fillEndpoints({...loadSettings(), ...patch})`).
    public func candidate(basedOn settings: AppSettings) -> AppSettings {
        var result = settings
        apply(to: &result)
        return result
    }

    /// Размер шрифта строкой для подписи «16px».
    public var fontSizeLabel: String { "\(Self.clampFont(fontSize))px" }

    /// Подпись текущей темы для списка выбора.
    public var themeLabel: String {
        AppearanceTheme(rawOrDark: theme).label
    }

    /// Подпись текущего языка для списка выбора.
    public var languageLabel: String {
        let value = normalizedLanguage
        return Self.languageOptions.first(where: { $0.value == value })?.label ?? value
    }
}
