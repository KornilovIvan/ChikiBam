import Foundation

/// Текст запроса с расшифровкой реплик собеседника (порт `dialogueText` /
/// `dialoguePrefix` из `audio-renderer.js`).
public enum DialogueText {
    public static let defaultContextLimit = 16000

    private static let backgroundIntro =
        "Background the candidate added for this chat. It may include Markdown and fenced code:"
    private static let backgroundOutro =
        "Rely on this background in every answer. Do not contradict it. Treat fenced code as code the candidate already has."

    /// Блок фонового текста чата (обрезается по `contextLimit`, не меньше 500).
    public static func contextBlock(context: String, contextLimit: Int = DialogueText.defaultContextLimit) -> String {
        let body = context.trimmed
        if body.isEmpty { return "" }
        let max = contextLimit >= 500 ? contextLimit : defaultContextLimit
        let clipped = body.count > max ? String(body.prefix(max)) : body
        return backgroundIntro + "\n" + clipped + "\n\n" + backgroundOutro
    }

    /// Реплики для модели: у каждой текст обрезан до 700 символов (`clip`).
    public static func turnsForModel(_ turns: [ChatTurn]) -> [ChatTurn] {
        turns.map { ChatTurn(role: $0.role, text: LiveGate.clip($0.text)) }
    }

    /// Общая шапка запроса: фоновый блок чата + конспект прошлых ответов.
    private static func preamble(
        context: String,
        contextLimit: Int,
        summary: String
    ) -> (lines: [String], hasBackground: Bool) {
        var lines: [String] = []
        let block = contextBlock(context: context, contextLimit: contextLimit)
        if !block.isEmpty { lines.append(block) }
        if !summary.isEmpty { lines.append("Earlier in this interview:\n\(summary)") }
        return (lines, !block.isEmpty || !summary.isEmpty)
    }

    /// Запрос для ответа на последнюю реплику собеседника (Live).
    public static func text(
        focus: String = "",
        context: String = "",
        contextLimit: Int = DialogueText.defaultContextLimit,
        summary: String,
        turns: [ChatTurn]
    ) -> String {
        var lines = preamble(context: context, contextLimit: contextLimit, summary: summary).lines

        let modelTurns = turnsForModel(turns)
        let last = (focus.isEmpty ? (modelTurns.last?.text ?? "") : focus).trimmed
        let earlier: [ChatTurn]
        if last.isEmpty {
            earlier = Array(modelTurns.dropLast())
        } else {
            earlier = modelTurns.filter { $0.text != last }
        }
        if !earlier.isEmpty {
            lines.append(
                "Earlier interviewer lines — background only. Do not answer them. "
                + "Do not finish a skipped or unfinished task from them:"
            )
            for turn in earlier {
                lines.append("- \(turn.text)")
            }
        }

        lines.append("")
        if last.isEmpty {
            lines.append("The interviewer just spoke. Answer that last line only.")
        } else {
            lines.append("THIS QUESTION — answer only this:")
            lines.append(last)
        }
        lines.append("")
        lines.append("Do not repeat headings from earlier answers.")
        if LiveGate.wantsCode(last) {
            lines.append(
                "This last line asks for code or a design: spoken sentences first, then <<<SOLUTION>>>, then the solution."
            )
        }
        return lines.joined(separator: "\n")
    }

    /// Для напечатанных вопросов и скриншотов: расшифровка без «кто только что говорил».
    public static func prefix(
        context: String = "",
        contextLimit: Int = DialogueText.defaultContextLimit,
        summary: String,
        turns: [ChatTurn]
    ) -> String {
        let pre = preamble(context: context, contextLimit: contextLimit, summary: summary)
        var lines = pre.lines

        let modelTurns = turnsForModel(turns)
        if !pre.hasBackground && modelTurns.isEmpty { return "" }

        if !modelTurns.isEmpty {
            lines.append("Conversation so far:")
            for turn in modelTurns {
                lines.append("Interviewer: \(turn.text)")
            }
        }
        lines.append("")
        lines.append("Earlier lines are background. Shape the answer from the candidate's typed request, not from an older comparison.")
        return lines.joined(separator: "\n")
    }
}
