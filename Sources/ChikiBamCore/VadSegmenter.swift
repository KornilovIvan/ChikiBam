import Foundation

/// Сегмент речи, вырезанный VAD (16 kHz mono Int16).
public struct VadSegment: Equatable, Sendable {
    public var pcm: [Int16]
    public var speechMs: Int
    public var peak: Float
    /// Разрез по «ответить сейчас» (хоткей), а не по тишине/лимиту.
    public var forced: Bool
    public var durationMs: Int

    public init(pcm: [Int16], speechMs: Int, peak: Float, forced: Bool, durationMs: Int) {
        self.pcm = pcm
        self.speechMs = speechMs
        self.peak = peak
        self.forced = forced
        self.durationMs = durationMs
    }
}

/// VAD и нарезка системного звука (порт логики EasySobes `audio-renderer.js`).
/// Чистый модуль: время идёт тиками `tickMs`, аудио подаётся чанками 16 kHz mono Int16.
/// Пустой чанк — «тишина без данных» (tap не вызывает IOProc, когда никто не играет).
public final class VadSegmenter {
    public struct Constants: Sendable {
        /// Длина тика (мс) — совпадает с периодом drain у источника.
        public var tickMs: Int = 50
        /// Пауза, после которой сегмент считается законченным (2.5 с).
        public var silenceMs: Int = 2500
        /// Минимум речи в сегменте, чтобы он считался речью (400 мс).
        public var minSpeechMs: Int = 400
        /// Принудительный разрез длинного монолога (30 с).
        public var maxSegmentMs: Int = 30000
        /// Ротация пустого сегмента, если никто не говорит (10 с).
        public var idleRotateMs: Int = 10000
        /// Порог RMS: `max(minThreshold, noise * 3)`.
        public var minThreshold: Float = 0.006
        public var noiseStart: Float = 0.005
        public var noiseKeep: Float = 0.995
        public var noiseTake: Float = 0.005
        /// Pre-roll перед началом речи (0.4 с).
        public var preRollMs: Int = 400
        /// Минимальная длительность сегмента/ручной записи (0.3 с).
        public var minSegmentMs: Int = 300
        /// Потолок ручной записи (300 с).
        public var maxManualMs: Int = 300_000

        public init() {}
    }

    public let sampleRate: Int
    public let constants: Constants

    // Диагностика / UI
    public private(set) var level: Float = 0
    public private(set) var speaking = false
    public private(set) var noise: Float
    public private(set) var speechMs = 0
    public private(set) var segmentAgeMs = 0
    public var isManualRecording: Bool { manualRecording }

    private var armed = false
    private var msSinceVoice = 0
    private var peak: Float = 0
    private var segment: [Int16] = []
    private var preRoll: [Int16] = []
    private let preRollCapacity: Int

    private var manualRecording = false
    private var manualSamples: [Int16] = []
    private let manualCapacity: Int

    public init(sampleRate: Int = 16000, constants: Constants = Constants()) {
        self.sampleRate = sampleRate
        self.constants = constants
        self.noise = constants.noiseStart
        self.preRollCapacity = max(1, sampleRate * constants.preRollMs / 1000)
        self.manualCapacity = max(1, sampleRate * constants.maxManualMs / 1000)
    }

    private var minSegmentSamples: Int {
        sampleRate * constants.minSegmentMs / 1000
    }

    // MARK: - Live VAD

    /// Тик VAD. `chunk` — 16 kHz mono на один тик (пустой — тишина без данных).
    /// Возвращает сегмент, если он завершился на этом тике; `nil` — сегмента нет
    /// (или сегмент отброшен: речи меньше `minSpeechMs` / сэмплов меньше `minSegmentMs`).
    @discardableResult
    public func processTick(_ chunk: [Int16]) -> VadSegment? {
        guard !manualRecording else { return nil }

        level = Self.rms(chunk)
        let threshold = max(constants.minThreshold, noise * 3)
        let voiced = level > threshold
        let tick = constants.tickMs

        segmentAgeMs += tick
        if level > peak { peak = level }

        if voiced {
            if !armed {
                armed = true
                segment.append(contentsOf: preRoll)
                preRoll.removeAll(keepingCapacity: true)
            }
            msSinceVoice = 0
            speechMs += tick
            if !speaking && speechMs >= constants.minSpeechMs {
                speaking = true
            }
        } else {
            armed = false
            msSinceVoice += tick
            noise = level < noise ? level : noise * constants.noiseKeep + level * constants.noiseTake
        }

        if armed {
            segment.append(contentsOf: chunk)
        } else {
            appendPreRoll(chunk)
        }

        if speaking && msSinceVoice >= constants.silenceMs {
            return cut(forced: false)
        }
        if segmentAgeMs >= constants.maxSegmentMs && speechMs > 0 {
            return cut(forced: false)
        }
        if !speaking && segmentAgeMs >= constants.idleRotateMs {
            rotate()
        }
        return nil
    }

    /// Принудительный разрез текущего сегмента (хоткей «ответить сейчас» в Live).
    public func forceCut() -> VadSegment? {
        guard !manualRecording else { return nil }
        return cut(forced: true)
    }

    // MARK: - Ручная запись

    /// Начать ручную запись: текущий pre-roll + всё последующее до стопа (VAD-тики игнорируются).
    public func beginManual() {
        guard !manualRecording else { return }
        manualRecording = true
        manualSamples = preRoll
        preRoll.removeAll(keepingCapacity: true)
        rotate()
    }

    /// Добавить чанк во время ручной записи (с потолком `maxManualMs`, старые сэмплы отбрасываются).
    public func appendManual(_ chunk: [Int16]) {
        guard manualRecording, !chunk.isEmpty else { return }
        manualSamples.append(contentsOf: chunk)
        if manualSamples.count > manualCapacity {
            manualSamples.removeFirst(manualSamples.count - manualCapacity)
        }
    }

    /// Завершить ручную запись. `nil` — записано меньше 0.3 с («ничего не записано»).
    public func endManual() -> [Int16]? {
        guard manualRecording else { return nil }
        manualRecording = false
        let samples = manualSamples
        manualSamples.removeAll()
        return samples.count >= minSegmentSamples ? samples : nil
    }

    // MARK: - Внутреннее

    private func cut(forced: Bool) -> VadSegment? {
        let hadSpeech = speechMs >= constants.minSpeechMs
        let pcm = segment
        let cutSpeechMs = speechMs
        let cutPeak = peak
        let durationMs = pcm.count * 1000 / sampleRate

        rotate()

        guard hadSpeech || forced, pcm.count >= minSegmentSamples else { return nil }
        return VadSegment(pcm: pcm, speechMs: cutSpeechMs, peak: cutPeak, forced: forced, durationMs: durationMs)
    }

    private func rotate() {
        armed = false
        speaking = false
        speechMs = 0
        segmentAgeMs = 0
        msSinceVoice = 0
        peak = 0
        segment.removeAll(keepingCapacity: true)
    }

    private func appendPreRoll(_ chunk: [Int16]) {
        guard !chunk.isEmpty else { return }
        preRoll.append(contentsOf: chunk)
        if preRoll.count > preRollCapacity {
            preRoll.removeFirst(preRoll.count - preRollCapacity)
        }
    }

    private static func rms(_ samples: [Int16]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for sample in samples {
            let value = Float(sample) / 32768
            sum += value * value
        }
        return (sum / Float(samples.count)).squareRoot()
    }
}
