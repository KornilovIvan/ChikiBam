import Foundation
import Testing
@testable import ChikiBamCore

@Suite("Smooth scroll")
struct SmoothScrollTests {
    @Test func stepAccumulatesTargetAtTenPointsPerLine() {
        var model = SmoothScrollModel(current: 100)
        model.add(lines: 3, maxOffset: 1000)
        // 3 «строки» колеса = 30 pt — как шаг самого AppKit. Вверх → смещение меньше.
        #expect(abs(model.target - 70) < 0.001)
        #expect(abs(model.current - 100) < 0.001, "До первого кадра контент не двигается")
        model.add(lines: 3, maxOffset: 1000)
        #expect(abs(model.target - 40) < 0.001)
    }

    @Test func targetClampedToContentRange() {
        var model = SmoothScrollModel(current: 0)
        model.add(lines: 3, maxOffset: 1000)
        #expect(abs(model.target) < 0.001, "Выше начала ленты не уезжаем")

        model.add(lines: -1000, maxOffset: 500)
        #expect(abs(model.target - 500) < 0.001, "Ниже низа не уезжаем")

        model.add(lines: 3, maxOffset: 0)
        #expect(abs(model.target) < 0.001, "Нулевой диапазон — цель сжимается в 0")
    }

    @Test func advanceMovesEveryFrameWithoutOvershoot() {
        var model = SmoothScrollModel(current: 200)
        model.add(lines: 3, maxOffset: 5000)
        var offsets: [CGFloat] = []
        for _ in 0..<60 {
            offsets.append(model.advance(dt: 1.0 / 60.0))
        }
        // Первый кадр уже двигает контент — «стоящих» кадров нет.
        #expect(offsets[0] < 200)
        #expect(offsets[0] > 170)
        for index in 1..<offsets.count {
            #expect(offsets[index] <= offsets[index - 1])
            #expect(offsets[index] >= 170 - 0.001)
        }
        #expect(abs(model.current - 170) < 0.001, "Доехали точно к цели")
        #expect(!model.isAnimating)
    }

    @Test func stepSettlesWithinQuarterOfSecond() {
        var model = SmoothScrollModel(current: 100)
        model.add(lines: 3, maxOffset: 5000)
        // 15 кадров = 0.25 с при 60 Гц.
        for _ in 0..<15 {
            model.advance(dt: 1.0 / 60.0)
        }
        #expect(abs(model.current - 70) < 0.3)
        #expect(!model.isAnimating)
    }

    @Test func smallDeltasAreSmoothNotSteppy() {
        var model = SmoothScrollModel(current: 100)
        model.add(lines: 3, maxOffset: 5000)
        let first = model.advance(dt: 1.0 / 60.0)
        // Один шаг колеса размазан: за первый кадр уходит заметно меньше шага.
        let moved = 100 - first
        #expect(moved < 10)
        #expect(moved > 3)
    }

    @Test func stopHaltsAtCurrentOffset() {
        var model = SmoothScrollModel(current: 500)
        model.add(lines: 30, maxOffset: 5000)
        model.advance(dt: 1.0 / 60.0)
        let stopped = model.current
        model.stop()
        #expect(!model.isAnimating)
        let after = model.advance(dt: 1.0 / 60.0)
        #expect(abs(after - stopped) < 0.0001)
        // Следующее колесо стартует с этого же места.
        model.add(lines: 1, maxOffset: 5000)
        #expect(abs(model.target - (stopped - 10)) < 0.001)
    }

    @Test func syncResetsToExternalOffset() {
        var model = SmoothScrollModel(current: 0)
        model.add(lines: 30, maxOffset: 5000)
        model.sync(current: 700)
        #expect(abs(model.current - 700) < 0.001)
        #expect(abs(model.target - 700) < 0.001)
        #expect(!model.isAnimating)
    }

    @Test func bigStepStillConverges() {
        var model = SmoothScrollModel(current: 4000)
        model.add(lines: 300, maxOffset: 5000)
        for _ in 0..<120 {
            model.advance(dt: 1.0 / 60.0)
        }
        #expect(abs(model.current - 1000) < 0.001)
    }
}
