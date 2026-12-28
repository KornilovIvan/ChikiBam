import AppKit
import ChikiBamCore

/// Индикатор уровня из 7 полосок (эталон: `.meter`, `renderMic`).
/// Горят `lit[i] == true`, незажжённые — половинной высоты и цветом `--meter`.
@MainActor
final class MeterView: NSView {
    private let bars: [NSView] = (0..<MicStatus.barCount).map { _ in NSView() }
    private var lit: [Bool] = Array(repeating: false, count: MicStatus.barCount)
    private var color: NSColor = PanelTheme.muted

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        for bar in bars {
            bar.wantsLayer = true
            bar.layer?.cornerRadius = 2
            addSubview(bar)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize { PanelTheme.meterSize }

    func update(lit: [Bool], color: NSColor, alpha: CGFloat) {
        self.lit = lit
        self.color = color
        alphaValue = alpha
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let width: CGFloat = 3
        let gap: CGFloat = 2
        let total = width * CGFloat(bars.count) + gap * CGFloat(bars.count - 1)
        var x = (bounds.width - total) / 2
        for (index, bar) in bars.enumerated() {
            let full = CGFloat(MicStatus.barHeights[min(index, MicStatus.barHeights.count - 1)])
            let isLit = index < lit.count && lit[index]
            let height = isLit ? full : full * 0.5
            bar.frame = NSRect(x: x, y: (bounds.height - height) / 2, width: width, height: height)
            bar.layer?.backgroundColor = (isLit ? color : PanelTheme.meter).cgColor
            x += width + gap
        }
    }
}
