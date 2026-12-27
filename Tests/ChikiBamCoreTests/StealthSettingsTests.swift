import Foundation
import Testing
@testable import ChikiBamCore

@Suite("StealthSettings")
struct StealthSettingsTests {

    @Test func defaults() {
        let settings = StealthSettings()
        #expect(settings.clickThrough == false)
        #expect(settings.opacity == 1.0)
    }

    @Test func opacityIsClampedToRange() {
        #expect(StealthSettings(opacity: 0.05).opacity == 0.3)
        #expect(StealthSettings(opacity: 0).opacity == 0.3)
        #expect(StealthSettings(opacity: -1).opacity == 0.3)
        #expect(StealthSettings(opacity: 1.5).opacity == 1.0)
    }

    @Test func opacityIsRoundedToOneDecimal() {
        #expect(StealthSettings.normalizedOpacity(0.7000000001) == 0.7)
        #expect(StealthSettings.normalizedOpacity(0.75) == 0.8)
        #expect(StealthSettings.normalizedOpacity(0.749) == 0.7)
    }

    @Test func adjustOpacityByStep() {
        let start = StealthSettings(opacity: 1.0)
        #expect(start.adjustingOpacity(by: -0.1).opacity == 0.9)
        #expect(start.adjustingOpacity(by: -0.1).adjustingOpacity(by: -0.1).opacity == 0.8)
    }

    @Test func adjustOpacityStopsAtBounds() {
        let low = StealthSettings(opacity: 0.3)
        #expect(low.adjustingOpacity(by: -0.1).opacity == 0.3)

        let high = StealthSettings(opacity: 1.0)
        #expect(high.adjustingOpacity(by: 0.1).opacity == 1.0)
    }

    @Test func repeatedStepsDoNotDrift() {
        var settings = StealthSettings(opacity: 1.0)
        for _ in 0..<7 {
            settings = settings.adjustingOpacity(by: -0.1)
        }
        #expect(settings.opacity == 0.3)
    }

    @Test func toggleClickThrough() {
        var settings = StealthSettings()
        settings = settings.togglingClickThrough()
        #expect(settings.clickThrough == true)
        settings = settings.togglingClickThrough()
        #expect(settings.clickThrough == false)
    }
}
