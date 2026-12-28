import Foundation

/// Содержимое `chats.json` (формат эталона: `{ activeId, chats }`).
public struct ChatsPayload: Codable, Equatable, Sendable {
    public var activeId: String
    public var chats: [Chat]

    public init(activeId: String = "", chats: [Chat] = []) {
        self.activeId = activeId
        self.chats = chats
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        activeId = try container.decodeIfPresent(String.self, forKey: .activeId) ?? ""
        chats = try container.decodeIfPresent([Chat].self, forKey: .chats) ?? []
    }
}

/// Хранилище чатов: чтение/запись с чисткой и лимитами эталона.
public final class ChatsStore {
    public static let maxChats = 60

    public let fileURL: URL
    private let contextLimit: () -> Int

    public init(
        fileURL: URL = AppInfo.dataDirectory.appendingPathComponent(AppInfo.chatsFileName),
        contextLimit: @escaping () -> Int = { Chats.defaultContextLimit }
    ) {
        self.fileURL = fileURL
        self.contextLimit = contextLimit
    }

    /// Чаты с диска; битый файл откладывается в `chats.json.corrupt`, возвращается пусто.
    public func load() -> ChatsPayload {
        guard let data = try? Data(contentsOf: fileURL) else {
            return ChatsPayload()
        }
        guard let decoded = JSONTextRepair.decode(ChatsPayload.self, from: data) else {
            quarantineCorruptFile(data)
            return ChatsPayload()
        }
        return normalized(decoded)
    }

    /// Запись: чистка, фильтр пустых id, не больше 60 чатов, атомарно.
    @discardableResult
    public func save(_ payload: ChatsPayload) throws -> ChatsPayload {
        let clean = normalized(payload)
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(clean)
        try data.write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        return clean
    }

    /// Чистка по лимитам: контекст — по текущим настройкам, порядок сохраняется
    /// (новые чаты первыми, как в UI эталона).
    public func normalized(_ payload: ChatsPayload) -> ChatsPayload {
        let limit = contextLimit()
        let cleaned = payload.chats
            .map { Chats.cleanChat($0, contextLimit: limit) }
            .filter { !$0.id.isEmpty }
        let chats = Array(cleaned.prefix(Self.maxChats))
        let activeId: String
        if !payload.activeId.isEmpty, chats.contains(where: { $0.id == payload.activeId }) {
            activeId = payload.activeId
        } else {
            activeId = chats.first?.id ?? ""
        }
        return ChatsPayload(activeId: activeId, chats: chats)
    }

    private func quarantineCorruptFile(_ data: Data) {
        let backup = fileURL.appendingPathExtension("corrupt")
        try? data.write(to: backup, options: .atomic)
    }
}
