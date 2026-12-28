import Foundation

/// Разбор SSE-строк OpenAI-совместимого стрима (`data: {...}` / `[DONE]`).
public enum SSEParser {
    /// Полезная нагрузка строки SSE; `nil` для комментариев, событий и `[DONE]`.
    public static func payload(fromLine line: String) -> String? {
        var text = line
        while let last = text.last, last == "\n" || last == "\r" {
            text.removeLast()
        }
        guard text.hasPrefix("data:") else { return nil }
        let data = String(text.dropFirst("data:".count)).trimmed
        if data.isEmpty || data == "[DONE]" { return nil }
        return data
    }

    /// Дельта текста из JSON-чанка: `choices[0].delta.content`.
    public static func delta(from payload: String) -> String? {
        guard let data = payload.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let first = choices.first,
              let delta = first["delta"] as? [String: Any],
              let content = delta["content"] as? String,
              !content.isEmpty else {
            return nil
        }
        return content
    }
}
