import CoreGraphics
import Foundation

/// Правила скриншота (паритет с Electron-эталоном).
public enum ScreenshotRules {
    /// Максимальная сторона захвата (чтобы кроп сохранял детали).
    public static let captureMaxSide: CGFloat = 2560
    /// Максимальная сторона изображения, отправляемого в API.
    public static let sendMaxSide: CGFloat = 1600
    /// Качество JPEG (0…1).
    public static let jpegQuality: Double = 0.75

    /// Минимальные размеры окна, которое считаем «окном, в котором работает пользователь».
    public static let minWindowWidth: CGFloat = 300
    public static let minWindowHeight: CGFloat = 200

    /// Доля площади дисплея: меньше — окно мелкое (превью звонка), больше — окно почти во весь экран.
    public static let minWindowShare: CGFloat = 0.2
    public static let maxWindowShare: CGFloat = 0.95

    /// Кандидат на «окно на переднем плане»: обычный слой (0), видимое, чужое, не меньше 300×200.
    public static func isFrontWindowCandidate(
        layer: Int,
        alpha: Double,
        ownerPID: Int32,
        bounds: CGRect,
        ownPID: Int32
    ) -> Bool {
        layer == 0 && alpha > 0 && ownerPID != ownPID
            && bounds.width >= minWindowWidth
            && bounds.height >= minWindowHeight
    }

    /// Прямоугольник кропа в пикселях изображения.
    /// `nil` — кропать не нужно (окно вне дисплея, слишком мелкое или почти весь экран).
    /// Координаты `display` и `window` — points, top-left (как у `SCDisplay.frame` и `CGWindowBounds`).
    public static func cropRect(display: CGRect, window: CGRect, imageSize: CGSize) -> CGRect? {
        let clipped = window.intersection(display)
        guard !clipped.isNull, clipped.width > 0, clipped.height > 0 else { return nil }
        guard display.width > 0, display.height > 0 else { return nil }

        let share = (clipped.width * clipped.height) / (display.width * display.height)
        guard share >= minWindowShare, share <= maxWindowShare else { return nil }

        return pixelRect(pointRect: clipped, display: display, imageSize: imageSize)
    }

    /// Пересчёт прямоугольника из points (top-left, глобальные координаты) в пиксели изображения.
    public static func pixelRect(pointRect: CGRect, display: CGRect, imageSize: CGSize) -> CGRect? {
        guard display.width > 0, display.height > 0 else { return nil }
        let sx = imageSize.width / display.width
        let sy = imageSize.height / display.height
        let x = ((pointRect.minX - display.minX) * sx).rounded()
        let y = ((pointRect.minY - display.minY) * sy).rounded()
        let width = (pointRect.width * sx).rounded()
        let height = (pointRect.height * sy).rounded()
        let clampedWidth = min(width, imageSize.width - x)
        let clampedHeight = min(height, imageSize.height - y)
        guard x >= 0, y >= 0, clampedWidth > 0, clampedHeight > 0 else { return nil }
        return CGRect(x: x, y: y, width: clampedWidth, height: clampedHeight)
    }

    /// Пиксельный размер захвата дисплея с ограничением `captureMaxSide`.
    public static func capturePixelSize(
        pointSize: CGSize,
        scale: CGFloat,
        maxSide: CGFloat = captureMaxSide
    ) -> CGSize {
        guard pointSize.width > 0, pointSize.height > 0, scale > 0 else { return .zero }
        var width = pointSize.width * scale
        var height = pointSize.height * scale
        let longest = max(width, height)
        if longest > maxSide {
            let factor = maxSide / longest
            width *= factor
            height *= factor
        }
        return CGSize(width: width.rounded(), height: height.rounded())
    }

    /// Размер после ресайза до `sendMaxSide` (если длинная сторона больше).
    public static func resizeSize(pixelSize: CGSize, maxSide: CGFloat = sendMaxSide) -> CGSize {
        let longest = max(pixelSize.width, pixelSize.height)
        guard longest > maxSide, longest > 0 else { return pixelSize }
        let factor = maxSide / longest
        return CGSize(
            width: max(1, (pixelSize.width * factor).rounded()),
            height: max(1, (pixelSize.height * factor).rounded())
        )
    }
}
