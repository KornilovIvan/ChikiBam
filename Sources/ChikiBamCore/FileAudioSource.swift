import Foundation

/// Реплей WAV (16 kHz / mono / Int16) как `AudioSource` — для отладки VAD и Live без железа.
@MainActor
public final class FileAudioSource: AudioSource {
    public let sampleRate = 16000
    public private(set) var isRunning = false

    /// Время последнего выданного чанка (heartbeat).
    public private(set) var lastCallbackAt: Date?

    private let samples: [Int16]
    private let chunkSamples: Int
    private var offset = 0
    private var timer: Timer?
    private var onChunk: (@MainActor ([Int16]) -> Void)?

    /// - Parameters:
    ///   - wavData: содержимое WAV (обязательно 16 kHz mono Int16).
    ///   - chunkMs: длина чанка в миллисекундах (по умолчанию 50 мс — как тик VAD).
    public init?(wavData: Data, chunkMs: Int = 50) {
        guard let decoded = Wav.decode(wavData),
              decoded.sampleRate == 16000,
              decoded.channels == 1 else {
            return nil
        }
        self.samples = decoded.samples
        self.chunkSamples = max(1, 16000 * chunkMs / 1000)
    }

    /// Следующий чанк (для детерминированных тестов и реплея без таймера); `nil` — конец файла.
    public func nextChunk() -> [Int16]? {
        guard offset < samples.count else { return nil }
        let end = min(offset + chunkSamples, samples.count)
        let chunk = Array(samples[offset..<end])
        offset = end
        lastCallbackAt = Date()
        return chunk
    }

    /// Перемотка в начало.
    public func rewind() {
        offset = 0
    }

    public func start(onChunk: @escaping @MainActor ([Int16]) -> Void) async throws {
        guard !isRunning else { return }
        self.onChunk = onChunk
        isRunning = true

        let interval = Double(chunkSamples) / Double(sampleRate)
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard let chunk = self.nextChunk() else {
                    self.stop()
                    return
                }
                self.onChunk?(chunk)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
        isRunning = false
        onChunk = nil
    }
}
