import Foundation

/// Сообщение чата (то, что видно в панели ответов).
public struct ChatMessage: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case user
        case bot
        case error

        /// Неизвестный вид из старого файла → `.user` (как в эталоне).
        public init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = Kind(rawValue: raw) ?? .user
        }
    }

    public var kind: Kind
    public var text: String

    public init(kind: Kind, text: String) {
        self.kind = kind
        self.text = text
    }

    /// Терпимое чтение: неизвестный/отсутствующий `kind` → `.user`, нет текста → "".
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawKind = try container.decodeIfPresent(String.self, forKey: .kind) ?? "user"
        kind = Kind(rawValue: rawKind) ?? .user
        text = try container.decodeIfPresent(String.self, forKey: .text) ?? ""
    }
}

/// Реплика собеседника в расшифровке Live.
public struct ChatTurn: Codable, Equatable, Sendable {
    public var role: String
    public var text: String

    public init(role: String = "interviewer", text: String) {
        self.role = role
        self.text = text
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        role = try container.decodeIfPresent(String.self, forKey: .role) ?? "interviewer"
        text = try container.decodeIfPresent(String.self, forKey: .text) ?? ""
    }
}

/// Чат (история одной сессии/собеседования).
public struct Chat: Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    /// Метка времени в миллисекундах (как `Date.now()` в эталоне).
    public var updatedAt: Double
    public var summary: String
    public var messages: [ChatMessage]
    public var turns: [ChatTurn]
    public var context: String

    public init(
        id: String = "",
        title: String = Chats.defaultTitle,
        updatedAt: Double = Date().timeIntervalSince1970 * 1000,
        summary: String = "",
        messages: [ChatMessage] = [],
        turns: [ChatTurn] = [],
        context: String = ""
    ) {
        self.id = id
        self.title = title
        self.updatedAt = updatedAt
        self.summary = summary
        self.messages = messages
        self.turns = turns
        self.context = context
    }

    /// Терпимое чтение старых/чужих файлов: отсутствующие поля → дефолты.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? ""
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        updatedAt = try container.decodeIfPresent(Double.self, forKey: .updatedAt) ?? 0
        summary = try container.decodeIfPresent(String.self, forKey: .summary) ?? ""
        messages = try container.decodeIfPresent([ChatMessage].self, forKey: .messages) ?? []
        turns = try container.decodeIfPresent([ChatTurn].self, forKey: .turns) ?? []
        context = try container.decodeIfPresent(String.self, forKey: .context) ?? ""
    }
}

/// Профиль кандидата — попадает в контекст как заметка.
public struct CandidateProfile: Codable, Equatable, Sendable {
    public var name: String?
    public var role: String?
    public var experience: String?
    public var skills: String?
    public var notes: String?

    public init(
        name: String? = nil,
        role: String? = nil,
        experience: String? = nil,
        skills: String? = nil,
        notes: String? = nil
    ) {
        self.name = name
        self.role = role
        self.experience = experience
        self.skills = skills
        self.notes = notes
    }
}

/// Нормализация чатов и заметка профиля (порт `lib/chats.js`).
public enum Chats {
    public static let maxIDLength = 40
    public static let maxTitleLength = 80
    public static let maxSummaryLength = 4000
    public static let maxMessages = 250
    public static let maxMessageText = 16000
    public static let maxTurns = 40
    public static let maxTurnText = 2000
    public static let defaultContextLimit = 16000
    public static let defaultTitle = "New chat"

    /// Заметка профиля для контекста; пустые поля пропускаются.
    public static func profileNote(_ profile: CandidateProfile?) -> String {
        guard let profile else { return "" }
        let rows: [(String, String?)] = [
            ("Name", profile.name),
            ("Interviewing for", profile.role),
            ("Experience", profile.experience),
            ("Key skills", profile.skills),
            ("Notes", profile.notes),
        ]
        return rows.compactMap { label, value -> String? in
            guard let value = value?.trimmed, !value.isEmpty else { return nil }
            return "\(label): \(value)"
        }.joined(separator: "\n")
    }

    /// Приводит чат к лимитам и безопасным значениям (порт `cleanChat`).
    public static func cleanChat(
        _ raw: Chat?,
        contextLimit: Int = Chats.defaultContextLimit,
        now: Double = Date().timeIntervalSince1970 * 1000
    ) -> Chat {
        let id = String((raw?.id ?? "").prefix(maxIDLength))

        let rawTitle = String((raw?.title ?? "").prefix(maxTitleLength))
        let title = rawTitle.isEmpty ? defaultTitle : rawTitle

        let rawUpdated = raw?.updatedAt ?? 0
        let updatedAt = rawUpdated > 0 ? rawUpdated : now

        let summary = String((raw?.summary ?? "").prefix(maxSummaryLength))

        let messages: [ChatMessage] = Array((raw?.messages ?? []).suffix(maxMessages)).map { message in
            ChatMessage(
                kind: message.kind,
                text: String(message.text.prefix(maxMessageText))
            )
        }

        let turns: [ChatTurn] = Array(
            (raw?.turns ?? []).filter { $0.role != "me" }.suffix(maxTurns)
        ).map { turn in
            ChatTurn(role: "interviewer", text: String(turn.text.prefix(maxTurnText)))
        }

        let limit = max(0, contextLimit)
        let context = String((raw?.context ?? "").prefix(limit))

        return Chat(
            id: id,
            title: title,
            updatedAt: updatedAt,
            summary: summary,
            messages: messages,
            turns: turns,
            context: context
        )
    }
}
