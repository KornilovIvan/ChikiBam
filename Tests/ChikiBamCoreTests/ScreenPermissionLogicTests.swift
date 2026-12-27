import Foundation
import Testing
@testable import ChikiBamCore

@Suite("ScreenPermissionLogic")
struct ScreenPermissionLogicTests {

    @Test func preflightTrueMeansGranted() {
        #expect(ScreenPermissionLogic.resolve(preflight: true, functionalProbe: false, userReportedGrant: false) == .granted)
    }

    @Test func functionalProbeTrueMeansGrantedEvenWithoutPreflight() {
        #expect(ScreenPermissionLogic.resolve(preflight: false, functionalProbe: true, userReportedGrant: false) == .granted)
    }

    @Test func notGrantedBeforeVisitingSettings() {
        #expect(ScreenPermissionLogic.resolve(preflight: false, functionalProbe: false, userReportedGrant: false) == .notGranted)
    }

    @Test func needsRestartAfterVisitingSettings() {
        #expect(ScreenPermissionLogic.resolve(preflight: false, functionalProbe: false, userReportedGrant: true) == .needsRestart)
    }
}
