import Foundation
import Testing
@testable import ChikiBamCore

@Suite("ChatsController")
@MainActor
struct ChatsControllerTests {
    private func makeURL(name: String = UUID().uuidString) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("chats-controller-\(name)")
            .appendingPathComponent("chats.json")
    }

    private func makeStore(
        name: String = UUID().uuidString,
        limit: Int = 16000,
        fileURL: URL? = nil
    ) -> ChatsStore {
        ChatsStore(fileURL: fileURL ?? makeURL(name: name), contextLimit: { limit })
    }

    private func makeController(
        store: ChatsStore? = nil,
        clock: TestClock = TestClock(),
        debounce: Duration = .milliseconds(40),
        limit: Int = 16000
    ) -> ChatsController {
        ChatsController(
            store: store ?? makeStore(limit: limit),
            configuration: .init(saveDebounce: debounce, now: { clock.now() })
        )
    }

    private func sampleChat(id: String, title: String, messages: [ChatMessage] = []) -> Chat {
        Chat(id: id, title: title, updatedAt: 1, messages: messages)
    }

    // MARK: - Загрузка

    @Test("Пустой диск → создаётся пустой чат и становится активным")
    func loadCreatesBlank() {
        let controller = makeController()
        var events: [ChatsEvent] = []
        controller.onEvent = { events.append($0) }

        controller.load()

        #expect(controller.chats.count == 1)
        let chat = controller.activeChat
        #expect(chat.title == Chats.defaultTitle)
        #expect(chat.id.hasPrefix("c"))
        #expect(chat.id.count > 2)
        #expect(chat.messages.isEmpty)
        #expect(chat.turns.isEmpty)
        #expect(controller.activeID == chat.id)
        #expect(events == [.changed])
    }

    @Test("Сохранённый activeId восстанавливается")
    func loadRestoresActive() throws {
        let store = makeStore()
        try store.save(ChatsPayload(activeId: "b", chats: [
            sampleChat(id: "a", title: "First"),
            sampleChat(id: "b", title: "Second"),
        ]))
        let controller = makeController(store: store)

        controller.load()

        #expect(controller.chats.map(\.id) == ["a", "b"])
        #expect(controller.activeID == "b")
        #expect(controller.activeChat.title == "Second")
    }

    @Test("Неизвестный или пустой activeId → первый чат")
    func loadFallsBackToFirst() throws {
        let store = makeStore()
        try store.save(ChatsPayload(activeId: "missing", chats: [
            sampleChat(id: "a", title: "First"),
            sampleChat(id: "b", title: "Second"),
        ]))
        let controller = makeController(store: store)
        controller.load()
        #expect(controller.activeID == "a")

        let store2 = makeStore()
        try store2.save(ChatsPayload(activeId: "", chats: [
            sampleChat(id: "x", title: "X"),
            sampleChat(id: "y", title: "Y"),
        ]))
        let second = makeController(store: store2)
        second.load()
        #expect(second.activeID == "x")
    }

    @Test("Битый файл не роняет загрузку — создаётся пустой чат")
    func loadCorruptFallsBack() throws {
        let url = makeURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{not json".utf8).write(to: url)
        let controller = makeController(store: makeStore(fileURL: url))

        controller.load()

        #expect(controller.chats.count == 1)
        #expect(controller.activeChat.title == Chats.defaultTitle)
        #expect(FileManager.default.fileExists(atPath: url.appendingPathExtension("corrupt").path))
    }

    // MARK: - Сообщения

    @Test("append: заголовок из первого вопроса, updatedAt, событие changed")
    func appendTitlesAndSaves() async {
        let clock = TestClock(5000)
        let store = makeStore()
        let controller = makeController(store: store, clock: clock)
        controller.load()
        var events: [ChatsEvent] = []
        controller.onEvent = { events.append($0) }
        clock.advance(1.5)

        let appended = controller.append(ChatAppend(kind: .user, text: "What is TCP?"))

        #expect(appended)
        let chat = controller.activeChat
        #expect(chat.messages.count == 1)
        #expect(chat.messages[0] == ChatMessage(kind: .user, text: "What is TCP?"))
        #expect(chat.title == "What is TCP?")
        #expect(chat.updatedAt == 5001.5)
        #expect(events == [.changed])
        controller.flush()
    }

    @Test("append: ответ бота и второй вопрос заголовок не меняют")
    func appendKeepsTitle() {
        let controller = makeController()
        controller.load()
        controller.append(ChatAppend(kind: .bot, text: "TCP is a protocol."))
        #expect(controller.activeChat.title == Chats.defaultTitle)

        controller.append(ChatAppend(kind: .user, text: "First question"))
        #expect(controller.activeChat.title == "First question")

        controller.append(ChatAppend(kind: .user, text: "Second question"))
        #expect(controller.activeChat.title == "First question")
        controller.flush()
    }

    @Test("append: текст обрезается до 16000 символов")
    func appendTruncatesText() {
        let controller = makeController()
        controller.load()
        let long = String(repeating: "a", count: 17000)

        controller.append(ChatAppend(kind: .user, text: long))

        #expect(controller.activeChat.messages[0].text.count == Chats.maxMessageText)
        controller.flush()
    }

    @Test("append: больше 250 сообщений — старые вытесняются")
    func appendCapsMessages() {
        let controller = makeController()
        controller.load()
        for index in 1...260 {
            controller.append(ChatAppend(kind: .bot, text: "m\(index)"))
        }

        let messages = controller.activeChat.messages
        #expect(messages.count == Chats.maxMessages)
        #expect(messages.first?.text == "m11")
        #expect(messages.last?.text == "m260")
        controller.flush()
    }

    @Test("append без активного чата возвращает false")
    func appendWithoutChat() {
        let controller = makeController()
        var events: [ChatsEvent] = []
        controller.onEvent = { events.append($0) }

        #expect(controller.append(ChatAppend(kind: .user, text: "hi")) == false)
        #expect(events.isEmpty)
    }

    // MARK: - Память и контекст

    @Test("setMemory пишет turns/summary в активный чат и сохраняет")
    func setMemoryPersists() {
        let store = makeStore()
        let controller = makeController(store: store)
        controller.load()
        let turns = [ChatTurn(role: "interviewer", text: "What is TCP?")]

        controller.setMemory(turns: turns, summary: "SUMMARY")
        controller.flush()

        let saved = store.load()
        #expect(saved.chats[0].turns == turns)
        #expect(saved.chats[0].summary == "SUMMARY")
    }

    @Test("setContext обрезает по пробелам и лимиту")
    func setContextTrimsAndClamps() {
        let clock = TestClock(100)
        let controller = makeController(clock: clock)
        controller.load()
        clock.advance(10)

        controller.setContext("  My resume: Swift, 5 years  ", limit: 16000)
        #expect(controller.activeChat.context == "My resume: Swift, 5 years")
        #expect(controller.activeChat.updatedAt == 110)

        controller.setContext("abcdefghij", limit: 4)
        #expect(controller.activeChat.context == "abcd")

        controller.setContext("   ", limit: 100)
        #expect(controller.activeChat.context.isEmpty)
        controller.flush()
    }

    @Test("setContext для другого чата не трогает активный")
    func setContextForOtherChat() throws {
        let store = makeStore()
        try store.save(ChatsPayload(activeId: "a", chats: [
            sampleChat(id: "a", title: "A"),
            sampleChat(id: "b", title: "B"),
        ]))
        let controller = makeController(store: store)
        controller.load()

        controller.setContext("Notes for B", limit: 16000, for: "b")

        #expect(controller.activeChat.context.isEmpty)
        #expect(controller.chats.first(where: { $0.id == "b" })?.context == "Notes for B")
        controller.flush()
    }

    // MARK: - Переключение, создание, удаление

    @Test("select: неизвестный/текущий id → nil, иначе переключение")
    func selectSwitches() throws {
        let store = makeStore()
        try store.save(ChatsPayload(activeId: "a", chats: [
            sampleChat(id: "a", title: "A"),
            sampleChat(id: "b", title: "B"),
        ]))
        let controller = makeController(store: store)
        controller.load()
        var events: [ChatsEvent] = []
        controller.onEvent = { events.append($0) }

        #expect(controller.select(id: "a") == nil)
        #expect(controller.select(id: "nope") == nil)
        #expect(events.isEmpty)

        let selected = controller.select(id: "b")
        #expect(selected?.title == "B")
        #expect(controller.activeID == "b")
        #expect(events == [.changed])
        controller.flush()
    }

    @Test("newChat: если активный пустой — nil, иначе новый чат первым и активный")
    func newChatRespectsBlank() throws {
        let store = makeStore()
        try store.save(ChatsPayload(activeId: "a", chats: [
            Chat(id: "a", title: Chats.defaultTitle, updatedAt: 1),
        ]))
        let controller = makeController(store: store)
        controller.load()

        #expect(controller.newChat() == nil)
        #expect(controller.chats.count == 1)

        controller.append(ChatAppend(kind: .user, text: "Question"))
        let created = controller.newChat()
        #expect(created != nil)
        #expect(controller.chats.count == 2)
        #expect(controller.activeID == created?.id)
        #expect(controller.activeChat.title == Chats.defaultTitle)
        controller.flush()
    }

    @Test("delete: неактивный чат не меняет активный, активный → следующий")
    func deleteSwitches() throws {
        let store = makeStore()
        try store.save(ChatsPayload(activeId: "b", chats: [
            sampleChat(id: "a", title: "A"),
            sampleChat(id: "b", title: "B"),
            sampleChat(id: "c", title: "C"),
        ]))
        let controller = makeController(store: store)
        controller.load()

        #expect(controller.delete(id: "a") == nil)
        #expect(controller.activeID == "b")
        #expect(controller.chats.map(\.id) == ["b", "c"])

        let switched = controller.delete(id: "b")
        #expect(switched?.id == "c")
        #expect(controller.activeID == "c")
        #expect(controller.chats.map(\.id) == ["c"])
        #expect(controller.delete(id: "missing") == nil)
        controller.flush()
    }

    @Test("delete: удаление последнего чата создаёт пустой")
    func deleteLastCreatesBlank() throws {
        let store = makeStore()
        try store.save(ChatsPayload(activeId: "a", chats: [
            sampleChat(id: "a", title: "A", messages: [ChatMessage(kind: .user, text: "hi")]),
        ]))
        let controller = makeController(store: store)
        controller.load()

        let blank = controller.delete(id: "a")

        #expect(controller.chats.count == 1)
        #expect(blank?.id == controller.activeID)
        #expect(controller.activeChat.title == Chats.defaultTitle)
        #expect(controller.activeChat.messages.isEmpty)
        controller.flush()
    }

    @Test("clearActive очищает сообщения, память, контекст и заголовок")
    func clearActiveResets() throws {
        let store = makeStore()
        try store.save(ChatsPayload(activeId: "a", chats: [
            Chat(
                id: "a",
                title: "What is TCP?",
                updatedAt: 1,
                summary: "S",
                messages: [ChatMessage(kind: .user, text: "What is TCP?")],
                turns: [ChatTurn(role: "interviewer", text: "What is TCP?")],
                context: "resume"
            ),
        ]))
        let controller = makeController(store: store)
        controller.load()

        controller.clearActive()

        let chat = controller.activeChat
        #expect(chat.messages.isEmpty)
        #expect(chat.turns.isEmpty)
        #expect(chat.summary.isEmpty)
        #expect(chat.context.isEmpty)
        #expect(chat.title == Chats.defaultTitle)
        #expect(chat.id == "a")
        controller.flush()
    }

    @Test("Пустые id уникальны")
    func blankIDsUnique() {
        let controller = makeController()
        let first = controller.makeBlankChat()
        let second = controller.makeBlankChat()
        #expect(first.id != second.id)
        #expect(first.id.hasPrefix("c"))
    }

    // MARK: - Сохранение

    @Test("Дебаунс: несколько изменений → одна запись, файл появляется после задержки")
    func debounceWritesOnce() async throws {
        let store = makeStore()
        let controller = makeController(store: store, debounce: .milliseconds(40))
        controller.load()

        controller.append(ChatAppend(kind: .user, text: "one"))
        controller.append(ChatAppend(kind: .bot, text: "two"))
        #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))

        try await Task.sleep(for: .milliseconds(200))

        let saved = store.load()
        #expect(saved.chats.count == 1)
        #expect(saved.chats[0].messages.map(\.text) == ["one", "two"])
        #expect(saved.activeId == controller.activeID)
    }

    @Test("saveNow и flush пишут немедленно")
    func saveNowWritesImmediately() {
        let store = makeStore()
        let controller = makeController(store: store, debounce: .seconds(60))
        controller.load()
        controller.append(ChatAppend(kind: .user, text: "one"))

        controller.saveNow()

        let saved = store.load()
        #expect(saved.chats[0].messages.map(\.text) == ["one"])
        #expect(saved.activeId == controller.activeID)
    }

    @Test("saveNow перечитывает очищенные данные из store")
    func saveNowUsesCleanedPayload() {
        let store = makeStore(limit: 5)
        let controller = makeController(store: store)
        controller.load()
        controller.setContext("0123456789", limit: 20)
        controller.saveNow()

        #expect(controller.activeChat.context == "01234")
    }

    @Test("Ошибка записи → событие saveFailed")
    func saveFailureEmitsEvent() async throws {
        let url = makeURL()
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let store = ChatsStore(fileURL: url, contextLimit: { 16000 })
        let controller = makeController(store: store, debounce: .milliseconds(10))
        var failures: [String] = []
        controller.onEvent = { event in
            if case .saveFailed(let message) = event { failures.append(message) }
        }

        controller.load()
        controller.append(ChatAppend(kind: .user, text: "x"))
        try await Task.sleep(for: .milliseconds(200))

        #expect(!failures.isEmpty)
    }
}
