import Foundation
import ChikiBamCore

/// `AudioSource` поверх Core Audio tap: float32 stereo → 16 kHz mono Int16, чанки раз в 50 мс.
/// Пустой чанк = тишина (tap не вызывает IOProc, когда никто не воспроизводит звук).
@MainActor
final class TapAudioSource: AudioSource {
    let sampleRate = 16000
    private(set) var isRunning = false

    private let capture: TapAudioCapture
    private var resampler: AudioResampler?
    private var timer: Timer?
    private var onChunk: (@MainActor ([Int16]) -> Void)?
    private var stereo: [Float] = []

    /// Время последнего аппаратного колбэка IOProc (heartbeat).
    var lastCallbackAt: Date? { capture.lastCallbackAt }

    init(log: AppLog = .shared) {
        self.capture = TapAudioCapture(log: log)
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

        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.drainTick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        isRunning = false
        onChunk = nil
        resampler = nil
        stereo.removeAll()
        capture.stop()
    }

    private func drainTick() {
        let drained = capture.drain(into: &stereo)
        let mono: [Int16]
        if drained > 0, let resampler {
            mono = resampler.convert(interleaved: stereo)
        } else {
            mono = []
        }
        onChunk?(mono)
    }
}
