import AppKit
import ChikiBamCore

/// Всплывающее уведомление внизу панели (у эталона нет — там `setStatus` в шапке;
/// у нас тост для коротких подтверждений вроде «Copied 3 questions»).
///
/// Показывается на `duration` секунд (по умолчанию 1.8) и сам гаснет.
@MainActor
final class ToastView: NSView {
    static let duration: TimeInterval = 1.8
    static let height: CGFloat = 28
    static let paddingX: CGFloat = 12

    private(set) var text = ""
    private(set) var isShowing = false
    private var hideTask: Task<Void, Never>?

    override var isFlipped: Bool { true }

    /// Для проверок `--sheet-test`.
    var displayedText: String { text }

    override var intrinsicContentSize: NSSize {
        let width = ceil(NSAttributedString(string: text, attributes: Self.textAttributes()).size().width)
        return NSSize(width: width + Self.paddingX * 2, height: Self.height)
    }

    private static func textAttributes() -> [NSAttributedString.Key: Any] {
        [
            .font: PanelTheme.sans(12.5, weight: .semibold),
            .foregroundColor: PanelTheme.text,
        ]
    }

    // MARK: - API

    /// Показать текст на `duration` секунд (повторный вызов перезапускает таймер).
    func show(_ text: String, duration: TimeInterval = ToastView.duration) {
        let trimmed = text.trimmed
        guard !trimmed.isEmpty else {
            hide()
            return
        }
        hideTask?.cancel()
        self.text = trimmed
        isShowing = true
        isHidden = false
        invalidateIntrinsicContentSize()
        needsDisplay = true
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    func hide() {
        hideTask?.cancel()
        hideTask = nil
        guard isShowing || !isHidden else { return }
        isShowing = false
        isHidden = true
        needsDisplay = true
    }

    // MARK: - Рисование

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        // Плашка-пилюля: фон окна, рамка line-2, радиус 14.
        let path = NSBezierPath(
            roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
            xRadius: bounds.height / 2,
            yRadius: bounds.height / 2
        )
        PanelTheme.background.setFill()
        path.fill()
        PanelTheme.line2.setStroke()
        path.lineWidth = 1
        path.stroke()

        let attributed = NSAttributedString(string: text, attributes: Self.textAttributes())
        let size = attributed.size()
        attributed.draw(at: NSPoint(
            x: ((bounds.width - size.width) / 2).rounded(),
            y: ((bounds.height - size.height) / 2).rounded()
        ))
    }

    func applyTheme() {
        needsDisplay = true
    }
}
