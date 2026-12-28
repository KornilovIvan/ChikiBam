import AppKit
import ChikiBamCore

/// Подсказка по горячим клавишам на пустом экране (эталон: `.hint` в `#output`,
/// пока в чате нет ни одного сообщения).
///
/// ```
/// Ready when you are
/// [⌃⌥L]  Live listen to the interviewer, then answer
/// [⌃⌥R]  Record once, then answer
/// ...
/// ```
@MainActor
final class HintView: NSView {
    static let padding = NSEdgeInsets(top: 14, left: 4, bottom: 14, right: 4)
    static let titleBottomGap: CGFloat = 10
    static let rowGap: CGFloat = 7
    static let columnGap: CGFloat = 12
    static let chipGap: CGFloat = 4
    static let chipPaddingX: CGFloat = 5
    static let chipPaddingY: CGFloat = 1

    private let title = Hint.title
    private var rows: [HintRow]

    /// Для проверок `--sheet-test`.
    var displayedTitle: String { title }
    var displayedRows: [HintRow] { rows }

    override var isFlipped: Bool { true }

    init(rows: [HintRow] = Hint.rows()) {
        self.rows = rows
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Обновить строки (хоткеи могли переопределить в `settings.json`).
    func setRows(_ rows: [HintRow]) {
        guard rows != self.rows else { return }
        self.rows = rows
        needsDisplay = true
        superview?.needsLayout = true
    }

    // MARK: - Разметка

    private struct Metrics {
        var titleRect: NSRect
        var chips: [[NSRect]]
        var textRects: [NSRect]
        var height: CGFloat
    }

    private static func titleAttributes() -> [NSAttributedString.Key: Any] {
        [
            .font: PanelTheme.sans(14, weight: .semibold),
            .foregroundColor: PanelTheme.text,
        ]
    }

    private static func textAttributes() -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = 1.25
        return [
            .font: PanelTheme.sans(12.5),
            .foregroundColor: PanelTheme.text2,
            .paragraphStyle: paragraph,
        ]
    }

    private static func chipAttributes() -> [NSAttributedString.Key: Any] {
        [
            .font: PanelTheme.sans(11, weight: .semibold),
            .foregroundColor: PanelTheme.text2,
        ]
    }

    private func chipSize(_ key: String) -> NSSize {
        let text = NSAttributedString(string: key, attributes: Self.chipAttributes()).size()
        return NSSize(
            width: ceil(text.width) + Self.chipPaddingX * 2 + 2,
            height: ceil(text.height) + Self.chipPaddingY * 2 + 2
        )
    }

    private func metrics(width: CGFloat) -> Metrics {
        let contentWidth = max(0, width - Self.padding.left - Self.padding.right)
        let titleHeight = ceil(
            NSAttributedString(string: title, attributes: Self.titleAttributes()).size().height
        )
        let titleRect = NSRect(
            x: Self.padding.left,
            y: Self.padding.top,
            width: contentWidth,
            height: titleHeight
        )

        // Левая колонка — по самой широкой группе клавиш (dt, выравнивание вправо).
        let chipGroups = rows.map { row in row.keys.map(chipSize) }
        let columnWidth = chipGroups
            .map { sizes in sizes.reduce(0) { $0 + $1.width } + Self.chipGap * CGFloat(max(0, sizes.count - 1)) }
            .max() ?? 0

        var y = Self.padding.top + titleHeight + Self.titleBottomGap
        var chips: [[NSRect]] = []
        var textRects: [NSRect] = []
        let textX = Self.padding.left + columnWidth + Self.columnGap
        let textWidth = max(0, contentWidth - columnWidth - Self.columnGap)

        for (index, row) in rows.enumerated() {
            let sizes = chipGroups[index]
            let chipsRowWidth = sizes.reduce(0) { $0 + $1.width }
                + Self.chipGap * CGFloat(max(0, sizes.count - 1))
            let chipsHeight = sizes.map(\.height).max() ?? 0
            let textHeight = Self.textHeight(row.text, width: textWidth)
            let rowHeight = max(chipsHeight, textHeight)

            var chipFrames: [NSRect] = []
            var x = Self.padding.left + columnWidth - chipsRowWidth
            for size in sizes {
                chipFrames.append(NSRect(
                    x: x,
                    y: y + ((rowHeight - size.height) / 2).rounded(),
                    width: size.width,
                    height: size.height
                ))
                x += size.width + Self.chipGap
            }
            chips.append(chipFrames)
            textRects.append(NSRect(x: textX, y: y, width: textWidth, height: textHeight))
            y += rowHeight
            if index < rows.count - 1 { y += Self.rowGap }
        }
        return Metrics(
            titleRect: titleRect,
            chips: chips,
            textRects: textRects,
            height: y + Self.padding.bottom
        )
    }

    private static func textHeight(_ text: String, width: CGFloat) -> CGFloat {
        guard width > 1 else { return 0 }
        let attributed = NSAttributedString(string: text, attributes: textAttributes())
        let rect = attributed.boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        return ceil(rect.height)
    }

    /// Высота подсказки для заданной ширины (лента ставит её сверху).
    func requiredHeight(width: CGFloat) -> CGFloat {
        metrics(width: width).height
    }

    // MARK: - Рисование

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let layout = metrics(width: bounds.width)

        NSAttributedString(string: title, attributes: Self.titleAttributes())
            .draw(with: layout.titleRect, options: [.usesLineFragmentOrigin])

        for (index, row) in rows.enumerated() {
            for (chipIndex, rect) in layout.chips[index].enumerated() {
                // Плашка kbd: фон surface-2, рамка line-2, радиус 4.
                let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
                PanelTheme.surface2.setFill()
                path.fill()
                PanelTheme.line2.setStroke()
                path.lineWidth = 1
                path.stroke()

                let key = row.keys[chipIndex]
                let attributed = NSAttributedString(string: key, attributes: Self.chipAttributes())
                let size = attributed.size()
                attributed.draw(at: NSPoint(
                    x: rect.minX + ((rect.width - size.width) / 2).rounded(),
                    y: rect.minY + ((rect.height - size.height) / 2).rounded()
                ))
            }
            NSAttributedString(string: row.text, attributes: Self.textAttributes())
                .draw(with: layout.textRects[index], options: [.usesLineFragmentOrigin, .usesFontLeading])
        }
    }

    func applyTheme() {
        needsDisplay = true
    }
}
