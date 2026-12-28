import Foundation

/// Форма запроса распознавания речи (порт `speechForm`/`deepseekAsrForm` эталона).
public enum SpeechForm {
    /// Подсказка Whisper для Hinglish (римские буквы).
    public static let hinglishHint =
        "Interview. Tell me about yourself. Aap apne baare mein batao. Aapka project kya tha?"
    /// Нейтральная подсказка для Auto: русский пример + хинглиш, без фиксации языка.
    public static let autoHint =
        "Interview. Tell me about yourself. Расскажите о себе. Какой у вас опыт? Aap apne baare mein batao."
    public static let russianPrompt =
        "Интервью. Расскажите о себе. Какой у вас опыт? Чем вы занимались?"
    public static let hindiPrompt =
        "इंटरव्यू। अपने बारे में बताइए। आपका प्रोजेक्ट क्या था?"

    /// Модель распознавания: для Groq на русском/авто — `whisper-large-v3`
    /// (точнее слышит русский), иначе — модель из настроек.
    public static func model(settings: AppSettings, endpoint: Endpoint) -> String {
        let language = settings.language.lowercased()
        if endpoint.isGroq && (language == "ru" || language == "auto") {
            return "whisper-large-v3"
        }
        return settings.sttModel
    }

    /// Поля языка/подсказки по настройкам (как в эталоне).
    public static func languageFields(settings: AppSettings) -> [(name: String, value: String)] {
        switch Language(rawOrAuto: settings.language) {
        case .en:
            return [("language", "en")]
        case .ru:
            return [("language", "ru"), ("prompt", russianPrompt)]
        case .hinglish:
            return [("prompt", hinglishHint)]
        case .hi:
            return [("language", "hi"), ("prompt", hindiPrompt)]
        case .auto:
            return [("prompt", autoHint)]
        }
    }

    /// Тело multipart-запроса: файл + (для Groq) модель, язык и подсказка.
    /// DeepSeek принимает только файл в WAV.
    public static func body(
        wav: Data,
        settings: AppSettings,
        endpoint: Endpoint,
        boundary: String = "ChikiBam-\(UUID().uuidString)"
    ) -> (contentType: String, data: Data) {
        var form = MultipartForm(boundary: boundary)
        form.addFile(name: "file", filename: "audio.wav", contentType: "audio/wav", data: wav)
        if !endpoint.isDeepSeek {
            form.addField(name: "model", value: model(settings: settings, endpoint: endpoint))
            for field in languageFields(settings: settings) {
                form.addField(name: field.name, value: field.value)
            }
        }
        return (form.contentType, form.body())
    }
}
