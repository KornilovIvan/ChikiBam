import Foundation
import Testing
@testable import ChikiBamCore

@Suite("AudioCapturePolicy")
struct AudioCapturePolicyTests {

    @Test func retryDelayBackoff() {
        #expect(AudioCapturePolicy.retryDelay(attempt: 0) == 0.5)
        #expect(AudioCapturePolicy.retryDelay(attempt: 1) == 1)
        #expect(AudioCapturePolicy.retryDelay(attempt: 2) == 2)
        #expect(AudioCapturePolicy.retryDelay(attempt: 3) == 4)
        #expect(AudioCapturePolicy.retryDelay(attempt: 4) == 8)
        // Далее — каждые 8 с; отрицательные значения трактуются как первая попытка.
        #expect(AudioCapturePolicy.retryDelay(attempt: 5) == 8)
        #expect(AudioCapturePolicy.retryDelay(attempt: 50) == 8)
        #expect(AudioCapturePolicy.retryDelay(attempt: -1) == 0.5)
    }

    @Test func silenceWithoutOutputIsOk() {
        // Никто не играет — колбэков нет, но tap исправен.
        #expect(AudioCapturePolicy.health(secondsSinceCallback: 60, outputActive: false) == .ok)
    }

    @Test func outputActiveWithoutCallbacksRebuilds() {
        #expect(AudioCapturePolicy.health(secondsSinceCallback: 1.5, outputActive: true) == .ok)
        #expect(AudioCapturePolicy.health(secondsSinceCallback: 3.0, outputActive: true) == .ok)
        #expect(AudioCapturePolicy.health(secondsSinceCallback: 3.1, outputActive: true) == .rebuild)
        #expect(AudioCapturePolicy.health(secondsSinceCallback: 10, outputActive: true) == .rebuild)
    }

    @Test func fallbackAfterTwoTapFailures() {
        #expect(!AudioCapturePolicy.shouldFallbackToScreenCapture(tapFailures: 0))
        #expect(!AudioCapturePolicy.shouldFallbackToScreenCapture(tapFailures: 1))
        #expect(AudioCapturePolicy.shouldFallbackToScreenCapture(tapFailures: 2))
        #expect(AudioCapturePolicy.shouldFallbackToScreenCapture(tapFailures: 3))
    }
}
