import Foundation
import ChikiBamCore

/// Звуковая часть Live и ручной записи: `AudioCaptureController` → `VadSegmenter`
/// → `LiveEngine` (сегменты + тик VAD), плюс сбор PCM для ручной записи (⌘⇧R).
@MainActor
final class LiveAudioSession: LiveAudioBridge {
    private let engine: LiveEngine
    private let log: AppLog
    private var controller: AudioCaptureController?
    private var liveSegmenter: VadSegmenter?
    private var manualSegmenter: VadSegmenter?
    private var manual = false
    private var liveLevel: Float = 0
    private var liveSpeaking = false
    private var manualLevel: Float = 0
    private var manualSpeaking = false

    init(engine: LiveEngine, log: AppLog = .shared) {
        self.engine = engine
        self.log = log
    }

    // MARK: - Live (постоянное прослушивание)

    func startLive() {
        stopLive()
        let segmenter = VadSegmenter()
        liveSegmenter = segmenter
        liveLevel = 0
        liveSpeaking = false
        let engine = self.engine
        let threshold = segmenter.constants.minThreshold
        let controller = AudioCaptureController(log: log) { [weak self] chunk in
            if let segment = segmenter.processTick(chunk) {
                engine.enqueue(
                    wav: Wav.encode(samples: segment.pcm, sampleRate: 16000),
                    force: segment.forced
                )
            }
            // Голос сейчас или уже идёт речь (эталон: `anyVoice = voiced || speaking`).
            let voiced = segmenter.level > max(threshold, segmenter.noise * 3)
            let anyVoice = voiced || segmenter.speaking
            engine.tick(anyVoice: anyVoice)
            self?.liveLevel = segmenter.level
            self?.liveSpeaking = anyVoice
        }
        self.controller = controller
        controller.start()
    }

    func stopLive() {
        controller?.stop()
        controller = nil
        liveSegmenter = nil
        liveLevel = 0
        liveSpeaking = false
    }

    /// ⌘⇧R в Live: дорезать текущий сегмент и отправить его сразу.
    func forceCutLive() {
        guard let segmenter = liveSegmenter, let segment = segmenter.forceCut() else { return }
        engine.enqueue(
            wav: Wav.encode(samples: segment.pcm, sampleRate: 16000),
            force: segment.forced
        )
    }

    // MARK: - Ручная запись (⌘⇧R вне Live)

    func startManualRecording() {
        stopLive()
        let segmenter = VadSegmenter()
        segmenter.beginManual()
        manualSegmenter = segmenter
        manual = true
        manualLevel = 0
        manualSpeaking = false
        let threshold = segmenter.constants.minThreshold
        let controller = AudioCaptureController(log: log) { [weak self] chunk in
            segmenter.appendManual(chunk)
            let rms = AudioMath.rms(int16: chunk)
            self?.manualLevel = rms
            self?.manualSpeaking = rms > threshold
        }
        self.controller = controller
        controller.start()
    }

    /// Остановить запись и вернуть WAV 16 кГц mono (nil — слишком короткая запись).
    func stopManualRecording() -> Data? {
        guard manual else { return nil }
        manual = false
        manualLevel = 0
        manualSpeaking = false
        controller?.stop()
        controller = nil
        defer { manualSegmenter = nil }
        guard let samples = manualSegmenter?.endManual(), !samples.isEmpty else { return nil }
        return Wav.encode(samples: samples, sampleRate: 16000)
    }

    var isManualRecording: Bool { manual }

    /// RMS текущего звука (0…1) для метра в шапке.
    var level: Float { manual ? manualLevel : liveLevel }

    /// Есть голос в текущем тике (эталон: `anyVoice`).
    var isSpeaking: Bool { manual ? manualSpeaking : liveSpeaking }
}
