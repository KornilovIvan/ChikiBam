import CoreGraphics
import Testing
@testable import ChikiBamCore

@Suite("OverlayGeometry")
struct OverlayGeometryTests {

    @Test func initialFrameIsTopRight() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let frame = OverlayGeometry.initialFrame(visibleFrame: visible)

        #expect(frame.size == CGSize(width: 780, height: 460))
        #expect(frame.maxX == visible.maxX - 20)
        #expect(frame.maxY == visible.maxY - 40)
    }

    @Test func initialFrameUsesVisibleFrameNotFullScreen() {
        // Dock слева 90 px, меню-бар сверху 29 px.
        let visible = CGRect(x: 90, y: 0, width: 1350, height: 846)
        let frame = OverlayGeometry.initialFrame(visibleFrame: visible)

        #expect(frame.maxX == visible.maxX - 20)
        #expect(frame.maxY == visible.maxY - 40)
        #expect(frame.minX >= visible.minX)
        #expect(frame.minY >= visible.minY)
    }

    @Test func initialFrameOnNarrowScreenStaysInside() {
        let visible = CGRect(x: 0, y: 0, width: 800, height: 600)
        let frame = OverlayGeometry.initialFrame(visibleFrame: visible)

        #expect(frame.minX >= visible.minX)
        #expect(frame.maxX <= visible.maxX)
        #expect(frame.minY >= visible.minY)
        #expect(frame.maxY <= visible.maxY)
    }

    @Test func clampedSavedFrameReturnsToVisibleArea() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let offscreen = CGRect(x: 5000, y: 5000, width: 780, height: 460)
        let frame = OverlayGeometry.clamped(offscreen, to: visible)

        #expect(frame.maxX == visible.maxX)
        #expect(frame.maxY == visible.maxY)
    }

    @Test func clampedSizeRespectsMinimum() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let tiny = CGRect(x: 100, y: 100, width: 50, height: 50)
        let frame = OverlayGeometry.clamped(tiny, to: visible)

        #expect(frame.size == OverlayGeometry.minSize)
    }

    @Test func bestScreenFramePicksScreenWithLargestIntersection() {
        let left = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let right = CGRect(x: 1440, y: 0, width: 1920, height: 1055)

        // Окно целиком на правом экране.
        #expect(OverlayGeometry.bestScreenFrame(for: CGRect(x: 2000, y: 200, width: 780, height: 460), in: [left, right]) == right)
        // Окно пересекает оба, но большая часть — справа.
        #expect(OverlayGeometry.bestScreenFrame(for: CGRect(x: 1200, y: 100, width: 780, height: 460), in: [left, right]) == right)
        // Большая часть — слева.
        #expect(OverlayGeometry.bestScreenFrame(for: CGRect(x: 1000, y: 100, width: 780, height: 460), in: [left, right]) == left)
    }

    @Test func bestScreenFrameFallsBackToNearestWhenOffscreen() {
        let left = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let right = CGRect(x: 1440, y: 0, width: 1920, height: 1055)

        let farRight = CGRect(x: 5000, y: 100, width: 780, height: 460)
        #expect(OverlayGeometry.bestScreenFrame(for: farRight, in: [left, right]) == right)

        let farLeft = CGRect(x: -3000, y: 100, width: 780, height: 460)
        #expect(OverlayGeometry.bestScreenFrame(for: farLeft, in: [left, right]) == left)
    }

    @Test func restoredFrameClampsIntoRemainingScreen() {
        let onlyScreen = CGRect(x: 0, y: 0, width: 1440, height: 875)
        // Сохранено на отключённом мониторе справа.
        let saved = CGRect(x: 2000, y: 100, width: 780, height: 460)

        let restored = OverlayGeometry.restoredFrame(saved, in: [onlyScreen])

        #expect(onlyScreen.contains(restored))
    }

    @Test func restoredFrameKeepsPositionWhenStillVisible() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let saved = CGRect(x: 500, y: 300, width: 780, height: 460)

        #expect(OverlayGeometry.restoredFrame(saved, in: [screen]) == saved)
    }

    @Test func movedOffsetsFrame() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let frame = CGRect(x: 100, y: 100, width: 780, height: 460)

        #expect(OverlayGeometry.moved(frame, dx: 40, dy: 0, in: [screen]).origin == CGPoint(x: 140, y: 100))
        #expect(OverlayGeometry.moved(frame, dx: 0, dy: 40, in: [screen]).origin == CGPoint(x: 100, y: 140))
        #expect(OverlayGeometry.moved(frame, dx: -40, dy: 0, in: [screen]).origin == CGPoint(x: 60, y: 100))
        #expect(OverlayGeometry.moved(frame, dx: 0, dy: -40, in: [screen]).origin == CGPoint(x: 100, y: 60))
    }

    @Test func movedClampsAtScreenEdge() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let atRightEdge = CGRect(x: 660, y: 100, width: 780, height: 460)

        let moved = OverlayGeometry.moved(atRightEdge, dx: 40, dy: 0, in: [screen])

        #expect(moved.maxX == screen.maxX)
        #expect(moved.origin.y == atRightEdge.origin.y)
    }
}
