import Foundation
import Testing
@testable import ChikiBamCore

@Suite("SolutionState")
struct SolutionStateTests {
    @Test("Покой: панель закрыта, вкладка Talk")
    func initial() {
        let state = SolutionState()
        #expect(state.tab == .talk)
        #expect(state.isOpen == false)
        #expect(state.isDismissed == false)
        #expect(state.text.isEmpty)
    }

    @Test("show в широком окне: панель открывается, вкладка не меняется")
    func showWide() {
        var state = SolutionState()
        state.show("```swift\nlet x = 1\n```", narrow: false)
        #expect(state.isOpen)
        #expect(state.text.contains("let x = 1"))
        #expect(state.tab == .talk)

        // Следующие версии решения обновляют текст, панель остаётся открытой.
        state.show("```swift\nlet x = 2\n```", narrow: false)
        #expect(state.isOpen)
        #expect(state.text.contains("let x = 2"))
    }

    @Test("Авто-переход: в узком окне маркер открывает вкладку Solution")
    func autoSwitchNarrow() {
        var state = SolutionState()
        state.show("code", narrow: true)
        #expect(state.isOpen)
        #expect(state.tab == .solution)

        // Пользователь вернулся на Talk — стрим больше не дёргает вкладку.
        state.select(.talk)
        state.show("code + more", narrow: true)
        #expect(state.tab == .talk)
        #expect(state.isOpen)
    }

    @Test("Загрузка чата не переключает вкладку (autoSwitch: false)")
    func chatLoadKeepsTab() {
        var state = SolutionState()
        state.show("old solution", narrow: true, autoSwitch: false)
        #expect(state.isOpen)
        #expect(state.tab == .talk)

        // Сохранённая вкладка chat'а остаётся при повторном открытии.
        var restored = SolutionState(tab: .solution)
        restored.show("old solution", narrow: true, autoSwitch: false)
        #expect(restored.tab == .solution)
        #expect(restored.isOpen)
    }

    @Test("«×»: закрыть, вкладка Talk; авто-показ молчит до нового запуска")
    func dismiss() {
        var state = SolutionState()
        state.show("code", narrow: true)
        #expect(state.tab == .solution)

        state.dismiss()
        #expect(state.isOpen == false)
        #expect(state.isDismissed)
        #expect(state.tab == .talk)

        // Новое решение из стрима: текст обновляется, но панель закрыта.
        state.show("code 2", narrow: true)
        #expect(state.isOpen == false)
        #expect(state.text == "code 2")

        // Новый запуск ответа снимает запрет — маркер снова открывает панель.
        state.allowAutoOpen()
        #expect(state.isDismissed == false)
        state.show("code 3", narrow: true)
        #expect(state.isOpen)
        #expect(state.tab == .solution)
        #expect(state.text == "code 3")
    }

    @Test("Чип «Solution» открывает принудительно, в узком окне — вкладка Solution")
    func openFromChip() {
        var state = SolutionState()
        state.show("first", narrow: true)
        state.dismiss()
        #expect(state.isOpen == false)

        state.open("first", narrow: true)
        #expect(state.isOpen)
        #expect(state.isDismissed == false)
        #expect(state.tab == .solution)

        // В широком окне вкладка не трогается.
        var wide = SolutionState(tab: .talk)
        wide.open("sol", narrow: false)
        #expect(wide.isOpen)
        #expect(wide.tab == .talk)
    }

    @Test("clear: пусто, закрыто, вкладка Talk (clearSolution)")
    func clear() {
        var state = SolutionState()
        state.show("code", narrow: true)
        state.clear()
        #expect(state.text.isEmpty)
        #expect(state.isOpen == false)
        #expect(state.isDismissed == false)
        #expect(state.tab == .talk)
    }

    @Test("SolutionStore: вкладка и состояние — у каждого чата свои")
    func storePerChat() {
        var store = SolutionStore()
        #expect(store.state(for: "a") == SolutionState())
        #expect(store.tab(for: "a") == .talk)

        store.mutate("a") { $0.show("sol A", narrow: true) }
        store.mutate("b") { $0.show("sol B", narrow: true, autoSwitch: false) }
        #expect(store.tab(for: "a") == .solution)
        #expect(store.tab(for: "b") == .talk)
        #expect(store.state(for: "a").text == "sol A")
        #expect(store.state(for: "b").text == "sol B")

        // «×» в чате A не влияет на чат B.
        store.mutate("a") { $0.dismiss() }
        #expect(store.state(for: "a").isOpen == false)
        #expect(store.state(for: "b").isOpen)

        // Возврат к чату A с той же вкладкой Talk (после «×»), чат B — Solution после выбора.
        store.mutate("b") { $0.select(.solution) }
        #expect(store.tab(for: "b") == .solution)
        #expect(store.tab(for: "a") == .talk)

        // Чат A: новый маркер в узком окне снова открывает панель (запрет снят `paintChat`/`run`).
        store.mutate("a") { $0.allowAutoOpen(); $0.show("sol A2", narrow: true) }
        #expect(store.tab(for: "a") == .solution)
        #expect(store.state(for: "a").text == "sol A2")
    }

    @Test("SolutionStore: mutate возвращает новое состояние и создаёт запись")
    func storeMutate() {
        var store = SolutionStore()
        let state = store.mutate("c") { $0.show("X", narrow: false) }
        #expect(state.isOpen)
        #expect(store.state(for: "c") == state)
        #expect(store.state(for: "d") == SolutionState())
    }
}
