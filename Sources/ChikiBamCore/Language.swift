import Foundation

/// Язык разговора (подсказка для промпта и выбора модели распознавания).
public enum Language: String, CaseIterable, Codable, Sendable {
    case auto
    case en
    case ru
    case hi
    case hinglish

    /// Неизвестное/пустое значение → `.auto` (как в эталоне).
    public init(rawOrAuto value: String?) {
        self = Language(rawValue: (value ?? "").lowercased()) ?? .auto
    }
}

/// Строковые помощники.
extension String {
    /// Обрезка пробелов и переводов строк с обоих концов.
    public var trimmed: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Обрезка пробелов и переводов строк в конце (аналог `trimEnd`).
    public var trimmedTrailing: String {
        var result = self
        while let last = result.last, last.isWhitespace {
            result.removeLast()
        }
        return result
    }
}
