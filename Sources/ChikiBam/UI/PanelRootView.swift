import AppKit
import ChikiBamCore

/// Корневой вид оверлея (эталон: `.panel` → `.shell` → `aside.chats` + `.workspace`).
///
/// ```
/// ┌─────────┬──────────────────────────────┐
/// │ Sidebar │ Header (drag)                │
/// │ (шаг 25)├──────────────────────────────┤
/// │         │ Stage: Talk | Solution       │
/// │         │ (шаги 23/24)                 │
/// │         ├──────────────────────────────┤
/// │         │ InputBar                     │
/// └─────────┴──────────────────────────────┘
/// ```
@MainActor
final class PanelRootView: NSView {
    let sidebar = ChatsSidebarView()
    let workspace = NSView()
    let header = HeaderView()
    /// Область контента под шапкой: вкладки Talk/Solution + лента + панель решения.
    let content = NSView()
    let stage = StageView()
    let inputBar = InputBarView()
    /// Окно настроек (шаг 26): показывается вместо ленты и нижней панели.
    let settingsView = SettingsView()
    /// Окна контекста и вопросов (шаг 27) — модальные, на всю панель.
    let contextSheet = ContextSheetView()
    let questionsSheet = QuestionsSheetView()
    /// Всплывающее уведомление внизу (шаг 27).
    let toast = ToastView()

    /// Лента транскрипта (внутри `stage`).
    var conversation: ConversationView { stage.conversation }

    /// Тик 10 раз в секунду, пока вид в окне (метр и таймер шапки).
    var onTick: (() -> Void)?

    private var timer: Timer?
    private var sidebarWidth: NSLayoutConstraint?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - API

    func updateHeader(mic: MicState, notice: String, noticeBusy: Bool, stealthText: String, now: Double) {
        header.apply(mic: mic, notice: notice, noticeBusy: noticeBusy, stealthText: stealthText, now: now)
    }

    func updateInput(_ state: InputBarState) {
        inputBar.update(state)
    }

    /// Обновить ленту транскрипта (только изменившийся хвост).
    func updateConversation(_ model: TranscriptModel) {
        stage.conversation.update(model: model)
    }

    /// Обновить панель решения и вкладки Talk/Solution.
    func updateSolution(_ state: SolutionState) {
        stage.update(state)
    }

    func focusInput() {
        inputBar.focusField()
    }

    /// Показать/скрыть боковую панель (ширина 196 px, как в эталоне).
    /// Когда она свёрнута, в шапке появляется кнопка «Show chats».
    func setSidebarVisible(_ visible: Bool) {
        sidebar.isHidden = !visible
        sidebarWidth?.constant = visible ? PanelTheme.sidebarWidth : 0
        header.setChatsButtonVisible(!visible)
        // Свёрнутый сайдбар открывает левый край окна — там системные кнопки.
        header.setLeadingInset(visible ? 0 : HeaderView.trafficLightsInset)
    }

    /// Перечитать цвета и шрифты текущей темы (после `PanelTheme.apply`).
    /// Лента перерисовывается заново при следующем `updateConversation(_:)`.
    func applyTheme() {
        layer?.backgroundColor = PanelTheme.background.cgColor
        layer?.borderColor = PanelTheme.line.cgColor
        sidebar.applyTheme()
        header.applyTheme()
        inputBar.applyTheme()
        stage.applyTheme()
        settingsView.applyTheme()
        contextSheet.applyTheme()
        questionsSheet.applyTheme()
        toast.applyTheme()
    }

    /// Показать/скрыть окно настроек (эталон: `.panel:has(.settings:not(.hidden))
    /// .stage, footer { display: none }` — шапка и сайдбар остаются).
    var isSettingsVisible: Bool { !settingsView.isHidden }

    func setSettingsVisible(_ visible: Bool) {
        settingsView.isHidden = !visible
        content.isHidden = visible
        inputBar.isHidden = visible
        settingsView.needsLayout = true
    }

    // MARK: - Окна контекста/вопросов и тост (шаг 27)

    var isContextSheetVisible: Bool { !contextSheet.isHidden }
    var isQuestionsSheetVisible: Bool { !questionsSheet.isHidden }

    func setContextSheetVisible(_ visible: Bool) {
        contextSheet.isHidden = !visible
        contextSheet.needsLayout = true
    }

    func setQuestionsSheetVisible(_ visible: Bool) {
        questionsSheet.isHidden = !visible
        questionsSheet.needsLayout = true
    }

    func showToast(_ text: String) {
        toast.show(text)
    }

    // MARK: - Разметка

    private func configure() {
        wantsLayer = true
        layer?.cornerRadius = PanelTheme.cornerRadius
        layer?.backgroundColor = PanelTheme.background.cgColor
        layer?.borderWidth = 1
        layer?.borderColor = PanelTheme.line.cgColor
        layer?.masksToBounds = true

        sidebar.translatesAutoresizingMaskIntoConstraints = false
        sidebar.isHidden = true
        addSubview(sidebar)

        workspace.translatesAutoresizingMaskIntoConstraints = false
        addSubview(workspace)

        content.translatesAutoresizingMaskIntoConstraints = false
        settingsView.translatesAutoresizingMaskIntoConstraints = false
        settingsView.isHidden = true
        for view in [header, content, inputBar, settingsView] as [NSView] {
            workspace.addSubview(view)
        }

        stage.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stage)
        NSLayoutConstraint.activate([
            stage.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stage.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stage.topAnchor.constraint(equalTo: content.topAnchor),
            stage.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])

        // Настройки живут в workspace рядом с content/inputBar и делят их место:
        // открыты → content и inputBar скрыты.

        let sidebarWidth = sidebar.widthAnchor.constraint(equalToConstant: 0)
        self.sidebarWidth = sidebarWidth

        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: bottomAnchor),
            sidebarWidth,

            workspace.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            workspace.topAnchor.constraint(equalTo: topAnchor),
            workspace.trailingAnchor.constraint(equalTo: trailingAnchor),
            workspace.bottomAnchor.constraint(equalTo: bottomAnchor),

            header.leadingAnchor.constraint(equalTo: workspace.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: workspace.trailingAnchor),
            header.topAnchor.constraint(equalTo: workspace.topAnchor),
            header.heightAnchor.constraint(equalToConstant: PanelTheme.headerHeight),

            content.leadingAnchor.constraint(equalTo: workspace.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: workspace.trailingAnchor),
            content.topAnchor.constraint(equalTo: header.bottomAnchor),
            content.bottomAnchor.constraint(equalTo: inputBar.topAnchor),

            inputBar.leadingAnchor.constraint(equalTo: workspace.leadingAnchor),
            inputBar.trailingAnchor.constraint(equalTo: workspace.trailingAnchor),
            inputBar.bottomAnchor.constraint(equalTo: workspace.bottomAnchor),
            inputBar.heightAnchor.constraint(equalToConstant: PanelTheme.footerHeight),

            settingsView.leadingAnchor.constraint(equalTo: workspace.leadingAnchor),
            settingsView.trailingAnchor.constraint(equalTo: workspace.trailingAnchor),
            settingsView.topAnchor.constraint(equalTo: header.bottomAnchor),
            settingsView.bottomAnchor.constraint(equalTo: workspace.bottomAnchor),
        ])

        // Модальные окна покрывают всю панель (включая сайдбар и шапку).
        for sheet in [contextSheet, questionsSheet] as [NSView] {
            sheet.translatesAutoresizingMaskIntoConstraints = false
            sheet.isHidden = true
            addSubview(sheet)
        }
        NSLayoutConstraint.activate([
            contextSheet.leadingAnchor.constraint(equalTo: leadingAnchor),
            contextSheet.trailingAnchor.constraint(equalTo: trailingAnchor),
            contextSheet.topAnchor.constraint(equalTo: topAnchor),
            contextSheet.bottomAnchor.constraint(equalTo: bottomAnchor),

            questionsSheet.leadingAnchor.constraint(equalTo: leadingAnchor),
            questionsSheet.trailingAnchor.constraint(equalTo: trailingAnchor),
            questionsSheet.topAnchor.constraint(equalTo: topAnchor),
            questionsSheet.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        toast.translatesAutoresizingMaskIntoConstraints = false
        toast.isHidden = true
        // Тост поверх всего, включая модальные окна (эталон держит статус в шапке).
        addSubview(toast)
        NSLayoutConstraint.activate([
            toast.centerXAnchor.constraint(equalTo: workspace.centerXAnchor),
            toast.bottomAnchor.constraint(
                equalTo: bottomAnchor,
                constant: -(PanelTheme.footerHeight + 10)
            ),
        ])
    }

    // MARK: - Тик

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            timer?.invalidate()
            timer = nil
        } else if timer == nil {
            let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.onTick?()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }
}
