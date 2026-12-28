import Foundation

/// Состояние нижней панели ввода (InputBar): текст, занятость, кнопки.
///
/// Эталон (`renderer.js`) не блокирует ввод во время ответа — вопросы встают
/// в очередь (до 3 ждущих). Поэтому `canSend` запрещает отправку только для
/// пустого поля и для переполненной очереди, а занятость показывается титулом
/// кнопки Send («…») и статусом в шапке.
public struct InputBarState: Equatable, Sendable {
    public static let placeholder = "Ask anything… Enter to send"
    public static let maxQueued = 3

    public var text: String
    public var isBusy: Bool
    public var queued: Int
    public var isLive: Bool
    public var isRecording: Bool
    public var maxQueued: Int

    public init(
        text: String = "",
        isBusy: Bool = false,
        queued: Int = 0,
        isLive: Bool = false,
        isRecording: Bool = false,
        maxQueued: Int = InputBarState.maxQueued
    ) {
        self.text = text
        self.isBusy = isBusy
        self.queued = queued
        self.isLive = isLive
        self.isRecording = isRecording
        self.maxQueued = maxQueued
    }

    public var trimmedText: String { text.trimmed }

    /// Очередь уже заполнена — новый вопрос эталон отклонит («Not queued …»).
    public var queueFull: Bool { isBusy && queued >= maxQueued }

    /// Кнопка Send активна: есть непустой текст и очередь не переполнена.
    public var canSend: Bool { !trimmedText.isEmpty && !queueFull }

    /// Титул Send: «…», пока идёт ответ (вопрос встанет в очередь).
    public var sendTitle: String { isBusy ? "…" : "Send" }

    /// Титул Live: «Stop», пока идёт прослушивание (как `renderMic`).
    public var liveTitle: String { isLive ? "Stop" : "Live" }

    /// Подсветка кнопки Live (эталон: `btn-live.on`).
    public var liveHighlighted: Bool { isLive }
}
