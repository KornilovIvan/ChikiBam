import Foundation

/// Пользовательские настройки (ключи `settings.json`, шаг 16).
public struct AppSettings: Codable, Equatable, Sendable {
    public static let defaultChatModel = "openai/gpt-oss-120b"
    public static let defaultVisionModel = "qwen/qwen3.8-27b"
    public static let defaultSTTModel = "whisper-large-v3-turbo"
    public static let defaultContextLimit = 16000
    public static let defaultLanguage = "auto"
    /// Тема окна: `dark` (Black) | `light` (White).
    public static let defaultTheme = AppearanceTheme.dark.rawValue
    /// Размер текста ленты/решения в px (эталон: `--fs`, 10…26).
    public static let defaultFontSize = 16

    public var speechBaseUrl: String
    public var speechApiKey: String
    public var textBaseUrl: String
    public var textApiKey: String
    public var visionBaseUrl: String
    public var visionApiKey: String
    public var chatModel: String
    public var visionModel: String
    public var sttModel: String
    /// `auto` | `en` | `ru` | `hi` | `hinglish` — язык собеседников.
    public var language: String
    public var contextLimit: Int
    /// `dark` | `light` — тема окна (эталон хранил в localStorage).
    public var theme: String
    /// Размер текста ответа в px, 10…26.
    public var fontSize: Int
    /// Переопределения горячих клавиш: `"live": "⌃⌥L"` (пусто — дефолты `HotkeyDefaults`).
    public var hotkeys: [String: String]
    /// Переопределение бюджета ответа (максимум токенов), если задано.
    public var maxTokens: Int?
    /// Разовая миграция `chatModel` (qwen → gpt-oss) уже выполнена.
    public var chatUpgraded: Bool
    /// Настройки/чаты перенесены из каталога EasySobes.
    public var importedFromEasySobes: Bool

    public init(
        speechBaseUrl: String = Endpoints.defaultBaseURL,
        speechApiKey: String = "",
        textBaseUrl: String = Endpoints.defaultBaseURL,
        textApiKey: String = "",
        visionBaseUrl: String = Endpoints.defaultBaseURL,
        visionApiKey: String = "",
        chatModel: String = AppSettings.defaultChatModel,
        visionModel: String = AppSettings.defaultVisionModel,
        sttModel: String = AppSettings.defaultSTTModel,
        language: String = AppSettings.defaultLanguage,
        contextLimit: Int = AppSettings.defaultContextLimit,
        maxTokens: Int? = nil,
        chatUpgraded: Bool = false,
        importedFromEasySobes: Bool = false,
        theme: String = AppSettings.defaultTheme,
        fontSize: Int = AppSettings.defaultFontSize,
        hotkeys: [String: String] = [:]
    ) {
        self.speechBaseUrl = speechBaseUrl
        self.speechApiKey = speechApiKey
        self.textBaseUrl = textBaseUrl
        self.textApiKey = textApiKey
        self.visionBaseUrl = visionBaseUrl
        self.visionApiKey = visionApiKey
        self.chatModel = chatModel
        self.visionModel = visionModel
        self.sttModel = sttModel
        self.language = language
        self.contextLimit = contextLimit
        self.maxTokens = maxTokens
        self.chatUpgraded = chatUpgraded
        self.importedFromEasySobes = importedFromEasySobes
        self.theme = theme
        self.fontSize = fontSize
        self.hotkeys = hotkeys
    }

    /// Тема как значение перечисления.
    public var appearance: AppearanceTheme { AppearanceTheme(rawOrDark: theme) }
}
