import Foundation

/// Канал запроса: распознавание, текст или картинка.
public enum EndpointKind: String, CaseIterable, Sendable {
    case speech
    case text
    case vision
}

/// Эндпоинт канала: URL + ключ + распознанный провайдер.
public struct Endpoint: Equatable, Sendable {
    public var url: String
    public var key: String
    public var isGroq: Bool
    public var isDeepSeek: Bool

    public init(url: String, key: String) {
        self.url = url
        self.key = key
        self.isGroq = Endpoints.isGroqURL(url)
        self.isDeepSeek = Endpoints.isDeepSeekURL(url)
    }
}

/// Разбор настроек в эндпоинты (порт `lib/endpoints.js`).
public enum Endpoints {
    public static let defaultBaseURL = "https://api.groq.com/openai/v1"
    public static let defaultContextLimit = 16000
    public static let minContextLimit = 500
    public static let maxContextLimit = 4_000_000

    /// Кламп `contextLimit`: 500…4 000 000, по умолчанию 16000.
    public static func contextLimit(_ value: Int?) -> Int {
        guard let value else { return defaultContextLimit }
        return min(maxContextLimit, max(minContextLimit, value))
    }

    public static func isGroqURL(_ url: String) -> Bool {
        url.lowercased().contains("api.groq.com")
    }

    public static func isDeepSeekURL(_ url: String) -> Bool {
        url.lowercased().contains("api.deepseek.com")
    }

    /// DeepSeek ASR: `<base>/v1/tools/asr` из любого привычного base
    /// (`…`, `…/`, `…/v1`, `…/openai/v1`).
    public static func deepSeekASRURL(_ url: String) -> String {
        var base = stripTrailingSlash(url)
        if base.lowercased().hasSuffix("/openai/v1") {
            base = String(base.dropLast("/openai/v1".count))
        } else if base.lowercased().hasSuffix("/v1") {
            base = String(base.dropLast("/v1".count))
        }
        return base + "/v1/tools/asr"
    }

    /// URL распознавания речи: DeepSeek → ASR, остальные → `/audio/transcriptions`.
    public static func speechURL(_ endpoint: Endpoint) -> String {
        let url = stripTrailingSlash(endpoint.url)
        if endpoint.isDeepSeek {
            return deepSeekASRURL(url)
        }
        return url + "/audio/transcriptions"
    }

    /// Эндпоинт выбранного канала из настроек.
    public static func endpoint(_ settings: AppSettings, kind: EndpointKind) -> Endpoint {
        switch kind {
        case .speech:
            return Endpoint(url: stripTrailingSlash(settings.speechBaseUrl), key: settings.speechApiKey)
        case .text:
            return Endpoint(url: stripTrailingSlash(settings.textBaseUrl), key: settings.textApiKey)
        case .vision:
            return Endpoint(url: stripTrailingSlash(settings.visionBaseUrl), key: settings.visionApiKey)
        }
    }

    /// Есть ли хоть один ключ (текст или речь).
    public static func hasAnyAPIKey(_ settings: AppSettings) -> Bool {
        !settings.textApiKey.trimmed.isEmpty || !settings.speechApiKey.trimmed.isEmpty
    }

    /// Заполняет пустые каналы общим base URL и ключом (миграция старых настроек).
    public static func fillEmptyChannels(
        _ settings: AppSettings,
        sharedBaseURL: String? = nil,
        sharedKey: String? = nil
    ) -> AppSettings {
        var result = settings

        let rawBase = (sharedBaseURL?.trimmed.isEmpty == false) ? sharedBaseURL! : defaultBaseURL
        let base = stripTrailingSlash(rawBase)
        let key = sharedKey ?? ""

        if result.speechBaseUrl.trimmed.isEmpty { result.speechBaseUrl = base }
        if result.textBaseUrl.trimmed.isEmpty { result.textBaseUrl = base }
        if result.visionBaseUrl.trimmed.isEmpty { result.visionBaseUrl = base }

        if result.speechApiKey.trimmed.isEmpty { result.speechApiKey = key }
        if result.textApiKey.trimmed.isEmpty { result.textApiKey = key }
        if result.visionApiKey.trimmed.isEmpty { result.visionApiKey = key }

        result.speechBaseUrl = stripTrailingSlash(result.speechBaseUrl)
        result.textBaseUrl = stripTrailingSlash(result.textBaseUrl)
        result.visionBaseUrl = stripTrailingSlash(result.visionBaseUrl)
        return result
    }

    private static func stripTrailingSlash(_ value: String) -> String {
        value.hasSuffix("/") ? String(value.dropLast()) : value
    }
}
