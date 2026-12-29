import CoreGraphics

/// Геометрия окна-оверлея.
/// Система координат AppKit: начало — левый нижний угол, `visibleFrame` уже исключает меню-бар и Dock.
public enum OverlayGeometry {
    public static let defaultSize = CGSize(width: 780, height: 460)
    public static let minSize = CGSize(width: 300, height: 160)
    public static let rightMargin: CGFloat = 20
    public static let topMargin: CGFloat = 40

    /// Стартовый фрейм: прижат к правому верхнему углу видимой области с отступами,
    /// с клампингом внутрь `visibleFrame`.
    public static func initialFrame(visibleFrame: CGRect) -> CGRect {
        let size = clampedSize(defaultSize, to: visibleFrame.size)
        let frame = CGRect(
            x: visibleFrame.maxX - size.width - rightMargin,
            y: visibleFrame.maxY - topMargin - size.height,
            width: size.width,
            height: size.height
        )
        return clamped(frame, to: visibleFrame)
    }

    /// Размер с учётом минимума (300×160 — ширина нужна, чтобы в шапку
    /// поместились системные кнопки окна), но не больше доступной области.
    public static func clampedSize(_ size: CGSize, to bounds: CGSize) -> CGSize {
        let minWidth = min(minSize.width, bounds.width)
        let minHeight = min(minSize.height, bounds.height)
        let width = min(max(size.width, minWidth), bounds.width)
        let height = min(max(size.height, minHeight), bounds.height)
        return CGSize(width: width, height: height)
    }

    /// Клампит фрейм (например, сохранённый) внутрь видимой области экрана.
    public static func clamped(_ frame: CGRect, to visibleFrame: CGRect) -> CGRect {
        let size = clampedSize(frame.size, to: visibleFrame.size)
        var x = frame.origin.x
        var y = frame.origin.y
        if x + size.width > visibleFrame.maxX { x = visibleFrame.maxX - size.width }
        if x < visibleFrame.minX { x = visibleFrame.minX }
        if y + size.height > visibleFrame.maxY { y = visibleFrame.maxY - size.height }
        if y < visibleFrame.minY { y = visibleFrame.minY }
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    /// Экран (его `visibleFrame`), с которым фрейм пересекается сильнее всего;
    /// если пересечений нет — ближайший к центру фрейма.
    public static func bestScreenFrame(for frame: CGRect, in screens: [CGRect]) -> CGRect? {
        guard !screens.isEmpty else { return nil }

        var best: CGRect?
        var bestArea: CGFloat = 0
        for screen in screens {
            let area = intersectionArea(frame, screen)
            if area > bestArea {
                bestArea = area
                best = screen
            }
        }
        if let best, bestArea > 0 {
            return best
        }

        let center = CGPoint(x: frame.midX, y: frame.midY)
        return screens.min { distanceSquared(from: center, to: $0) < distanceSquared(from: center, to: $1) }
    }

    /// Фрейм, пригодный для показа на текущей конфигурации экранов:
    /// выбирает подходящий экран и клампит в его `visibleFrame`.
    public static func restoredFrame(_ saved: CGRect, in screens: [CGRect]) -> CGRect {
        guard let visible = bestScreenFrame(for: saved, in: screens) else { return saved }
        return clamped(saved, to: visible)
    }

    /// Сдвигает фрейм на (dx, dy) и клампит в видимую область подходящего экрана.
    public static func moved(_ frame: CGRect, dx: CGFloat, dy: CGFloat, in screens: [CGRect]) -> CGRect {
        restoredFrame(frame.offsetBy(dx: dx, dy: dy), in: screens)
    }

    private static func intersectionArea(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let inter = a.intersection(b)
        guard !inter.isNull, !inter.isEmpty else { return 0 }
        return inter.width * inter.height
    }

    private static func distanceSquared(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return dx * dx + dy * dy
    }
}
