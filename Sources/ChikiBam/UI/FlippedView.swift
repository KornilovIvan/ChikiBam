import AppKit

/// Пустой вид с перевёрнутой осью Y: ручная раскладка «сверху вниз»
/// (карточки окон контекста и вопросов, шапки и т. п.).
@MainActor
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
