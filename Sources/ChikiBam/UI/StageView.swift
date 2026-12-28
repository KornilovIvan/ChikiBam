import AppKit
import ChikiBamCore

/// Вкладки Talk / Solution (эталон: `.stage-tabs`). Видны только в узком окне,
/// когда панель решения открыта.
@MainActor
final class StageTabsView: NSView {
    let talkButton = PanelButton(title: "Talk", style: .tab)
    let solutionButton = PanelButton(title: "Solution", style: .tab)

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        for button in [talkButton, solutionButton] {
            button.translatesAutoresizingMaskIntoConstraints = true
            addSubview(button)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        // padding: 6px 10px 0; gap 4px.
        let talkSize = talkButton.intrinsicContentSize
        talkButton.frame = NSRect(x: 10, y: 6, width: talkSize.width, height: talkSize.height)
        let solutionSize = solutionButton.intrinsicContentSize
        solutionButton.frame = NSRect(
            x: talkButton.frame.maxX + 4,
            y: 6,
            width: solutionSize.width,
            height: solutionSize.height
        )
    }
}

/// Область контента под шапкой: лента (Talk) и панель решения (Solution).
///
/// Эталон (`#stage` → `.stage-tabs` + `.stage-body`):
/// - широкое окно (≥ 680 px): при открытом решении — рядом, 58 % / 42 %;
/// - узкое окно: появляются вкладки Talk/Solution, показывается одна часть.
@MainActor
final class StageView: NSView {
    static let narrowThreshold: CGFloat = 680
    static let tabsHeight: CGFloat = 34
    static let talkShare: CGFloat = 0.58

    let conversation = ConversationView()
    let solutionPanel = SolutionPanel()
    let tabsBar = StageTabsView()

    /// Клик по вкладке Talk/Solution.
    var onSelectTab: ((SolutionTab) -> Void)?

    private var state = SolutionState()

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        for view in [tabsBar, conversation, solutionPanel] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = true
            addSubview(view)
        }
        tabsBar.talkButton.onClick = { [weak self] in self?.onSelectTab?(.talk) }
        tabsBar.solutionButton.onClick = { [weak self] in self?.onSelectTab?(.solution) }
        tabsBar.isHidden = true
        solutionPanel.isHidden = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - API

    /// Узкое ли окно области (эталон: `stage.clientWidth < 680`).
    var isNarrow: Bool { bounds.width < Self.narrowThreshold }

    /// Обновить состояние панели решения и вкладок.
    func update(_ state: SolutionState) {
        self.state = state
        solutionPanel.update(markdown: state.text)
        tabsBar.talkButton.setOn(state.tab == .talk)
        tabsBar.solutionButton.setOn(state.tab == .solution)
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    // Для проверок `--stage-test`.
    var displayedTab: SolutionTab { state.tab }
    var isTabsVisible: Bool { !tabsBar.isHidden }

    /// Смена темы/размера шрифта: перекрасить вкладки, ленту и панель решения.
    func applyTheme() {
        tabsBar.talkButton.applyTheme()
        tabsBar.solutionButton.applyTheme()
        conversation.applyTheme()
        solutionPanel.applyTheme()
    }

    // MARK: - Раскладка

    override func layout() {
        super.layout()
        let width = bounds.width
        let height = bounds.height
        let narrow = width < Self.narrowThreshold
        let showTabs = narrow && state.isOpen

        if showTabs {
            tabsBar.isHidden = false
            tabsBar.frame = NSRect(x: 0, y: 0, width: width, height: Self.tabsHeight)
            tabsBar.needsLayout = true
        } else {
            tabsBar.isHidden = true
            tabsBar.frame = .zero
        }

        let top = showTabs ? Self.tabsHeight : 0
        let body = NSRect(x: 0, y: top, width: width, height: max(0, height - top))

        if state.isOpen {
            if narrow {
                let showsSolution = state.tab == .solution
                conversation.isHidden = showsSolution
                solutionPanel.isHidden = !showsSolution
                solutionPanel.showsLeftBorder = false
                conversation.frame = body
                solutionPanel.frame = body
            } else {
                conversation.isHidden = false
                solutionPanel.isHidden = false
                solutionPanel.showsLeftBorder = true
                let talkWidth = (body.width * Self.talkShare).rounded()
                conversation.frame = NSRect(x: body.minX, y: body.minY, width: talkWidth, height: body.height)
                solutionPanel.frame = NSRect(
                    x: body.minX + talkWidth,
                    y: body.minY,
                    width: body.width - talkWidth,
                    height: body.height
                )
            }
        } else {
            conversation.isHidden = false
            solutionPanel.isHidden = true
            conversation.frame = body
            solutionPanel.frame = body
        }
        solutionPanel.needsLayout = true
    }
}
