import AppKit
import ChikiBamCore

/// Точка входа в жизненный цикл приложения. UI (панель-оверлей) появится на следующих шагах.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {

    private let singleInstance = SingleInstance()
    private var panel: OverlayPanel?
    private var windowState: OverlayWindowState?
    private var stealth: StealthController?
    private var hotkeys: HotkeyCenter?
    private var screenPermission: ScreenPermissionController?
    private let screenshotService = ScreenshotService()
    private var stealthCheck: StealthCheckController?
    private var appController: AppController?
    private var liveAudio: LiveAudioSession?
    private var rootView: PanelRootView?
    /// Уведомление в подписи шапки (статус AppController или локальное, например «Opacity 50%»).
    private var noticeText = ""
    private var noticeBusy = false
    private var localNoticeTask: Task<Void, Never>?
    /// Состояние панели решения по чатам (вкладка Talk/Solution запоминается для каждого чата).
    private var solutionStore = SolutionStore()
    private var solutionChatID = ""
    /// Настройки на диске (шаг 26): чтение/запись `settings.json` + ключи.
    private lazy var settingsStore = SettingsStore(keyStore: APIKeyStoreFactory.make())

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Второй экземпляр просит первый показать окно и сразу выходит.
        guard singleInstance.claim() else {
            exit(EXIT_SUCCESS)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Приложение — фоновый оверлей: без иконки в Dock и без главного меню.
        NSApp.setActivationPolicy(.accessory)
        installEditMenu()
        observeShowRequests()
        observeSystemChanges()

        // Однократный перенос настроек/ключей/чатов из EasySobes (шаг 16).
        importFromEasySobesIfNeeded()

        // Связка AppController + ChatsController + Live (шаг 21).
        startAppController()

        // Глобальные хоткеи: дефолты ⌃⌥… + переопределения из settings.json (hotkeys).
        registerHotkeys()

        // Отладочный запуск оверлея без онбординга разрешения: `ChikiBam --show-panel`.
        if CommandLine.arguments.contains("--show-panel") {
            showPanel()
            return
        }

        // Оверлей показываем после онбординга разрешения на запись экрана.
        let permission = ScreenPermissionController { [weak self] in
            self?.showPanel()
            self?.runStealthCheckOnStart()
        }
        screenPermission = permission
        permission.start()
    }

    /// Перенос данных из Electron-версии при первом запуске (шаг 16).
    private func importFromEasySobesIfNeeded() {
        let keyStore = APIKeyStoreFactory.make()
        let summary = EasySobesImporter.importIfNeeded(keyStore: keyStore)
        let storage = AppSignature.isDevSigned ? "file" : "keychain"
        AppLog.shared.write(
            "settings import: \(summary.reason) (chats=\(summary.chats), keys=\(summary.keys), store=\(storage))"
        )
        let settings = SettingsStore(keyStore: keyStore).load()
        AppLog.shared.write(
            "settings: loaded (keys=\(APIKeys(settings: settings).count), model=\(settings.chatModel), language=\(settings.language))"
        )
    }

    /// Временный запуск StealthCheck при старте (кнопка в UI появится на шаге 26).
    private func runStealthCheckOnStart() {
        guard let panel else { return }
        let check = StealthCheckController()
        stealthCheck = check
        Task { await check.run(panel: panel) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotkeys?.unregisterAll()
        windowState?.flushSave()
        appController?.flush()
    }

    /// Связка вопросов/Live/чатов + звуковой мост (шаг 21).
    private func startAppController() {
        let wiring = AppWiring.make(screenshotService: screenshotService)
        appController = wiring.controller
        liveAudio = wiring.audio
        wiring.controller.onEvent = { [weak self] event in
            self?.handleAppEvent(event)
        }
        wiring.controller.loadChats()
        let chats = wiring.controller.chats
        AppLog.shared.write(
            "chats: loaded \(chats.chats.count), active=\(chats.activeID), title=\(chats.activeChat.title)"
        )
    }

    // MARK: - Горячие клавиши

    /// Итоговые биндинги (дефолты + переопределения из `settings.json`).
    private var hotkeyBindings: [HotkeyAction: HotkeySpec] = HotkeyDefaults.bindings

    private func registerHotkeys() {
        let center = HotkeyCenter { [weak self] action in
            self?.handleHotkey(action)
        }
        let resolved = HotkeyConfig.resolve(overrides: appController?.settings.hotkeys ?? [:])
        hotkeyBindings = resolved.bindings
        for issue in resolved.issues {
            AppLog.shared.write("hotkeys: \(issue)")
        }
        let failed = center.register(resolved.bindings)
        hotkeys = center
        AppLog.shared.write(
            "hotkeys: \(resolved.bindings.count - failed.count) registered"
                + (failed.isEmpty ? "" : ", failed: \(failed.map(\.rawValue).sorted())")
        )
        applyHotkeysToHint()
    }

    /// Подсказка на пустом экране показывает актуальные комбинации.
    private func applyHotkeysToHint() {
        rootView?.conversation.hintView.setRows(Hint.rows(bindings: hotkeyBindings))
    }

    private func handleHotkey(_ action: HotkeyAction) {
        AppLog.shared.write("hotkey: \(action.rawValue)")
        switch action {
        case .toggleOverlay:
            toggleOverlay()
        case .focusInput:
            showPanel()
            panel?.focus()
            rootView?.focusInput()
        case .clickThrough:
            stealth?.toggleClickThrough()
        case .opacityDown:
            stealth?.adjustOpacity(by: -StealthSettings.opacityStep)
        case .opacityUp:
            stealth?.adjustOpacity(by: StealthSettings.opacityStep)
        case .moveUp:
            windowState?.moveBy(dx: 0, dy: 40)
        case .moveDown:
            windowState?.moveBy(dx: 0, dy: -40)
        case .moveLeft:
            windowState?.moveBy(dx: -40, dy: 0)
        case .moveRight:
            windowState?.moveBy(dx: 40, dy: 0)
        case .quit:
            NSApp.terminate(nil)
        case .screenshot:
            appController?.askScreen()
        case .live:
            appController?.toggleLive()
        case .recordNow:
            Task { [weak self] in await self?.appController?.toggleRecord() }
        case .clear:
            appController?.clearAll()
        }
    }

    private func toggleOverlay() {
        guard let panel else {
            // Панель ещё не создана (сидим в онбординге разрешения) — показываем.
            showPanel()
            return
        }
        if panel.isVisible {
            panel.hide()
        } else {
            panel.show()
        }
    }

    // MARK: - Панель-оверлей

    private func showPanel() {
        var created = false
        if panel == nil {
            // Тема и размер шрифта из настроек — до создания видов, чтобы они
            // сразу рисовались правильной палитрой.
            let initial = appController?.settings ?? AppSettings()
            PanelTheme.apply(
                theme: initial.appearance,
                fontSize: CGFloat(SettingsForm.clampFont(initial.fontSize))
            )
            let panel = OverlayPanel()
            let state = OverlayWindowState(panel: panel)
            state.restoreOrPlaceInitial()
            let stealth = StealthController(panel: panel, windowState: state)
            let root = PanelRootView(frame: NSRect(origin: .zero, size: panel.frame.size))
            root.autoresizingMask = [.width, .height]
            panel.contentView = root
            configurePanelActions(root)
            root.onTick = { [weak self] in self?.refreshHeader() }
            stealth.onChange = { [weak self] status in
                self?.handleStealthChange(status)
            }
            self.panel = panel
            self.windowState = state
            self.stealth = stealth
            self.rootView = root
            observeWindowChanges(panel)
            handleStealthChange(stealth.status)
            refreshHeader()
            refreshInput()
            if let controller = appController {
                // Состояние списка чатов хранится в window-state.json (`chatsOpen`).
                controller.chats.setSidebarOpen(state.chatsOpen)
                root.updateConversation(controller.model)
                handleSolutionEvent(controller.model.lastSolution)
                AppLog.shared.write("conversation: \(controller.model.conversationBlocks.count) blocks restored")
            }
            root.setSidebarVisible(appController?.chats.isSidebarOpen ?? true)
            refreshSidebar()
            applyHotkeysToHint()
            created = true
        }
        panel?.show()
        refreshHeader()
        if created, let panel {
            AppLog.shared.write(
                "panel: shown \(Int(panel.frame.width))x\(Int(panel.frame.height))"
                    + " (header=\(Int(PanelTheme.headerHeight)), input=\(Int(PanelTheme.footerHeight)))"
            )
        }
    }

    // MARK: - Действия UI (шаг 22)

    private func configurePanelActions(_ root: PanelRootView) {
        root.header.settingsButton.onClick = { [weak self] in
            self?.toggleSettings()
        }
        root.header.hideButton.onClick = { [weak self] in
            self?.panel?.hide()
        }
        root.inputBar.onSend = { [weak self] in self?.submitTyped() }
        root.inputBar.onSendScreen = { [weak self] in self?.submitScreen() }
        root.inputBar.onToggleLive = { [weak self] in self?.appController?.toggleLive() }
        root.inputBar.onContext = { [weak self] in
            self?.openContextSheet()
        }
        root.inputBar.onQuestions = { [weak self] in
            self?.openQuestionsSheet()
        }
        root.inputBar.onTextChange = { [weak self] in self?.refreshInput() }
        root.conversation.onAction = { [weak self] action in
            self?.handleConversationAction(action)
        }
        root.stage.onSelectTab = { [weak self] tab in
            self?.selectSolutionTab(tab)
        }
        root.stage.solutionPanel.onClose = { [weak self] in
            self?.dismissSolution()
        }
        root.header.chatsButton.onClick = { [weak self] in
            self?.appController?.chats.setSidebarOpen(true)
        }
        root.sidebar.onHide = { [weak self] in
            self?.appController?.chats.setSidebarOpen(false)
        }
        root.sidebar.onNew = { [weak self] in
            self?.appController?.newChat()
        }
        root.sidebar.onSelect = { [weak self] id in
            self?.appController?.selectChat(id: id)
        }
        root.sidebar.onRename = { [weak self] id, title in
            self?.appController?.chats.rename(id: id, title: title)
        }
        root.sidebar.onDelete = { [weak self] id in
            self?.appController?.deleteChat(id: id)
        }
        // Настройки (шаг 26)
        root.settingsView.onBack = { [weak self] in self?.closeSettings() }
        root.settingsView.onSave = { [weak self] in self?.saveSettings() }
        root.settingsView.onCheckKeys = { [weak self] in self?.checkSettingsKeys() }
        root.settingsView.onCheckHidden = { [weak self] in self?.runSettingsStealthCheck() }
        root.settingsView.onThemeChange = { [weak self] value in
            self?.persistAppearance { $0.theme = value }
        }
        root.settingsView.onFontSizeChange = { [weak self] value in
            self?.persistAppearance { $0.fontSize = value }
        }
        // Контекст и вопросы (шаг 27)
        root.contextSheet.onCancel = { [weak self] in self?.closeContextSheet() }
        root.contextSheet.onSave = { [weak self] text in self?.saveContextSheet(text) }
        root.questionsSheet.onClose = { [weak self] in self?.closeQuestionsSheet() }
        root.questionsSheet.onCopy = { [weak self] questions in self?.copyQuestions(questions) }
    }

    // MARK: - Контекст и вопросы (шаг 27)

    /// «Add context»: окно контекста активного чата (эталон: `openContext`).
    private func openContextSheet() {
        guard let root = rootView, let controller = appController else { return }
        let chat = controller.chats.activeChat
        root.contextSheet.open(
            title: ContextSheet.title(chatTitle: chat.title),
            text: chat.context,
            limit: controller.settings.contextLimit
        )
        root.setContextSheetVisible(true)
        root.layoutSubtreeIfNeeded()
        root.window?.makeFirstResponder(root.contextSheet.editor)
        AppLog.shared.write("context: opened (chat=\(chat.id), limit=\(controller.settings.contextLimit))")
    }

    private func closeContextSheet() {
        rootView?.setContextSheetVisible(false)
    }

    /// «Save»: контекст в чат (AppController сам покажет «Context saved…» / «Context cleared»).
    private func saveContextSheet(_ text: String) {
        if let controller = appController {
            _ = controller.setChatContext(text, for: controller.chats.activeID)
        }
        closeContextSheet()
    }

    /// «Questions»: список вопросов интервьюера из чата (эталон: `openQuestions`).
    private func openQuestionsSheet() {
        guard let root = rootView, let controller = appController else { return }
        let chat = controller.chats.activeChat
        let questions = QuestionsSheet.items(messages: chat.messages, turns: chat.turns)
        root.questionsSheet.open(questions: questions)
        root.setQuestionsSheetVisible(true)
        root.layoutSubtreeIfNeeded()
        root.window?.makeFirstResponder(root.questionsSheet)
        AppLog.shared.write("questions: opened (\(questions.count))")
    }

    private func closeQuestionsSheet() {
        rootView?.setQuestionsSheetVisible(false)
    }

    /// «Copy» в окне вопросов: «1. …» в буфер + тост «Copied N questions».
    private func copyQuestions(_ questions: [String]) {
        guard !questions.isEmpty else {
            showLocalNotice(QuestionsSheet.copyNotice(count: 0))
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(QuestionsSheet.copyText(questions), forType: .string)
        let notice = QuestionsSheet.copyNotice(count: questions.count)
        rootView?.showToast(notice)
        AppLog.shared.write("questions: copied \(questions.count)")
    }

    // MARK: - Настройки (шаг 26)

    private func toggleSettings() {
        guard let root = rootView else { return }
        if root.isSettingsVisible {
            closeSettings()
        } else {
            openSettings()
        }
    }

    private func openSettings() {
        guard let root = rootView, let controller = appController else { return }
        root.settingsView.load(SettingsForm(settings: controller.settings))
        root.setSettingsVisible(true)
        root.layoutSubtreeIfNeeded()
    }

    private func closeSettings() {
        rootView?.setSettingsVisible(false)
        rootView?.layoutSubtreeIfNeeded()
    }

    /// «Save»: `SettingsStore.update` (мердж в файл на диске, ключи — в активное
    /// хранилище) → перезагрузка настроек → закрыть и сказать «Settings saved».
    private func saveSettings() {
        guard let root = rootView else { return }
        let form = root.settingsView.form
        do {
            let saved = try settingsStore.update { form.apply(to: &$0) }
            AppLog.shared.write(
                "settings: saved (theme=\(saved.theme), fontSize=\(saved.fontSize), "
                    + "language=\(saved.language), contextLimit=\(saved.contextLimit))"
            )
            appController?.reloadSettings()
            closeSettings()
            showLocalNotice("Settings saved")
        } catch {
            AppLog.shared.write("settings: save failed: \(error)")
            showLocalNotice("Could not save settings")
        }
    }

    /// «Check keys»: проверка ключей из формы (`KeyProbe` → Speech/Text/Images).
    private func checkSettingsKeys() {
        guard let root = rootView, let controller = appController else { return }
        let form = root.settingsView.form
        let candidate = form.candidate(basedOn: controller.settings)
        root.settingsView.setCheckingKeys(true)
        Task { [weak self] in
            let lines = await KeyProbe(log: { AppLog.shared.write($0) }).checkAll(settings: candidate)
            AppLog.shared.write(
                "settings: check keys → "
                    + lines.map { "\($0.label):\($0.ok ? "ok" : "bad")" }.joined(separator: ", ")
            )
            guard let self else { return }
            self.rootView?.settingsView.setCheckingKeys(false)
            self.rootView?.settingsView.setKeyCheck(lines)
        }
    }

    /// «Check hidden»: снять экран и показать, что видят зрители шаринга.
    private func runSettingsStealthCheck() {
        closeSettings()
        guard let panel else { return }
        noticeText = "Capturing…"
        noticeBusy = true
        refreshHeader()
        let check = StealthCheckController()
        stealthCheck = check
        Task { [weak self] in
            await check.run(panel: panel)
            guard let self else { return }
            self.noticeText = ""
            self.noticeBusy = false
            self.refreshHeader()
        }
    }

    /// Тема/шрифт применяются сразу (как в эталоне — без кнопки Save),
    /// а сохраняются в `settings.json` через `SettingsStore.update`.
    private func persistAppearance(_ mutate: @escaping (inout AppSettings) -> Void) {
        do {
            _ = try settingsStore.update(mutate)
        } catch {
            AppLog.shared.write("settings: appearance save failed: \(error)")
        }
        appController?.reloadSettings()
    }

    /// Применить тему и размер шрифта к открытому окну.
    private func applyAppearance(_ settings: AppSettings) {
        let theme = settings.appearance
        let fontSize = CGFloat(SettingsForm.clampFont(settings.fontSize))
        guard PanelTheme.theme != theme || PanelTheme.fontSize != fontSize else { return }
        PanelTheme.apply(theme: theme, fontSize: fontSize)
        guard let root = rootView else { return }
        root.applyTheme()
        if let controller = appController {
            // Лента была сброшена — перерисовываем целиком новым стилем.
            root.updateConversation(controller.model)
        }
        refreshHeader()
        refreshInput()
        root.layoutSubtreeIfNeeded()
        AppLog.shared.write(
            "settings: appearance theme=\(theme.rawValue) fontSize=\(Int(fontSize))"
        )
    }

    // MARK: - Список чатов (шаг 25)

    private func refreshSidebar() {
        guard let root = rootView, let controller = appController else { return }
        root.sidebar.update(chats: controller.chats.chats, activeID: controller.chats.activeID)
    }

    /// Чипы в ленте: «Answer» (повтор вопроса/ответа), «Copy» и «Solution».
    private func handleConversationAction(_ action: ConversationAction) {
        switch action {
        case .retry(let id):
            appController?.retry(id: id)
        case .answer(let question):
            appController?.retry(question: question)
        case .copy(let text):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            rootView?.showToast("Copied")
        case .solution(let text):
            let chatID = appController?.chats.activeID ?? ""
            let narrow = rootView?.stage.isNarrow ?? false
            let state = solutionStore.mutate(chatID) { $0.open(text, narrow: narrow) }
            rootView?.updateSolution(state)
        }
    }

    // MARK: - Панель решения (шаг 24)

    /// Событие `.solution`: стрим (маркер), смена чата или очистка.
    private func handleSolutionEvent(_ text: String?) {
        let chatID = appController?.chats.activeID ?? ""
        let switched = chatID != solutionChatID
        solutionChatID = chatID
        let narrow = rootView?.stage.isNarrow ?? false
        let state = solutionStore.mutate(chatID) { state in
            // `paintChat` эталона: при смене чата запрет после «×» снимается.
            if switched { state.allowAutoOpen() }
            if let text, !text.isEmpty {
                // При загрузке чата вкладка не переключается — остаётся сохранённая.
                state.show(text, narrow: narrow, autoSwitch: !switched)
            } else {
                state.clear()
            }
        }
        rootView?.updateSolution(state)
    }

    private func selectSolutionTab(_ tab: SolutionTab) {
        let chatID = appController?.chats.activeID ?? ""
        let state = solutionStore.mutate(chatID) { $0.select(tab) }
        rootView?.updateSolution(state)
    }

    /// `×` в панели решения: закрыть и не открывать автоматически до нового ответа.
    private func dismissSolution() {
        let chatID = appController?.chats.activeID ?? ""
        let state = solutionStore.mutate(chatID) { $0.dismiss() }
        rootView?.updateSolution(state)
    }

    /// Enter / кнопка Send: вопрос из поля ввода (поле очищается всегда, как в эталоне).
    private func submitTyped() {
        guard let root = rootView else { return }
        let text = root.inputBar.text
        root.inputBar.clearText()
        appController?.askTyped(text)
        refreshInput()
    }

    /// Кнопка Send screen: текст поля уходит вместе со скриншотом (как `askScreen` эталона).
    private func submitScreen() {
        guard let root = rootView else { return }
        let text = root.inputBar.text
        root.inputBar.clearText()
        appController?.askScreen(text)
        refreshInput()
    }

    // MARK: - Состояние шапки и нижней панели

    private func handleAppEvent(_ event: AppEvent) {
        switch event {
        case .status(let text):
            localNoticeTask?.cancel()
            noticeText = text ?? ""
            noticeBusy = appController?.noticeBusy ?? false
            refreshHeader()
            refreshInput()
        case .liveChanged, .liveTranscribing, .manualRecording:
            refreshHeader()
            refreshInput()
        case .transcriptChanged:
            if let controller = appController {
                rootView?.updateConversation(controller.model)
            }
        case .runStarted:
            // `run` эталона снимает запрет после «×».
            let chatID = appController?.chats.activeID ?? ""
            let state = solutionStore.mutate(chatID) { $0.allowAutoOpen() }
            rootView?.updateSolution(state)
        case .solution(let text):
            handleSolutionEvent(text)
        case .chatsChanged:
            refreshSidebar()
        case .sidebarChanged(let open):
            rootView?.setSidebarVisible(open)
            windowState?.setChatsOpen(open)
        case .settingsChanged:
            applyAppearance(appController?.settings ?? AppSettings())
        case .log:
            break
        }
    }

    private func handleStealthChange(_ status: StealthStatus) {
        if !status.message.isEmpty {
            showLocalNotice(status.message)
        }
        refreshHeader()
    }

    private func refreshHeader() {
        guard let root = rootView, let controller = appController else { return }
        root.updateHeader(
            mic: controller.micState(),
            notice: noticeText,
            noticeBusy: noticeBusy,
            stealthText: MicStatus.stealthText(stealth?.status),
            now: Date().timeIntervalSince1970 * 1000
        )
    }

    private func refreshInput() {
        guard let root = rootView, let controller = appController else { return }
        root.updateInput(InputBarState(
            text: root.inputBar.text,
            isBusy: controller.isBusy,
            queued: controller.queuedCount,
            isLive: controller.isLive,
            isRecording: controller.isManualRecording,
            maxQueued: AppController.maxQueued
        ))
    }

    /// Уведомление шапки от UI (на 4.5 с, как `setStatus` эталона).
    private func showLocalNotice(_ text: String) {
        localNoticeTask?.cancel()
        noticeText = text
        noticeBusy = false
        refreshHeader()
        localNoticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(MicStatus.noticeSeconds))
            guard !Task.isCancelled else { return }
            self?.noticeText = ""
            self?.refreshHeader()
        }
    }

    /// Перетаскивание/ресайз окна → сохраняем состояние с задержкой.
    private func observeWindowChanges(_ panel: OverlayPanel) {
        let center = NotificationCenter.default
        center.addObserver(
            self,
            selector: #selector(handleWindowMovedOrResized(_:)),
            name: NSWindow.didMoveNotification,
            object: panel
        )
        center.addObserver(
            self,
            selector: #selector(handleWindowMovedOrResized(_:)),
            name: NSWindow.didResizeNotification,
            object: panel
        )
    }

    @objc private nonisolated func handleWindowMovedOrResized(_ notification: Notification) {
        Task { @MainActor [weak self] in
            self?.windowState?.scheduleSave()
        }
    }

    // MARK: - Скрытое меню Edit (чтобы работали ⌘C/⌘V в полях)

    /// У .accessory-приложения нет меню-бара, но ⌘C/⌘V/⌘X/⌘A/⌘Z обрабатываются главным меню —
    /// поэтому ставим скрытое меню с пунктами Edit.
    private func installEditMenu() {
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let editItem = NSMenuItem()
        editItem.submenu = editMenu
        let mainMenu = NSMenu()
        mainMenu.addItem(editItem)
        NSApp.mainMenu = mainMenu
    }

    // MARK: - Смена конфигурации дисплеев и пробуждение

    private func observeSystemChanges() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleSystemChange(_:)),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleSystemChange(_:)),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
    }

    @objc private nonisolated func handleSystemChange(_ notification: Notification) {
        Task { @MainActor [weak self] in
            // Zoom/ScreenCaptureKit сбрасывают sharingType при смене окружения — переприменяем.
            self?.panel?.pinOverlay()
            // При смене/отключении дисплеев окно может оказаться вне экрана — подгоняем.
            self?.windowState?.fitToVisibleScreens()
        }
    }

    // MARK: - Запрос «показать окно» от второго экземпляра

    private func observeShowRequests() {
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleShowRequest(_:)),
            name: AppNotifications.showOverlay,
            object: nil,
            suspensionBehavior: .deliverImmediately
        )
    }

    @objc private nonisolated func handleShowRequest(_ notification: Notification) {
        AppLog.shared.write("panel: show request from another instance")
        Task { @MainActor [weak self] in
            self?.showPanel()
        }
    }
}
