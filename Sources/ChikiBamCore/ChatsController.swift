import Foundation

/// События ChatsController.
public enum ChatsEvent: Equatable, Sendable {
    /// Список/активный чат изменились.
    case changed
    /// Боковая панель чатов свернута/развёрнута (`data-chats`).
    case sidebarChanged(Bool)
    /// Не удалось записать `chats.json`.
    case saveFailed(String)
}

/// Текущий чат, список чатов и сохранение `chats.json` с дебаунсом
/// (порт `chats`-части `renderer.js`: `rememberVisible`, `openChat`, `newChat`,
/// `deleteChat`, `saveContext`, `clearAll`, `persistSoon`).
@MainActor
public final class ChatsController {
    public struct Configuration: Sendable {
        /// Задержка перед записью на диск (≈500 мс).
        public var saveDebounce: Duration
        /// Время в миллисекундах (как `Date.now()` в эталоне).
        public var now: @Sendable () -> Double

        public init(
            saveDebounce: Duration = .milliseconds(500),
            now: @escaping @Sendable () -> Double = { Date().timeIntervalSince1970 * 1000 }
        ) {
            self.saveDebounce = saveDebounce
            self.now = now
        }
    }

    public let store: ChatsStore
    public private(set) var chats: [Chat] = []
    public private(set) var activeID: String = ""
    /// Боковая панель чатов открыта (эталон: `data-chats="open"`, по умолчанию да).
    public private(set) var isSidebarOpen = true
    public var onEvent: ((ChatsEvent) -> Void)?

    private let configuration: Configuration
    private var saveTask: Task<Void, Never>?

    public init(store: ChatsStore, configuration: Configuration = Configuration()) {
        self.store = store
        self.configuration = configuration
    }

    /// Активный чат (всегда есть после `load()`).
    public var activeChat: Chat {
        if let chat = chats.first(where: { $0.id == activeID }) { return chat }
        if let first = chats.first { return first }
        return Chat(id: "", title: Chats.defaultTitle, updatedAt: 0)
    }

    // MARK: - Загрузка

    /// Загрузить чаты; если пусто — создать пустой чат.
    public func load() {
        let payload = store.load()
        chats = payload.chats
        if chats.isEmpty {
            let blank = makeBlankChat()
            chats = [blank]
            activeID = blank.id
        } else if let match = chats.first(where: { $0.id == payload.activeId }) {
            activeID = match.id
        } else {
            activeID = chats[0].id
        }
        onEvent?(.changed)
    }

    /// Новый пустой чат (id как в эталоне: `c` + время36 + 4 случайных символа).
    public func makeBlankChat() -> Chat {
        let stamp = String(Int(configuration.now()), radix: 36)
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        let suffix = String((0..<4).map { _ in alphabet.randomElement()! })
        return Chat(id: "c\(stamp)\(suffix)", title: Chats.defaultTitle, updatedAt: configuration.now())
    }

    // MARK: - Сообщения (`rememberVisible`)

    /// Добавить сообщение в активный чат: срез 16000, лимит 250, заголовок из
    /// первого вопроса, `updatedAt`, дебаунс-сохранение.
    @discardableResult
    public func append(_ append: ChatAppend) -> Bool {
        guard let index = chats.firstIndex(where: { $0.id == activeID }) else { return false }
        var chat = chats[index]
        chat.messages.append(ChatMessage(kind: append.kind, text: String(append.text.prefix(Chats.maxMessageText))))
        if chat.messages.count > Chats.maxMessages {
            chat.messages.removeFirst(chat.messages.count - Chats.maxMessages)
        }
        if append.kind == .user, chat.title == Chats.defaultTitle {
            let title = TranscriptModel.titleFrom(append.text)
            if !title.isEmpty { chat.title = title }
        }
        chat.updatedAt = configuration.now()
        chats[index] = chat
        scheduleSave()
        onEvent?(.changed)
        return true
    }

    /// Память Live (`turns`/`summary`) → активный чат (как `snapshotMemory`).
    public func setMemory(turns: [ChatTurn], summary: String) {
        guard let index = chats.firstIndex(where: { $0.id == activeID }) else { return }
        chats[index].turns = turns
        chats[index].summary = summary
        scheduleSave()
    }

    /// Сохранить контекст чата (обрезается по лимиту настроек).
    public func setContext(_ text: String, limit: Int, for id: String? = nil) {
        let target = id ?? activeID
        guard let index = chats.firstIndex(where: { $0.id == target }) else { return }
        let trimmed = text.trimmed
        chats[index].context = trimmed.count > limit ? String(trimmed.prefix(max(limit, 0))) : trimmed
        chats[index].updatedAt = configuration.now()
        scheduleSave()
    }

    // MARK: - Переключение, создание, удаление

    /// Переключиться на чат; `nil`, если id не найден или уже активен.
    @discardableResult
    public func select(id: String) -> Chat? {
        guard id != activeID, let chat = chats.first(where: { $0.id == id }) else { return nil }
        activeID = id
        scheduleSave()
        onEvent?(.changed)
        return chat
    }

    /// Создать чат; если активный уже пустой — ничего не делает (как эталон).
    @discardableResult
    public func newChat() -> Chat? {
        if isActiveBlank { return nil }
        let chat = makeBlankChat()
        chats.insert(chat, at: 0)
        activeID = chat.id
        scheduleSave()
        onEvent?(.changed)
        return chat
    }

    /// Удалить чат. Возвращает новый активный чат, если удалили активный.
    @discardableResult
    public func delete(id: String) -> Chat? {
        guard let index = chats.firstIndex(where: { $0.id == id }) else { return nil }
        let wasActive = chats[index].id == activeID
        chats.remove(at: index)
        if chats.isEmpty {
            let blank = makeBlankChat()
            chats = [blank]
            activeID = blank.id
            scheduleSave()
            onEvent?(.changed)
            return wasActive ? blank : nil
        }
        var switched: Chat?
        if wasActive {
            let next = chats[min(index, chats.count - 1)]
            activeID = next.id
            switched = next
        }
        scheduleSave()
        onEvent?(.changed)
        return switched
    }

    private var isActiveBlank: Bool {
        let chat = activeChat
        return chat.title == Chats.defaultTitle
            && chat.messages.isEmpty
            && chat.turns.isEmpty
            && chat.context.trimmed.isEmpty
    }

    /// Найти чат по id.
    public func chat(id: String) -> Chat? {
        chats.first { $0.id == id }
    }

    /// Переименовать чат (эталон: Enter в поле ✎). Пустой заголовок игнорируется,
    /// `updatedAt` не меняется.
    @discardableResult
    public func rename(id: String, title: String) -> Bool {
        guard let index = chats.firstIndex(where: { $0.id == id }),
              let clean = ChatsSidebar.renameTitle(title) else { return false }
        guard chats[index].title != clean else { return true }
        chats[index].title = clean
        scheduleSave()
        onEvent?(.changed)
        return true
    }

    /// Свернуть/развернуть список чатов.
    public func setSidebarOpen(_ open: Bool) {
        guard open != isSidebarOpen else { return }
        isSidebarOpen = open
        onEvent?(.sidebarChanged(open))
    }

    /// ⌘⇧K: очистить активный чат (как `clearAll` эталона).
    public func clearActive() {
        guard let index = chats.firstIndex(where: { $0.id == activeID }) else { return }
        chats[index].messages = []
        chats[index].turns = []
        chats[index].summary = ""
        chats[index].context = ""
        chats[index].title = Chats.defaultTitle
        chats[index].updatedAt = configuration.now()
        scheduleSave()
        onEvent?(.changed)
    }

    // MARK: - Сохранение

    /// Отложенная запись (дебаунс).
    public func scheduleSave() {
        saveTask?.cancel()
        let debounce = configuration.saveDebounce
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: debounce)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    /// Записать `chats.json` сейчас (атомарно через `ChatsStore`).
    public func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        let payload = ChatsPayload(activeId: activeID, chats: chats)
        do {
            let saved = try store.save(payload)
            chats = saved.chats
            activeID = saved.activeId
        } catch {
            onEvent?(.saveFailed(String(describing: error)))
        }
    }

    /// Немедленно сохранить (выход из приложения).
    public func flush() {
        saveNow()
    }
}
