import CoreGraphics
import Foundation
import Testing
@testable import ChikiBamCore

@Suite("ScreenshotRules")
struct ScreenshotRulesTests {

    // MARK: - Кандидат на окно переднего плана

    @Test func frontWindowCandidateFilters() {
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 700)
        #expect(ScreenshotRules.isFrontWindowCandidate(layer: 0, alpha: 1, ownerPID: 100, bounds: bounds, ownPID: 999))
        // Свой процесс.
        #expect(!ScreenshotRules.isFrontWindowCandidate(layer: 0, alpha: 1, ownerPID: 999, bounds: bounds, ownPID: 999))
        // Не обычный слой (док, меню-бар, оверлей).
        #expect(!ScreenshotRules.isFrontWindowCandidate(layer: 25, alpha: 1, ownerPID: 100, bounds: bounds, ownPID: 999))
        // Невидимое окно.
        #expect(!ScreenshotRules.isFrontWindowCandidate(layer: 0, alpha: 0, ownerPID: 100, bounds: bounds, ownPID: 999))
        // Маленькое окно (превью звонка).
        #expect(!ScreenshotRules.isFrontWindowCandidate(layer: 0, alpha: 1, ownerPID: 100, bounds: CGRect(x: 0, y: 0, width: 299, height: 700), ownPID: 999))
        #expect(!ScreenshotRules.isFrontWindowCandidate(layer: 0, alpha: 1, ownerPID: 100, bounds: CGRect(x: 0, y: 0, width: 1000, height: 199), ownPID: 999))
    }

    // MARK: - Кроп по окну

    @Test func cropRectScalesToPixels() {
        let display = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let window = CGRect(x: 100, y: 80, width: 1000, height: 700)

        // 1x: пиксели совпадают с points.
        #expect(ScreenshotRules.cropRect(display: display, window: window, imageSize: CGSize(width: 1440, height: 900))
            == CGRect(x: 100, y: 80, width: 1000, height: 700))

        // 2x (Retina): координаты удваиваются.
        #expect(ScreenshotRules.cropRect(display: display, window: window, imageSize: CGSize(width: 2880, height: 1800))
            == CGRect(x: 200, y: 160, width: 2000, height: 1400))
    }

    @Test func cropRectRejectsTooSmallWindow() {
        let display = CGRect(x: 0, y: 0, width: 1440, height: 900)
        // 400×300 = 120000 / 1296000 ≈ 0.09 < 0.2
        let small = CGRect(x: 100, y: 100, width: 400, height: 300)
        #expect(ScreenshotRules.cropRect(display: display, window: small, imageSize: CGSize(width: 1440, height: 900)) == nil)
    }

    @Test func cropRectRejectsNearlyFullScreenWindow() {
        let display = CGRect(x: 0, y: 0, width: 1440, height: 900)
        // 1430×890 ≈ 0.977 > 0.95
        let huge = CGRect(x: 0, y: 0, width: 1430, height: 890)
        #expect(ScreenshotRules.cropRect(display: display, window: huge, imageSize: CGSize(width: 1440, height: 900)) == nil)
    }

    @Test func cropRectClipsWindowToDisplay() {
        let display = CGRect(x: 0, y: 0, width: 1440, height: 900)
        // Окно выходит за правый край дисплея на 200 px: видимая часть 800×700.
        let window = CGRect(x: 640, y: 100, width: 1000, height: 700)
        let rect = ScreenshotRules.cropRect(display: display, window: window, imageSize: CGSize(width: 1440, height: 900))
        #expect(rect == CGRect(x: 640, y: 100, width: 800, height: 700))
    }

    @Test func cropRectRejectsWindowOutsideDisplay() {
        let display = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let outside = CGRect(x: 2000, y: 2000, width: 1000, height: 700)
        #expect(ScreenshotRules.cropRect(display: display, window: outside, imageSize: CGSize(width: 1440, height: 900)) == nil)
    }

    @Test func pixelRectForOverlayArea() {
        let display = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let rect = CGRect(x: 640, y: 65, width: 780, height: 460)

        #expect(ScreenshotRules.pixelRect(pointRect: rect, display: display, imageSize: CGSize(width: 2880, height: 1800))
            == CGRect(x: 1280, y: 130, width: 1560, height: 920))
    }

    // MARK: - Размеры изображения

    @Test func capturePixelSizeCapsLongestSide() {
        // 1440×900 @1x — без изменений.
        #expect(ScreenshotRules.capturePixelSize(pointSize: CGSize(width: 1440, height: 900), scale: 1)
            == CGSize(width: 1440, height: 900))
        // 1440×900 @2x = 2880×1800 → 2560×1600.
        #expect(ScreenshotRules.capturePixelSize(pointSize: CGSize(width: 1440, height: 900), scale: 2)
            == CGSize(width: 2560, height: 1600))
    }

    @Test func resizeSizeCapsLongestSideTo1600() {
        #expect(ScreenshotRules.resizeSize(pixelSize: CGSize(width: 2880, height: 1800)) == CGSize(width: 1600, height: 1000))
        #expect(ScreenshotRules.resizeSize(pixelSize: CGSize(width: 1000, height: 800)) == CGSize(width: 1000, height: 800))
        // Портрет: длинная сторона — высота.
        #expect(ScreenshotRules.resizeSize(pixelSize: CGSize(width: 1200, height: 2400)) == CGSize(width: 800, height: 1600))
    }

    @Test func constantsMatchReference() {
        #expect(ScreenshotRules.jpegQuality == 0.75)
        #expect(ScreenshotRules.captureMaxSide == 2560)
        #expect(ScreenshotRules.sendMaxSide == 1600)
        #expect(ScreenshotRules.minWindowWidth == 300)
        #expect(ScreenshotRules.minWindowHeight == 200)
        #expect(ScreenshotRules.minWindowShare == 0.2)
        #expect(ScreenshotRules.maxWindowShare == 0.95)
    }
}
