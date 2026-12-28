import Foundation

/// Строка списка чатов (эталон: `renderChatList`).
public struct ChatRow: Equatable, Sendable {
    public var id: String
    /// Заголовок для показа: служебные эмодзи сняты, пустой → «New chat».
    public var title: String
    public var isActive: Bool
    /// Время изменения (мс) — по нему сортируется список.
    public var updatedAt: Double

    public init(id: String, title: String, isActive: Bool, updatedAt: Double) {
        self.id = id
        self.title = title
        self.isActive = isActive
        self.updatedAt = updatedAt
    }
}

/// Режим строки списка чатов.
public enum ChatRowMode: Equatable, Sendable {
    case normal
    /// Подтверждение удаления: «Delete?  Delete  Cancel».
    case confirmDelete
    /// Редактирование заголовка в строке.
    case rename
}

/// Взаимодействие со списком: отложенные удаление и переименование
/// (эталон: `pendingDelete`, `pendingRename`).
public struct SidebarState: Equatable, Sendable {
    public var pendingDelete: String?
    public var pendingRename: String?

    public init(pendingDelete: String? = nil, pendingRename: String? = nil) {
        self.pendingDelete = pendingDelete
        self.pendingRename = pendingRename
    }

    /// Клик по «×»: спросить подтверждение (переименование сбрасывается).
    public mutating func requestDelete(_ id: String) {
        pendingRename = nil
        pendingDelete = id
    }

    /// Клик по «✎» или двойной клик по строке.
    public mutating func requestRename(_ id: String) {
        pendingDelete = nil
        pendingRename = id
    }

    /// «Delete» в подтверждении: вернуть id для удаления и сбросить режим.
    public mutating func confirmDelete() -> String? {
        let id = pendingDelete
        pendingDelete = nil
        return id
    }

    /// «Cancel», клик по другой строке или смена чата — снять все режимы.
    public mutating func cancel() {
        pendingDelete = nil
        pendingRename = nil
    }

    /// Конец редактирования (Enter/Escape/blur): вернуть id и сбросить режим.
    public mutating func finishRename() -> String? {
        let id = pendingRename
        pendingRename = nil
        return id
    }

    public func mode(for id: String) -> ChatRowMode {
        if id == pendingDelete { return .confirmDelete }
        if id == pendingRename { return .rename }
        return .normal
    }
}

/// Правила списка чатов: сортировка, заголовок строки, переименование.
public enum ChatsSidebar {
    /// Ограничение длины заголовка (как `maxlength="80"` в эталоне).
    public static let maxTitleLength = Chats.maxTitleLength

    /// Заголовок строки: `shownAsk` снимает служебные эмодзи; пустой → «New chat».
    public static func rowTitle(_ chat: Chat) -> String {
        let shown = TranscriptModel.shownAsk(chat.title).trimmed
        return shown.isEmpty ? Chats.defaultTitle : shown
    }

    /// Список для показа: по `updatedAt` убыв., при равенстве — исходный порядок
    /// (стабильная сортировка, как `Array.prototype.sort`).
    public static func rows(chats: [Chat], activeID: String) -> [ChatRow] {
        chats.enumerated()
            .sorted { lhs, rhs in
                if lhs.element.updatedAt != rhs.element.updatedAt {
                    return lhs.element.updatedAt > rhs.element.updatedAt
                }
                return lhs.offset < rhs.offset
            }
            .map { _, chat in
                ChatRow(
                    id: chat.id,
                    title: rowTitle(chat),
                    isActive: chat.id == activeID,
                    updatedAt: chat.updatedAt
                )
            }
    }

    /// Новый заголовок из поля ввода (эталон: `replace(/\s+/g, ' ').trim().slice(0, 80)`).
    /// - Returns: `nil`, если после чистки ничего не осталось (заголовок не меняется).
    public static func renameTitle(_ raw: String) -> String? {
        let collapsed = raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let trimmed = collapsed.trimmed
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(maxTitleLength))
    }

    /// Текст подтверждения удаления (для проверок и UI).
    public static let deleteAsk = "Delete?"
    public static let deleteConfirm = "Delete"
    public static let deleteCancel = "Cancel"
}
