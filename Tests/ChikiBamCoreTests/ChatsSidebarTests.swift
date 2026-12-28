import Foundation
import Testing
@testable import ChikiBamCore

@Suite("ChatsSidebar")
struct ChatsSidebarTests {
    private func chat(_ id: String, title: String = "New chat", updatedAt: Double = 1) -> Chat {
        Chat(id: id, title: title, updatedAt: updatedAt)
    }

    // MARK: - Заголовок строки

    @Test("rowTitle: служебные эмодзи снимаются, пустое имя → New chat")
    func rowTitle() {
        #expect(ChatsSidebar.rowTitle(chat("a", title: "What is TCP?")) == "What is TCP?")
        #expect(ChatsSidebar.rowTitle(chat("a", title: "")) == "New chat")
        #expect(ChatsSidebar.rowTitle(chat("a", title: "   ")) == "New chat")
        #expect(ChatsSidebar.rowTitle(chat("a", title: "🎧 What is TCP?")) == "What is TCP?")
        #expect(ChatsSidebar.rowTitle(chat("a", title: " New chat ")) == "New chat")
    }

    // MARK: - Сортировка и активный чат

    @Test("rows: по updatedAt убыв., при равенстве — исходный порядок")
    func rowsOrder() {
        let chats = [
            chat("old", title: "Old", updatedAt: 100),
            chat("fresh", title: "Fresh", updatedAt: 300),
            chat("mid", title: "Mid", updatedAt: 200),
        ]
        let rows = ChatsSidebar.rows(chats: chats, activeID: "mid")
        #expect(rows.map(\.id) == ["fresh", "mid", "old"])
        #expect(rows.map(\.title) == ["Fresh", "Mid", "Old"])
        #expect(rows.map(\.isActive) == [false, true, false])
        #expect(rows[1].updatedAt == 200)

        // Равные updatedAt — стабильная сортировка (порядок массива сохраняется).
        let tied = [
            chat("a", title: "A", updatedAt: 5),
            chat("b", title: "B", updatedAt: 5),
            chat("c", title: "C", updatedAt: 9),
        ]
        #expect(ChatsSidebar.rows(chats: tied, activeID: "a").map(\.id) == ["c", "a", "b"])

        #expect(ChatsSidebar.rows(chats: [], activeID: "x").isEmpty)
    }

    // MARK: - Переименование

    @Test("renameTitle: пробелы схлопываются, хвост обрезается до 80 символов")
    func renameTitle() {
        #expect(ChatsSidebar.renameTitle("  My   new\ntitle ") == "My new title")
        #expect(ChatsSidebar.renameTitle("One") == "One")
        #expect(ChatsSidebar.renameTitle("   \n\t ") == nil)
        #expect(ChatsSidebar.renameTitle("") == nil)

        let long = String(repeating: "a", count: 200)
        let trimmed = ChatsSidebar.renameTitle(long)
        #expect(trimmed?.count == ChatsSidebar.maxTitleLength)
        #expect(trimmed?.count == 80)

        // Обрезка после схлопывания пробелов.
        let spaced = "a " + String(repeating: "b", count: 100)
        #expect(ChatsSidebar.renameTitle(spaced)?.count == 80)
    }

    // MARK: - Состояние списка

    @Test("SidebarState: удаление и переименование взаимоисключающие")
    func sidebarStateTransitions() {
        var state = SidebarState()
        #expect(state.mode(for: "a") == .normal)

        state.requestDelete("a")
        #expect(state.mode(for: "a") == .confirmDelete)
        #expect(state.pendingDelete == "a")

        // Переименование сбрасывает подтверждение удаления.
        state.requestRename("b")
        #expect(state.pendingDelete == nil)
        #expect(state.mode(for: "b") == .rename)
        #expect(state.mode(for: "a") == .normal)

        // Удаление сбрасывает переименование.
        state.requestDelete("c")
        #expect(state.pendingRename == nil)
        #expect(state.mode(for: "c") == .confirmDelete)

        // Подтверждение возвращает id и сбрасывает режим.
        #expect(state.confirmDelete() == "c")
        #expect(state.pendingDelete == nil)
        #expect(state.mode(for: "c") == .normal)
        #expect(state.confirmDelete() == nil)

        // Конец переименования возвращает id.
        state.requestRename("d")
        #expect(state.finishRename() == "d")
        #expect(state.pendingRename == nil)
        #expect(state.finishRename() == nil)

        // Отмена снимает всё.
        state.requestDelete("e")
        state.requestRename("f")
        state.cancel()
        #expect(state == SidebarState())
    }

    @Test("Тексты подтверждения удаления как в эталоне")
    func confirmTexts() {
        #expect(ChatsSidebar.deleteAsk == "Delete?")
        #expect(ChatsSidebar.deleteConfirm == "Delete")
        #expect(ChatsSidebar.deleteCancel == "Cancel")
    }
}

@Suite("ChatsController: список чатов")
@MainActor
struct ChatsSidebarControllerTests {
    private func makeController() -> ChatsController {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("sidebar-\(UUID().uuidString)")
            .appendingPathComponent("chats.json")
        return ChatsController(
            store: ChatsStore(fileURL: url, contextLimit: { 16000 }),
            configuration: .init(saveDebounce: .milliseconds(20), now: { 1000 })
        )
    }

    @Test("rename: меняет заголовок, сообщает .changed; пустой игнорируется")
    func rename() {
        let controller = makeController()
        controller.load()
        let id = controller.activeID
        var events: [ChatsEvent] = []
        controller.onEvent = { events.append($0) }

        #expect(controller.rename(id: id, title: "  New   title "))
        #expect(controller.activeChat.title == "New title")
        #expect(events == [.changed])

        // Тот же заголовок — без событий.
        events.removeAll()
        #expect(controller.rename(id: id, title: "New title") == true)
        #expect(events.isEmpty)

        // Пустой ввод и неизвестный id — false.
        #expect(controller.rename(id: id, title: "   ") == false)
        #expect(controller.rename(id: "missing", title: "X") == false)
        #expect(controller.activeChat.title == "New title")

        // updatedAt не меняется при переименовании.
        let before = controller.activeChat.updatedAt
        controller.rename(id: id, title: "Renamed")
        #expect(controller.activeChat.updatedAt == before)
        controller.flush()
    }

    @Test("chat(id:): находит чат или nil")
    func chatLookup() {
        let controller = makeController()
        controller.load()
        let id = controller.activeID
        #expect(controller.chat(id: id)?.id == id)
        #expect(controller.chat(id: "missing") == nil)
    }

    @Test("setSidebarOpen: событие только при изменении")
    func sidebarOpen() {
        let controller = makeController()
        controller.load()
        var events: [ChatsEvent] = []
        controller.onEvent = { events.append($0) }
        #expect(controller.isSidebarOpen == true)

        controller.setSidebarOpen(true)
        #expect(events.isEmpty)

        controller.setSidebarOpen(false)
        #expect(controller.isSidebarOpen == false)
        #expect(events == [.sidebarChanged(false)])

        controller.setSidebarOpen(true)
        #expect(controller.isSidebarOpen)
        #expect(events == [.sidebarChanged(false), .sidebarChanged(true)])
    }

    @Test("Список после создания/удаления: активный подсвечен, новый первым")
    func rowsFollowController() {
        let controller = makeController()
        controller.load()
        controller.append(ChatAppend(kind: .user, text: "First question"))
        #expect(controller.activeChat.title == "First question")

        #expect(controller.newChat() != nil)
        let blankRow = ChatsSidebar.rows(chats: controller.chats, activeID: controller.activeID).first
        #expect(blankRow?.title == "New chat")
        #expect(blankRow?.isActive == true)

        let rows = ChatsSidebar.rows(chats: controller.chats, activeID: controller.activeID)
        #expect(rows.count == 2)
        #expect(rows.filter(\.isActive).count == 1)
    }
}
