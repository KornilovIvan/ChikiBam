import AppKit
import ChikiBamCore

/// Точка состояния с пульсирующим кольцом (эталон: `.mic-dot` и `.mic-dot::after`).
@MainActor
final class StatusDotView: NSView {
    private let ring = CALayer()
    private var color: NSColor = PanelTheme.muted
    private var filled = false
    private var pulses = false
    private var period: Double = 1.8

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 5
        layer?.borderWidth = 2
        layer?.masksToBounds = false
        ring.borderWidth = 2
        ring.cornerRadius = 11
        ring.frame = NSRect(x: -6, y: -6, width: 22, height: 22)
        ring.isHidden = true
        ring.opacity = 0
        layer?.addSublayer(ring)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize { NSSize(width: PanelTheme.dotSize, height: PanelTheme.dotSize) }

    func update(color: NSColor, filled: Bool, pulses: Bool, period: Double) {
        guard color != self.color || filled != self.filled || pulses != self.pulses || period != self.period else {
            return
        }
        self.color = color
        self.filled = filled
        self.pulses = pulses
        self.period = period

        layer?.borderColor = color.cgColor
        layer?.backgroundColor = filled ? color.cgColor : NSColor.clear.cgColor
        ring.borderColor = color.cgColor
        applyPulse()
    }

    private func applyPulse() {
        ring.removeAnimation(forKey: "pulse")
        guard pulses else {
            ring.isHidden = true
            ring.opacity = 0
            return
        }
        ring.isHidden = false
        ring.opacity = 1

        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 0.55
        scale.toValue = 1.6
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.85
        fade.toValue = 0.0
        let group = CAAnimationGroup()
        group.animations = [scale, fade]
        group.duration = period
        group.repeatCount = .infinity
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        ring.add(group, forKey: "pulse")
    }
}
