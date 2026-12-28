import AppKit
import ChikiBamCore

/// `NSScrollView` с плавной прокруткой колеса мыши.
///
/// Пиксельные (тачпад, Magic Mouse) события отдаются AppKit как есть — там
/// движение и так равномерное. Дискретные шаги колеса (`hasPreciseScrollingDeltas == false`)
/// перехватываются и размазываются по кадрам через `CADisplayLink`
/// (`SmoothScrollModel`), чтобы контент двигался каждый кадр, а не прыгал.
@MainActor
final class SmoothScrollView: NSScrollView {
    private var model = SmoothScrollModel()
    private var link: CADisplayLink?
    private var lastTime: Double = 0
    /// Смещение, которое выставили сами в прошлом кадре: если оно разошлось с
    /// фактическим — значит контент прокрутили программно (пин к низу, скролл к
    /// выбранному чату) — уступаем ему.
    private var lastApplied: CGFloat?

    override func scrollWheel(with event: NSEvent) {
        guard !event.hasPreciseScrollingDeltas,
              event.momentumPhase.isEmpty,
              event.scrollingDeltaY != 0
        else {
            stopAnimation()
            super.scrollWheel(with: event)
            return
        }
        let maxOffset = max(0, (documentView?.frame.height ?? 0) - contentView.bounds.height)
        guard maxOffset > 0 else {
            stopAnimation()
            super.scrollWheel(with: event)
            return
        }
        if link == nil {
            // Стартуем с фактического смещения, чтобы не дёрнуться.
            model = SmoothScrollModel(current: min(max(0, contentView.bounds.origin.y), maxOffset))
        }
        model.add(lines: Double(event.scrollingDeltaY), maxOffset: maxOffset)
        startAnimation()
    }

    // MARK: - Анимация

    private func startAnimation() {
        guard link == nil else { return }
        let link = displayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
        lastTime = CACurrentMediaTime()
    }

    private func stopAnimation() {
        link?.invalidate()
        link = nil
        lastApplied = nil
        model.stop()
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        // Ограничиваем dt, чтобы после паузы (сон, тяжёлый кадр) не прыгать.
        let dt = min(max(now - lastTime, 1.0 / 240.0), 1.0 / 30.0)
        lastTime = now
        let actual = contentView.bounds.origin.y
        if let lastApplied, abs(actual - lastApplied) > 0.5 {
            // Контент поехал не нами — отдаём управление и останавливаемся.
            model.sync(current: actual)
            stopAnimation()
            return
        }
        let y = model.advance(dt: dt)
        contentView.scroll(to: NSPoint(x: contentView.bounds.origin.x, y: y))
        reflectScrolledClipView(contentView)
        lastApplied = y
        if !model.isAnimating {
            stopAnimation()
        }
    }
}
