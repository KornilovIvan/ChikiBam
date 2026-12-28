import AppKit
import ChikiBamCore

/// Служебный режим шага 26: окно настроек без запуска приложения.
/// `ChikiBam --settings-test [--png /tmp/settings]`
@MainActor
enum SettingsTestCommand {
    /// Фейковый транспорт для «Check keys» (без сети).
    private final class ProbeTransport: HTTPTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var failingKey: String?

        init(failingKey: String? = nil) {
            self.failingKey = failingKey
        }

        func setFailingKey(_ key: String?) {
            lock.lock()
            failingKey = key
            lock.unlock()
        }

        private var currentFailingKey: String? {
            lock.lock()
            defer { lock.unlock() }
            return failingKey
        }

        func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let url = request.url?.absoluteString ?? ""
            let auth = request.value(forHTTPHeaderField: "Authorization") ?? ""
            let isSpeech = request.httpMethod == "POST"
            var status = 200
            var body = Data("{\"data\":[]}".utf8)
            if isSpeech {
                body = Data("{\"text\":\"\"}".utf8)
            }
            if let failing = currentFailingKey, auth == "Bearer \(failing)" {
                status = 401
                body = Data("{\"error\":{\"message\":\"Invalid API Key\"}}".utf8)
            }
            let response = HTTPURLResponse(
                url: URL(string: url)!,
                statusCode: status,
                httpVersion: "HTTP/1.1",
                headerFields: [:]
            )!
            return (body, response)
        }

        func stream(for request: URLRequest) async throws -> (HTTPLineStream, HTTPURLResponse) {
            let stream = AsyncThrowingStream<String, Error> { continuation in
                continuation.finish()
            }
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: [:]
            )!
            return (HTTPLineStream(stream: stream), response)
        }
    }

    static func runIfRequested(_ arguments: [String]) async -> Int32? {
        guard arguments.contains("--settings-test") else { return nil }
        let pngBase = value(after: "--png", in: arguments)

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let size = NSSize(width: 780, height: 460)
        let root = PanelRootView(frame: NSRect(origin: .zero, size: size))
        root.autoresizingMask = [.width, .height]
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.contentView = root
        window.setFrameOrigin(NSPoint(x: 80, y: 80))
        window.orderFrontRegardless()

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("chiki-settings-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let settingsURL = dir.appendingPathComponent("settings.json")
        let keyStore = FileAPIKeyStore(fileURL: dir.appendingPathComponent("keys.json"))
        let store = SettingsStore(fileURL: settingsURL, keyStore: keyStore)

        let settings = root.settingsView
        var failures = 0

        func check(_ condition: Bool, _ message: String) {
            if !condition {
                failures += 1
                print("settings-test: FAIL \(message)")
            }
        }

        func refresh() {
            root.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }

        func snapshot(_ name: String) {
            guard let pngBase else { return }
            if let file = writePNG(root, base: pngBase, name: name) {
                print("settings-test: png \(file.path)")
            } else {
                print("settings-test: FAIL png \(name)")
                failures += 1
            }
        }

        /// Прокрутить настройки к самому низу (кнопки и строки проверки ключей).
        func scrollToBottom() {
            let clip = settings.scrollView.contentView
            let maxY = max(0, settings.contentHeight - clip.bounds.height)
            clip.scroll(to: NSPoint(x: 0, y: maxY))
            settings.scrollView.reflectScrolledClipView(clip)
            refresh()
        }

        func colorString(_ color: NSColor?) -> String {
            guard let color = color?.usingColorSpace(.sRGB) else { return "nil" }
            let r = Int((color.redComponent * 255).rounded())
            let g = Int((color.greenComponent * 255).rounded())
            let b = Int((color.blueComponent * 255).rounded())
            let a = Int((color.alphaComponent * 100).rounded())
            return "\(r),\(g),\(b)@\(a)"
        }

        func layerColor(_ layer: CALayer?) -> String {
            colorString(layer?.backgroundColor.flatMap { NSColor(cgColor: $0) })
        }

        // Та же проводка, что в AppDelegate, но на temp-хранилище.
        settings.onThemeChange = { value in
            _ = try? store.update { $0.theme = value }
            PanelTheme.apply(
                theme: AppearanceTheme(rawOrDark: value),
                fontSize: PanelTheme.fontSize
            )
            root.applyTheme()
            refresh()
        }
        settings.onFontSizeChange = { value in
            _ = try? store.update { $0.fontSize = value }
            PanelTheme.apply(theme: PanelTheme.theme, fontSize: CGFloat(SettingsForm.clampFont(value)))
            root.applyTheme()
            refresh()
        }

        // «Сохранение» из формы (тот же путь, что AppDelegate.saveSettings).
        func saveFromForm() throws {
            let form = settings.form
            let saved = try store.update { form.apply(to: &$0) }
            print(
                "settings-test: saved theme=\(saved.theme) fontSize=\(saved.fontSize)"
                    + " language=\(saved.language) contextLimit=\(saved.contextLimit)"
                    + " model=\(saved.chatModel)"
            )
        }

        // 1. Стартовое состояние: тёмная тема, форма заполнена дефолтами.
        PanelTheme.apply(theme: .dark, fontSize: CGFloat(SettingsForm.defaultFontSize))
        root.applyTheme()
        let initial = store.load()
        settings.load(SettingsForm(settings: initial))
        root.setSettingsVisible(true)
        refresh()

        print(
            "settings-test: open frame=\(Int(settings.frame.width))x\(Int(settings.frame.height))"
                + " contentHidden=\(root.content.isHidden) inputHidden=\(root.inputBar.isHidden)"
                + " theme=\(settings.displayedTheme) font=\(settings.displayedFontSize)"
                + " language=\(settings.displayedLanguage)"
                + " scroll=\(Int(settings.contentHeight))"
        )
        check(settings.frame.width == root.bounds.width, "settings width = window width")
        check(settings.frame.height == root.bounds.height - PanelTheme.headerHeight, "settings under header")
        check(root.content.isHidden, "stage hidden while settings open")
        check(root.inputBar.isHidden, "input bar hidden while settings open")
        check(settings.displayedTheme == "dark", "default theme dark")
        check(settings.displayedFontSize == "16px", "default font 16px")
        check(settings.displayedLanguage == "auto", "default language auto")
        check(settings.form == SettingsForm(settings: initial), "form prefilled from settings")
        check(settings.contentHeight > settings.frame.height, "settings content scrolls")
        snapshot("open")

        // 2. Тема: White (light) применяется сразу и сохраняется в settings.json.
        settings.themeSelect.pick(value: "light")
        refresh()
        let lightBg = layerColor(root.layer)
        let lightText = colorString(PanelTheme.text)
        let lightMuted = colorString(PanelTheme.muted)
        let lightSummary = "theme=\(PanelTheme.theme.rawValue) bg=\(lightBg)"
            + " text=\(lightText) muted=\(lightMuted)"
        print("settings-test: light \(lightSummary)")
        check(PanelTheme.theme == .light, "light theme applied")
        check(lightBg == "255,255,255@96", "light window background")
        check(lightText == "17,17,17@100", "light text color")
        check(colorString(PanelTheme.sunken) == "0,0,0@4", "light sunken color")
        check(store.load().theme == "light", "theme persisted")
        snapshot("light")

        // 2a. Лента, сайдбар и шапка тоже перекрашиваются (светлая тема).
        var model = TranscriptModel()
        model.ask("What is TCP?")
        model.answerStarted(id: 1, question: "What is TCP?")
        model.delta(id: 1, text: "TCP is a transport protocol.")
        model.completed(id: 1)
        root.setSettingsVisible(false)
        root.setSidebarVisible(true)
        root.sidebar.update(
            chats: [Chat(id: "c1", title: "What is TCP?", updatedAt: 2)],
            activeID: "c1"
        )
        root.updateConversation(model)
        refresh()
        let lightConversationColor = colorString(
            root.conversation.textView.textStorage?.attribute(
                .foregroundColor,
                at: 0,
                effectiveRange: nil
            ) as? NSColor
        )
        let lightSidebarBg = layerColor(root.sidebar.layer)
        print(
            "settings-test: light chat text=\(lightConversationColor)"
                + " sidebar=\(lightSidebarBg) rows=\(root.sidebar.displayedRows.count)"
        )
        check(lightConversationColor == "17,17,17@100", "conversation text uses light color")
        check(lightSidebarBg == "0,0,0@4", "sidebar background light sunken")
        check(root.conversation.renderedText.contains("What is TCP?"), "conversation restored after theme switch")
        snapshot("light-chat")
        root.setSidebarVisible(false)
        root.setSettingsVisible(true)
        refresh()

        // 2b. Обратно Black (dark).
        settings.themeSelect.pick(value: "dark")
        refresh()
        let darkBg = layerColor(root.layer)
        print("settings-test: dark bg=\(darkBg)")
        check(PanelTheme.theme == .dark, "dark theme back")
        check(darkBg == "8,8,8@94", "dark window background")
        check(store.load().theme == "dark", "dark theme persisted")
        snapshot("dark")

        // 3. Шрифт: A−/A+ шагами по 1 px, кламп 10…26, перерисовка ленты.
        settings.fontDownButton.performClick(nil)
        refresh()
        check(settings.displayedFontSize == "15px", "A− → 15px")
        check(PanelTheme.fontSize == 15, "theme fontSize 15")
        check(store.load().fontSize == 15, "font size persisted")
        settings.fontUpButton.performClick(nil)
        settings.fontUpButton.performClick(nil)
        refresh()
        check(settings.displayedFontSize == "17px", "A+ twice → 17px")
        check(PanelTheme.fontSize == 17, "theme fontSize 17")

        // Лента перерисовывается новым размером.
        root.setSettingsVisible(false)
        refresh()
        root.updateConversation(model)
        refresh()
        check(root.conversation.styler.style.fontSize == 17, "conversation styler uses settings font")
        let styled = root.conversation.renderedText
        check(styled.contains("What is TCP?"), "conversation rendered")
        // Возвращаемся в настройки для дальнейших проверок.
        root.setSettingsVisible(true)
        refresh()

        // Кламп сверху и снизу.
        settings.load(SettingsForm(settings: AppSettings(fontSize: 26)))
        for _ in 0..<3 { settings.fontUpButton.performClick(nil) }
        refresh()
        check(settings.displayedFontSize == "26px", "font clamps at 26")
        settings.load(SettingsForm(settings: AppSettings(fontSize: 10)))
        for _ in 0..<3 { settings.fontDownButton.performClick(nil) }
        refresh()
        check(settings.displayedFontSize == "10px", "font clamps at 10")

        // Восстанавливаем рабочую форму.
        settings.load(SettingsForm(settings: store.load()))
        refresh()

        // 4. Язык: выбор из списка (значения эталона).
        settings.languageSelect.pick(value: "ru")
        check(settings.displayedLanguage == "ru", "language pick ru")
        check(settings.form.language == "ru", "form language ru")
        settings.languageSelect.pick(value: "hinglish")
        check(settings.form.language == "hinglish", "language pick hinglish")
        settings.languageSelect.pick(value: "ru")

        // 5. Три блока серверов + contextLimit → Save через SettingsStore.update.
        settings.speechBaseUrl.value = " https://api.deepseek.com "
        settings.speechApiKey.value = " sk-speech-cli "
        settings.sttModel.value = "whisper-large-v3-turbo"
        settings.textBaseUrl.value = "https://api.groq.com/openai/v1"
        settings.textApiKey.value = " gsk_text_cli "
        settings.chatModel.value = " openai/gpt-oss-120b "
        settings.contextLimit.value = " 8000 "
        settings.visionBaseUrl.value = "https://api.groq.com/openai/v1"
        settings.visionApiKey.value = "gsk_vision_cli"
        settings.visionModel.value = "qwen/qwen3.8-27b"
        let expectedFontSize = settings.form.fontSize
        try? saveFromForm()

        let saved = store.load()
        check(saved.speechBaseUrl == "https://api.deepseek.com", "speech url trimmed/saved")
        check(saved.speechApiKey == "sk-speech-cli", "speech key saved")
        check(saved.textApiKey == "gsk_text_cli", "text key saved")
        check(saved.visionApiKey == "gsk_vision_cli", "vision key saved")
        check(saved.chatModel == "openai/gpt-oss-120b", "chat model saved")
        check(saved.contextLimit == 8000, "contextLimit saved")
        check(saved.language == "ru", "language saved")
        check(keyStore.load() == APIKeys(speech: "sk-speech-cli", text: "gsk_text_cli", vision: "gsk_vision_cli"), "keys in key store")

        let rawJSON = (try? JSONSerialization.jsonObject(with: Data(contentsOf: settingsURL))) as? [String: Any]
        check(rawJSON?["speechApiKey"] == nil, "no speech key in settings.json")
        check(rawJSON?["textApiKey"] == nil, "no text key in settings.json")
        check(rawJSON?["visionApiKey"] == nil, "no vision key in settings.json")
        check(rawJSON?["contextLimit"] as? Int == 8000, "contextLimit in file")
        check(rawJSON?["theme"] as? String == "dark", "theme in file")
        check(rawJSON?["fontSize"] as? Int == expectedFontSize, "fontSize in file")
        check(expectedFontSize == 17, "font size from A± clicks persisted")
        check(rawJSON?["chatModel"] as? String == "openai/gpt-oss-120b", "chatModel in file")

        // Мусор в contextLimit: пусто → 500, «abc» → 16000 (как contextLimitOf эталона).
        settings.contextLimit.value = ""
        try? saveFromForm()
        check(store.load().contextLimit == 500, "empty contextLimit → 500")
        settings.contextLimit.value = "abc"
        try? saveFromForm()
        check(store.load().contextLimit == 16_000, "garbage contextLimit → 16000")
        settings.contextLimit.value = " 8000 "
        try? saveFromForm()

        // 6. Check keys: строки Speech/Text/Images из KeyProbe.
        let transport = ProbeTransport()
        let candidate = settings.form.candidate(basedOn: store.load())

        settings.setCheckingKeys(true)
        refresh()
        check(settings.isCheckingKeys, "checking state on")
        check(!settings.checkKeysButton.isEnabled, "check button disabled while checking")
        check(settings.displayedKeyCheck == "Checking…", "checking text")

        let okLines = await KeyProbe(transport: transport).checkAll(settings: candidate)
        settings.setCheckingKeys(false)
        settings.setKeyCheck(okLines)
        refresh()
        print("settings-test: keys ok → \(settings.displayedKeyCheck.replacingOccurrences(of: "\n", with: " | "))")
        check(okLines.map(\.label) == ["Speech", "Text", "Images"], "three lines speech/text/images")
        check(okLines.allSatisfy(\.ok), "all keys ok")
        check(settings.displayedKeyCheck == "Speech: Key works\nText: Key works\nImages: Key works", "ok lines rendered")
        check(!settings.keyCheckIsBad, "ok lines not red")
        check(settings.checkKeysButton.isEnabled, "check button enabled again")
        scrollToBottom()
        snapshot("keys-ok")

        transport.setFailingKey("gsk_text_cli")
        let badLines = await KeyProbe(transport: transport).checkAll(settings: candidate)
        settings.setKeyCheck(badLines)
        refresh()
        print("settings-test: keys bad → \(settings.displayedKeyCheck.replacingOccurrences(of: "\n", with: " | "))")
        check(badLines.count == 3, "three lines on failure")
        check(badLines[0].ok, "speech still ok")
        check(!badLines[1].ok, "text key flagged")
        check(badLines[1].message.contains("Invalid API Key"), "probe message shown")
        check(badLines[1].label == "Text", "failed line labeled Text")
        check(settings.keyCheckIsBad, "bad lines marked red")
        check(settings.displayedKeyCheck.contains("Text: "), "bad line rendered")
        scrollToBottom()
        snapshot("keys-bad")

        // 7. «Check hidden»: кнопка закрывает настройки и запускает StealthCheck.
        var hiddenChecks = 0
        settings.onCheckHidden = {
            root.setSettingsVisible(false)
            hiddenChecks += 1
            refresh()
        }
        settings.checkHiddenButton.performClick(nil)
        check(hiddenChecks == 1, "Check hidden fired")
        check(!root.isSettingsVisible, "settings closed by Check hidden")
        check(!root.content.isHidden, "stage back after check hidden")

        // «← Back to chat» и «Save» закрывают настройки.
        var backCount = 0
        settings.onBack = {
            root.setSettingsVisible(false)
            backCount += 1
            refresh()
        }
        root.setSettingsVisible(true)
        refresh()
        settings.backButton.performClick(nil)
        check(backCount == 1, "Back to chat fired")
        check(!root.isSettingsVisible, "settings closed by back")
        check(!root.content.isHidden && !root.inputBar.isHidden, "stage and input back")

        var saveCount = 0
        settings.onSave = {
            saveCount += 1
            root.setSettingsVisible(false)
            refresh()
        }
        root.setSettingsVisible(true)
        refresh()
        settings.saveButton.performClick(nil)
        check(saveCount == 1, "Save fired")
        check(!root.isSettingsVisible, "settings closed by save")

        // 8. «Settings saved» — то, что AppDelegate показывает в подписи шапки.
        root.updateHeader(mic: MicState(), notice: "Settings saved", noticeBusy: false, stealthText: "", now: 0)
        check(root.header.displayedSub == "Settings saved", "Settings saved notice in header")

        // 9. После «перезапуска» настройки читаются с диска (включая тему/шрифт).
        let reloaded = SettingsStore(fileURL: settingsURL, keyStore: keyStore).load()
        check(reloaded == saved, "settings round-trip")
        check(reloaded.theme == "dark" && reloaded.fontSize == expectedFontSize, "appearance round-trip")
        check(SettingsForm(settings: reloaded).contextLimit == "8000", "form from disk")

        window.orderOut(nil)
        print("settings-test: failures=\(failures)")
        return failures == 0 ? 0 : 1
    }

    private static func writePNG(_ view: NSView, base: String, name: String) -> URL? {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return nil }
        let url = URL(fileURLWithPath: "\(base)-\(name).png")
        do {
            try data.write(to: url)
            return url
        } catch {
            return nil
        }
    }

    private static func value(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else {
            return nil
        }
        return arguments[index + 1]
    }
}
