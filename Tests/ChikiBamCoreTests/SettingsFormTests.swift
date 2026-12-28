import Foundation
import Testing
@testable import ChikiBamCore

@Suite("SettingsForm")
struct SettingsFormTests {
    private func sampleSettings() -> AppSettings {
        AppSettings(
            speechBaseUrl: "https://api.deepseek.com",
            speechApiKey: "sk-speech",
            textBaseUrl: "https://api.groq.com/openai/v1",
            textApiKey: "gsk_text",
            visionBaseUrl: "https://api.groq.com/openai/v1",
            visionApiKey: "gsk_vision",
            chatModel: "openai/gpt-oss-120b",
            visionModel: "qwen/qwen3.8-27b",
            sttModel: "whisper-large-v3-turbo",
            language: "ru",
            contextLimit: 40_000,
            maxTokens: 900,
            chatUpgraded: true,
            importedFromEasySobes: true,
            theme: "light",
            fontSize: 22
        )
    }

    // MARK: - Заполнение формы

    @Test("Форма заполняется всеми полями настроек")
    func initFromSettings() {
        let form = SettingsForm(settings: sampleSettings())
        #expect(form.speechBaseUrl == "https://api.deepseek.com")
        #expect(form.speechApiKey == "sk-speech")
        #expect(form.textBaseUrl == "https://api.groq.com/openai/v1")
        #expect(form.textApiKey == "gsk_text")
        #expect(form.visionBaseUrl == "https://api.groq.com/openai/v1")
        #expect(form.visionApiKey == "gsk_vision")
        #expect(form.chatModel == "openai/gpt-oss-120b")
        #expect(form.visionModel == "qwen/qwen3.8-27b")
        #expect(form.sttModel == "whisper-large-v3-turbo")
        #expect(form.language == "ru")
        #expect(form.contextLimit == "40000")
        #expect(form.theme == "light")
        #expect(form.fontSize == 22)
        #expect(form.fontSizeLabel == "22px")
        #expect(form.themeLabel == "White")
        #expect(form.languageLabel == "Russian (русский)")
    }

    // MARK: - Размер шрифта

    @Test("Шрифт: кламп 10…26, шаг ±1, мусор → 16")
    func fontSizeClamp() {
        #expect(SettingsForm.clampFont(nil) == 16)
        #expect(SettingsForm.clampFont(16) == 16)
        #expect(SettingsForm.clampFont(10) == 10)
        #expect(SettingsForm.clampFont(26) == 26)
        #expect(SettingsForm.clampFont(9) == 10)
        #expect(SettingsForm.clampFont(-100) == 10)
        #expect(SettingsForm.clampFont(27) == 26)
        #expect(SettingsForm.clampFont(999) == 26)

        #expect(SettingsForm.steppingFont(16, by: 1) == 17)
        #expect(SettingsForm.steppingFont(16, by: -1) == 15)
        #expect(SettingsForm.steppingFont(26, by: 1) == 26)
        #expect(SettingsForm.steppingFont(10, by: -1) == 10)
        #expect(SettingsForm.steppingFont(100, by: 0) == 26)
        #expect(SettingsForm.fontMin == 10)
        #expect(SettingsForm.fontMax == 26)
    }

    // MARK: - contextLimit

    @Test("contextLimit из поля: число, пусто → 500, мусор → 16000, кламп")
    func contextLimitParsing() {
        #expect(SettingsForm.contextLimit(from: "8000") == 8000)
        #expect(SettingsForm.contextLimit(from: "  40000 ") == 40_000)
        #expect(SettingsForm.contextLimit(from: "") == 500)
        #expect(SettingsForm.contextLimit(from: "   ") == 500)
        #expect(SettingsForm.contextLimit(from: "abc") == 16_000)
        #expect(SettingsForm.contextLimit(from: "10") == 500)
        #expect(SettingsForm.contextLimit(from: "-5") == 500)
        #expect(SettingsForm.contextLimit(from: "99999999999") == 4_000_000)
        #expect(SettingsForm.contextLimit(from: "15999.6") == 16_000)
        #expect(SettingsForm.contextLimit(from: "1e30") == 4_000_000)

        var form = SettingsForm(settings: sampleSettings())
        form.contextLimit = " 12345 "
        #expect(form.parsedContextLimit == 12_345)
    }

    // MARK: - Применение к настройкам

    @Test("apply: обрезка строк, язык/тема/шрифт/лимит нормализуются, прочие поля целы")
    func applyToSettings() {
        var form = SettingsForm(settings: sampleSettings())
        form.speechBaseUrl = " https://api.deepseek.com "
        form.speechApiKey = " sk-new "
        form.textBaseUrl = "https://api.groq.com/openai/v1"
        form.textApiKey = " gsk_new"
        form.visionBaseUrl = "https://api.groq.com/openai/v1 "
        form.visionApiKey = ""
        form.chatModel = " openai/gpt-oss-120b "
        form.visionModel = "qwen/qwen3.8-27b"
        form.sttModel = "whisper-large-v3-turbo "
        form.language = "XX"
        form.contextLimit = "abc"
        form.theme = "LIGHT"
        form.fontSize = 99

        var settings = sampleSettings()
        form.apply(to: &settings)

        #expect(settings.speechBaseUrl == "https://api.deepseek.com")
        #expect(settings.speechApiKey == "sk-new")
        #expect(settings.textApiKey == "gsk_new")
        #expect(settings.visionApiKey == "")
        #expect(settings.chatModel == "openai/gpt-oss-120b")
        #expect(settings.sttModel == "whisper-large-v3-turbo")
        #expect(settings.language == "auto") // неизвестный → auto
        #expect(settings.contextLimit == 16_000) // мусор → 16000
        #expect(settings.theme == "light")
        #expect(settings.fontSize == 26) // кламп

        // Поля, которых нет в форме, не меняются.
        #expect(settings.maxTokens == 900)
        #expect(settings.chatUpgraded)
        #expect(settings.importedFromEasySobes)
    }

    @Test("candidate: форма поверх текущих настроек (для Check keys)")
    func candidateForCheck() {
        let base = sampleSettings()
        var form = SettingsForm(settings: base)
        form.textApiKey = " gsk_form "
        form.contextLimit = "5000"
        form.language = "en"

        let candidate = form.candidate(basedOn: base)
        #expect(candidate.textApiKey == "gsk_form")
        #expect(candidate.contextLimit == 5000)
        #expect(candidate.language == "en")
        // Остальное — из базы.
        #expect(candidate.speechApiKey == "sk-speech")
        #expect(candidate.maxTokens == 900)

        // База не мутируется.
        #expect(base.textApiKey == "gsk_text")
    }

    // MARK: - Списки выбора

    @Test("Списки: темы Black/White, пять языков с подписями эталона")
    func options() {
        #expect(SettingsForm.themeOptions.map(\.value) == ["dark", "light"])
        #expect(SettingsForm.themeOptions.map(\.label) == ["Black", "White"])
        #expect(SettingsForm.languageOptions.map(\.value) == ["auto", "en", "ru", "hi", "hinglish"])
        #expect(SettingsForm.languageOptions[0].label == "Auto — answer in the language of the question")
        #expect(SettingsForm.languageOptions[3].label == "Hindi (हिंदी)")
        #expect(SettingsForm.languageOptions[4].label == "Hinglish (Hindi + English mix)")

        #expect(AppearanceTheme(rawOrDark: nil) == .dark)
        #expect(AppearanceTheme(rawOrDark: "LIGHT") == .light)
        #expect(AppearanceTheme(rawOrDark: "sepia") == .dark)
        #expect(AppearanceTheme.light.label == "White")
        #expect(AppearanceTheme.dark.label == "Black")

        var form = SettingsForm(settings: sampleSettings())
        form.theme = "nonsense"
        form.language = "hinglish"
        #expect(form.normalizedTheme == "dark")
        #expect(form.themeLabel == "Black")
        #expect(form.languageLabel == "Hinglish (Hindi + English mix)")
        form.fontSize = 3
        #expect(form.fontSizeLabel == "10px")
    }
}

@Suite("Настройки: тема/шрифт на диске")
@MainActor
struct SettingsStoreAppearanceTests {
    private func makeStore() -> (SettingsStore, MemoryAPIKeyStore, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("settings-appearance-\(UUID().uuidString)", isDirectory: true)
        let url = dir.appendingPathComponent("settings.json")
        let keys = MemoryAPIKeyStore(keys: APIKeys(speech: "sk-1", text: "gsk-2", vision: "gsk-3"))
        return (SettingsStore(fileURL: url, keyStore: keys), keys, url)
    }

    @Test("Дефолты: тема dark, шрифт 16")
    func defaults() {
        let result = SettingsMigration.normalize(raw: [:])
        #expect(result.settings.theme == "dark")
        #expect(result.settings.fontSize == 16)
        #expect(AppSettings().appearance == .dark)
        #expect(AppSettings().fontSize == 16)
    }

    @Test("Нормализация: тема и шрифт читаются, клампятся, мусор не ломает файл")
    func normalize() {
        #expect(SettingsMigration.normalize(raw: ["theme": "light"]).settings.theme == "light")
        #expect(SettingsMigration.normalize(raw: ["theme": "WHITE"]).settings.theme == "dark")
        #expect(SettingsMigration.normalize(raw: ["theme": "light", "version": 1]).dirty == false)
        #expect(SettingsMigration.normalize(raw: ["fontSize": 22]).settings.fontSize == 22)
        #expect(SettingsMigration.normalize(raw: ["fontSize": "18"]).settings.fontSize == 18)
        #expect(SettingsMigration.normalize(raw: ["fontSize": 5]).settings.fontSize == 10)
        #expect(SettingsMigration.normalize(raw: ["fontSize": 100]).settings.fontSize == 26)
        #expect(SettingsMigration.normalize(raw: ["fontSize": "abc"]).settings.fontSize == 16)

        // Файл без новых полей не помечается к перезаписи.
        let clean = SettingsMigration.normalize(raw: [
            "version": 1,
            "chatModel": "openai/gpt-oss-120b",
            "theme": "dark",
            "fontSize": 16,
        ])
        #expect(clean.dirty == false)

        // Невалидные значения — повод переписать.
        #expect(SettingsMigration.normalize(raw: ["version": 1, "theme": "sepia"]).dirty)
        #expect(SettingsMigration.normalize(raw: ["version": 1, "fontSize": 100]).dirty)
        #expect(SettingsMigration.normalize(raw: ["version": 1, "fontSize": 16, "theme": "light"]).dirty == false)
    }

    @Test("update: тема и шрифт пишутся в settings.json, ключи — в хранилище ключей")
    func updateAppearance() throws {
        let (store, keys, url) = makeStore()

        let saved = try store.update { settings in
            settings.theme = "light"
            settings.fontSize = 20
            settings.chatModel = "openai/gpt-oss-120b"
        }
        #expect(saved.theme == "light")
        #expect(saved.fontSize == 20)

        let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        #expect(raw?["theme"] as? String == "light")
        #expect(raw?["fontSize"] as? Int == 20)
        #expect(raw?["speechApiKey"] == nil)
        #expect(raw?["textApiKey"] == nil)
        #expect(raw?["version"] as? Int == SettingsMigration.currentVersion)

        // Ключи не потерялись при частичном обновлении.
        #expect(keys.keys == APIKeys(speech: "sk-1", text: "gsk-2", vision: "gsk-3"))
        #expect(store.load().speechApiKey == "sk-1")
        #expect(store.load().theme == "light")

        // Кламп при записи: шрифт 999 → 26, тема «sepia» → dark.
        let clamped = try store.update { settings in
            settings.fontSize = 999
            settings.theme = "sepia"
        }
        #expect(clamped.fontSize == 26)
        #expect(clamped.theme == "dark")
    }

    @Test("update из формы: поля формы + сохранение ключей в хранилище")
    func updateFromForm() throws {
        let (store, keys, url) = makeStore()
        var form = SettingsForm(settings: store.load())
        form.textApiKey = " gsk-new-key "
        form.speechBaseUrl = " https://api.deepseek.com "
        form.contextLimit = "8000"
        form.language = "ru"
        form.theme = "light"
        form.fontSize = 14

        let saved = try store.update { form.apply(to: &$0) }
        #expect(saved.textApiKey == "gsk-new-key")
        #expect(saved.speechBaseUrl == "https://api.deepseek.com")
        #expect(saved.contextLimit == 8000)
        #expect(saved.language == "ru")
        #expect(saved.theme == "light")
        #expect(saved.fontSize == 14)
        #expect(keys.keys.text == "gsk-new-key")
        #expect(keys.keys.speech == "sk-1")

        let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        #expect(raw?["textApiKey"] == nil)
        #expect(raw?["language"] as? String == "ru")
        #expect(raw?["contextLimit"] as? Int == 8000)
    }

    @Test("hotkeys: чтение с обрезкой, запись только при наличии переопределений")
    func hotkeysOverrides() throws {
        let parsed = SettingsMigration.normalize(raw: [
            "version": 1,
            "hotkeys": ["live": " ⌘⇧L ", "nope": 5],
        ])
        #expect(parsed.settings.hotkeys == ["live": "⌘⇧L"])
        #expect(SettingsMigration.normalize(raw: [:]).settings.hotkeys.isEmpty)

        let canonical = SettingsMigration.normalizedForSave(AppSettings(hotkeys: [
            " live ": " ⌘⇧L ",
            "": "x",
            "quit": "   ",
        ]))
        #expect(canonical.hotkeys == ["live": "⌘⇧L"])

        let (store, _, url) = makeStore()
        let saved = try store.update { $0.hotkeys = ["live": "⌘⇧L"] }
        #expect(saved.hotkeys == ["live": "⌘⇧L"])
        let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        #expect((raw?["hotkeys"] as? [String: String]) == ["live": "⌘⇧L"])
        #expect(store.load().hotkeys == ["live": "⌘⇧L"])

        // Форма настроек не стирает переопределения.
        let form = SettingsForm(settings: store.load())
        let candidate = form.candidate(basedOn: store.load())
        #expect(candidate.hotkeys == ["live": "⌘⇧L"])

        // Пустой словарь — ключа в файле нет.
        let cleared = try store.update { $0.hotkeys = [:] }
        #expect(cleared.hotkeys.isEmpty)
        let clearedRaw = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        #expect(clearedRaw?["hotkeys"] == nil)
    }
}
