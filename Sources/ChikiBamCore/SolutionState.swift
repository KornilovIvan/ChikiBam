import Foundation

/// Вкладка области контента (эталон: `#stage[data-tab]`).
public enum SolutionTab: String, Equatable, Sendable {
    case talk
    case solution
}

/// Состояние панели Solution для одного чата: показ/скрытие, вкладка, «×» и
/// авто-переход (порт `showSolution` / `clearSolution` / `artifact-close` из
/// `renderer.js`).
public struct SolutionState: Equatable, Sendable {
    /// Активная вкладка (в узком окне переключает Talk ↔ Solution).
    public var tab: SolutionTab
    /// Панель видна (эталон: `stage.has-solution`).
    public var isOpen: Bool
    /// «×» закрыл панель — авто-показ её не открывает до нового запуска ответа
    /// (эталон: `solutionDismissed`).
    public var isDismissed: Bool
    /// Показанный Markdown решения (эталон: `#artifact-body`).
    public var text: String

    public init(
        tab: SolutionTab = .talk,
        isOpen: Bool = false,
        isDismissed: Bool = false,
        text: String = ""
    ) {
        self.tab = tab
        self.isOpen = isOpen
        self.isDismissed = isDismissed
        self.text = text
    }

    /// Новое решение из стрима или загруженного чата (эталон: `showSolution`).
    ///
    /// В узком окне панель не встаёт рядом с лентой, поэтому при появлении
    /// маркера (`opening`) вкладка сама переключается на Solution. При загрузке
    /// чата (`autoSwitch == false`) остаётся сохранённая для чата вкладка.
    public mutating func show(_ markdown: String, narrow: Bool = false, autoSwitch: Bool = true) {
        text = markdown
        guard !isDismissed else { return }
        let opening = !isOpen
        isOpen = true
        if opening, narrow, autoSwitch {
            tab = .solution
        }
    }

    /// Клик по чипу «Solution» на сообщении: открыть принудительно, в узком
    /// окне — перейти на вкладку Solution (эталон: `showSolution(sol, {force:true})`).
    public mutating func open(_ markdown: String, narrow: Bool = false) {
        isDismissed = false
        text = markdown
        isOpen = true
        if narrow { tab = .solution }
    }

    /// «×»: закрыть и не открывать автоматически до следующего запуска ответа.
    public mutating func dismiss() {
        isDismissed = true
        isOpen = false
        tab = .talk
    }

    /// Новый запуск ответа снимает запрет после «×» (эталон: `solutionDismissed = false` в `run`).
    public mutating func allowAutoOpen() {
        isDismissed = false
    }

    /// Решения нет или чат очищен (эталон: `clearSolution`): пусто, вкладка Talk.
    public mutating func clear() {
        text = ""
        isDismissed = false
        isOpen = false
        tab = .talk
    }

    /// Ручное переключение вкладки (табы видны только в узком окне с решением).
    public mutating func select(_ tab: SolutionTab) {
        self.tab = tab
    }
}

/// Состояния панели Solution по чатам: вкладка запоминается для каждого чата.
public struct SolutionStore: Equatable, Sendable {
    private var states: [String: SolutionState]

    public init(states: [String: SolutionState] = [:]) {
        self.states = states
    }

    public func state(for chatID: String) -> SolutionState {
        states[chatID] ?? SolutionState()
    }

    @discardableResult
    public mutating func mutate(
        _ chatID: String,
        _ body: (inout SolutionState) -> Void
    ) -> SolutionState {
        var state = states[chatID] ?? SolutionState()
        body(&state)
        states[chatID] = state
        return state
    }

    /// Сохранённая вкладка чата (по умолчанию Talk).
    public func tab(for chatID: String) -> SolutionTab {
        state(for: chatID).tab
    }
}
