import Foundation
import ChikiBamCore

/// `AudioSource` поверх Core Audio tap: float32 stereo → 16 kHz mono Int16, чанки раз в 50 мс.
/// Пустой чанк = тишина (tap не вызывает IOProc, когда никто не воспроизводит звук).
@MainActor
final class TapAudioSource: TickedAudioSource, AudioSource {
    private let capture: TapAudioCapture

    /// Время последнего аппаратного колбэка IOProc (heartbeat).
    var lastCallbackAt: Date? { capture.lastCallbackAt }

    init(log: AppLog = .shared) {
        self.capture = TapAudioCapture(log: log)
        super.init()
    }

    func start(onChunk: @escaping @MainActor ([Int16]) -> Void) async throws {
        guard !isRunning else { return }

        try capture.start()

        let rate = capture.format.mSampleRate > 0 ? capture.format.mSampleRate : 48000
        guard let resampler = AudioResampler(sampleRate: rate) else {
            capture.stop()
            throw TapAudioError.startFailed(-1)
        }

        self.resampler = resampler
        self.onChunk = onChunk
        isRunning = true
        startTicking()
    }

    override func stopSource() {
        capture.stop()
    }

    override func drainStereo(into buffer: inout [Float]) -> Int {
        capture.drain(into: &buffer)
    }
}
