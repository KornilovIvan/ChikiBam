import Carbon.HIToolbox
import Foundation
import Testing
@testable import ChikiBamCore

@Suite("Hotkeys")
struct HotkeySpecTests {

    @Test func defaultsCoverAllActions() {
        #expect(HotkeyDefaults.bindings.count == HotkeyAction.allCases.count)
    }

    @Test func defaultsDisplayStrings() {
        let defaults = HotkeyDefaults.bindings
        #expect(defaults[.toggleOverlay]?.displayString == "⌃⌥Space")
        #expect(defaults[.live]?.displayString == "⌃⌥L")
        #expect(defaults[.recordNow]?.displayString == "⌃⌥R")
        #expect(defaults[.screenshot]?.displayString == "⌃⌥S")
        #expect(defaults[.focusInput]?.displayString == "⌃⌥I")
        #expect(defaults[.clear]?.displayString == "⌃⌥K")
        #expect(defaults[.clickThrough]?.displayString == "⌃⌥T")
        #expect(defaults[.opacityDown]?.displayString == "⌃⌥[")
        #expect(defaults[.opacityUp]?.displayString == "⌃⌥]")
        #expect(defaults[.moveUp]?.displayString == "⌃⌥↑")
        #expect(defaults[.moveDown]?.displayString == "⌃⌥↓")
        #expect(defaults[.moveLeft]?.displayString == "⌃⌥←")
        #expect(defaults[.moveRight]?.displayString == "⌃⌥→")
        #expect(defaults[.quit]?.displayString == "⌃⌥Q")
        // Два модификатора, а не три.
        #expect(HotkeyDefaults.baseModifiers == [.control, .option])
        #expect(!HotkeyDefaults.baseModifiers.contains(.command))
    }

    @Test func defaultsHaveNoDuplicates() {
        let specs = Array(HotkeyDefaults.bindings.values)
        #expect(Set(specs).count == specs.count)
    }

    @Test func parseDisplayStringRoundTrip() {
        for (_, spec) in HotkeyDefaults.bindings {
            #expect(HotkeySpec(displayString: spec.displayString) == spec)
        }
    }

    @Test func parseRejectsGarbage() {
        #expect(HotkeySpec(displayString: "") == nil)
        #expect(HotkeySpec(displayString: "⌃⌥⌘") == nil)
        #expect(HotkeySpec(displayString: "⌃⌥⌘NoSuchKey") == nil)
    }

    @Test func modifiersMatchCarbonConstants() {
        #expect(HotkeyModifiers.control.rawValue == UInt32(controlKey))
        #expect(HotkeyModifiers.option.rawValue == UInt32(optionKey))
        #expect(HotkeyModifiers.command.rawValue == UInt32(cmdKey))
        #expect(HotkeyModifiers.shift.rawValue == UInt32(shiftKey))
    }
}

@Suite("HotkeyConfig")
struct HotkeyConfigTests {

    @Test func overrideChangesBinding() {
        let result = HotkeyConfig.resolve(overrides: ["live": "⌃⌥⌘J"])
        #expect(result.bindings[.live]?.displayString == "⌃⌥⌘J")
        #expect(result.issues.isEmpty)
    }

    @Test func unknownActionIsReported() {
        let result = HotkeyConfig.resolve(overrides: ["nope": "⌃⌥⌘N"])
        #expect(result.issues.count == 1)
        #expect(result.issues[0].contains("nope"))
    }

    @Test func invalidCombinationIsReported() {
        let result = HotkeyConfig.resolve(overrides: ["live": "not a key"])
        #expect(result.issues.count == 1)
        #expect(result.bindings[.live]?.displayString == "⌃⌥L")
    }

    @Test func duplicateOverrideIsRejectedAndDefaultKept() {
        // live переопределён на комбинацию screenshot → конфликт, остаётся дефолт.
        let result = HotkeyConfig.resolve(overrides: ["live": "⌃⌥S"])
        #expect(result.issues.contains { $0.contains("дубль") })
        #expect(result.bindings[.live]?.displayString == "⌃⌥L")
        #expect(result.bindings[.screenshot]?.displayString == "⌃⌥S")
    }
}
