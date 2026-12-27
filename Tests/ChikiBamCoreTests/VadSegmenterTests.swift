import Foundation
import Testing
@testable import ChikiBamCore

@Suite("VadSegmenter")
struct VadSegmenterTests {

    /// Один тик: 50 мс @ 16 kHz = 800 сэмплов.
    private func chunk(_ value: Int16) -> [Int16] {
        [Int16](repeating: value, count: 800)
    }

    private func feed(_ segmenter: VadSegmenter, _ ticks: Int, value: Int16) -> [VadSegment] {
        var segments: [VadSegment] = []
        for _ in 0..<ticks {
            if let segment = segmenter.processTick(chunk(value)) {
                segments.append(segment)
            }
        }
        return segments
    }

    // MARK: - Константы

    @Test func constantsMatchReference() {
        let constants = VadSegmenter.Constants()
        #expect(constants.tickMs == 50)
        #expect(constants.silenceMs == 2500)
        #expect(constants.minSpeechMs == 400)
        #expect(constants.maxSegmentMs == 30000)
        #expect(constants.idleRotateMs == 10000)
        #expect(constants.minThreshold == 0.006)
        #expect(constants.noiseStart == 0.005)
        #expect(constants.preRollMs == 400)
        #expect(constants.minSegmentMs == 300)
        #expect(constants.maxManualMs == 300_000)
    }

    // MARK: - Live VAD

    @Test func silenceProducesNoSegments() {
        let segmenter = VadSegmenter()
        #expect(feed(segmenter, 200, value: 0).isEmpty)
        #expect(segmenter.speaking == false)
        #expect(segmenter.speechMs == 0)
    }

    @Test func emptyTicksMeanSilence() {
        let segmenter = VadSegmenter()
        #expect(feed(segmenter, 10, value: 2000).isEmpty) // 500 мс речи
        // Пустые чанки (tap молчит) — тишина: через 2.5 с сегмент закроется.
        var segments: [VadSegment] = []
        for _ in 0..<50 {
            if let segment = segmenter.processTick([]) { segments.append(segment) }
        }
        #expect(segments.count == 1)
        #expect(segments.first?.speechMs == 500)
    }

    @Test func shortBurstIsDropped() {
        let segmenter = VadSegmenter()
        #expect(feed(segmenter, 5, value: 2000).isEmpty) // 250 мс < 400 — не речь
        #expect(segmenter.speaking == false)
        #expect(feed(segmenter, 60, value: 0).isEmpty) // 3 с тишины
        #expect(segmenter.speaking == false)
    }

    @Test func wordsWithShortPausesStayOneSegment() {
        let segmenter = VadSegmenter()
        var segments: [VadSegment] = []

        segments += feed(segmenter, 10, value: 2000) // 500 мс
        segments += feed(segmenter, 20, value: 0) // пауза 1 с
        segments += feed(segmenter, 10, value: 2000) // 500 мс
        segments += feed(segmenter, 20, value: 0) // пауза 1 с
        segments += feed(segmenter, 10, value: 2000) // 500 мс
        #expect(segments.isEmpty)

        segments += feed(segmenter, 50, value: 0) // 2.5 с — разрез
        #expect(segments.count == 1)
        #expect(segments.first?.speechMs == 1500)
        #expect(segments.first?.forced == false)
        #expect(segments.first?.pcm.isEmpty == false)
    }

    @Test func longPauseCutsIntoTwoSegments() {
        let segmenter = VadSegmenter()
        var segments: [VadSegment] = []

        segments += feed(segmenter, 10, value: 2000) // 500 мс
        segments += feed(segmenter, 50, value: 0) // 2.5 с → разрез
        #expect(segments.count == 1)

        segments += feed(segmenter, 10, value: 2000) // 500 мс
        segments += feed(segmenter, 50, value: 0) // 2.5 с → разрез
        #expect(segments.count == 2)
        #expect(segments[0].speechMs == 500)
        #expect(segments[1].speechMs == 500)
    }

    @Test func monologueIsCutAtThirtySeconds() {
        let segmenter = VadSegmenter()
        var segments = feed(segmenter, 600, value: 2000) // ровно 30 с

        #expect(segments.count == 1)
        #expect(segments.first?.durationMs == 30000)
        #expect(segments.first?.speechMs == 30000)

        // Монолог продолжается: ещё 2.5 с речи, затем пауза 2.5 с → второй сегмент.
        segments += feed(segmenter, 50, value: 2000)
        segments += feed(segmenter, 50, value: 0)
        #expect(segments.count == 2)
        #expect(segments.last?.durationMs == 2500)
    }

    @Test func idleRotateResetsQuietSegment() {
        let segmenter = VadSegmenter()
        #expect(feed(segmenter, 3, value: 2000).isEmpty) // 150 мс — ещё не speaking
        #expect(segmenter.speaking == false)

        #expect(feed(segmenter, 200, value: 0).isEmpty) // 10 с → ротация (сегмент сброшен, не отправлен)
        #expect(segmenter.speechMs == 0)
        #expect(segmenter.speaking == false)
    }

    @Test func preRollIsPrependedToSegment() {
        let segmenter = VadSegmenter()
        // 400 мс тихого фона: значение 100 → RMS 0.003, ниже порога 0.006.
        #expect(feed(segmenter, 8, value: 100).isEmpty)
        // Речь 500 мс.
        #expect(feed(segmenter, 10, value: 2000).isEmpty)
        // Пауза 2.5 с → разрез.
        let segments = feed(segmenter, 50, value: 0)

        #expect(segments.count == 1)
        let pcm = segments[0].pcm
        #expect(pcm.count == 6400 + 8000) // pre-roll 0.4 с + 0.5 с речи
        #expect(pcm.first == 100)
        #expect(pcm[6400] == 2000)
    }

    @Test func noiseFloorDropsToZeroInSilence() {
        let segmenter = VadSegmenter()
        _ = feed(segmenter, 5, value: 0)
        #expect(segmenter.noise == 0)

        // Порог = max(0.006, 0) = 0.006: значение 200 (RMS 0.0061) — речь, 100 (0.003) — нет.
        _ = feed(segmenter, 1, value: 200)
        #expect(segmenter.speechMs == 50)
        _ = feed(segmenter, 1, value: 100)
        #expect(segmenter.speechMs == 50)
    }

    @Test func forceCutSendsCurrentSegment() {
        let segmenter = VadSegmenter()
        _ = feed(segmenter, 10, value: 2000) // 500 мс

        let segment = segmenter.forceCut()
        #expect(segment?.forced == true)
        #expect(segment?.speechMs == 500)
        #expect(segment?.pcm.count == 8000)
        #expect(segmenter.forceCut() == nil) // сегмент уже сброшен
    }

    // MARK: - Ручная запись

    @Test func manualRecordingIncludesPreRoll() {
        var constants = VadSegmenter.Constants()
        constants.maxManualMs = 1000
        let segmenter = VadSegmenter(constants: constants)

        _ = feed(segmenter, 4, value: 0) // 200 мс pre-roll

        segmenter.beginManual()
        #expect(segmenter.isManualRecording)
        // Live-тики во время ручной записи игнорируются.
        #expect(segmenter.processTick(chunk(2000)) == nil)

        segmenter.appendManual(chunk(2000))
        segmenter.appendManual(chunk(2000))

        let samples = segmenter.endManual()
        #expect(samples?.count == 3200 + 1600) // pre-roll 200 мс + 100 мс записи
        #expect(samples?.first == 0)
        #expect(samples?[3200] == 2000)
        #expect(!segmenter.isManualRecording)
    }

    @Test func manualRecordingTooShortReturnsNil() {
        let segmenter = VadSegmenter()
        segmenter.beginManual()
        segmenter.appendManual(chunk(2000)) // 50 мс < 0.3 с
        #expect(segmenter.endManual() == nil)
    }

    @Test func manualRecordingIsCappedAtMaxDuration() {
        var constants = VadSegmenter.Constants()
        constants.maxManualMs = 500 // 8000 сэмплов
        let segmenter = VadSegmenter(constants: constants)

        segmenter.beginManual()
        for _ in 0..<20 {
            segmenter.appendManual(chunk(2000)) // 16000 сэмплов > 8000
        }
        let samples = segmenter.endManual()
        #expect(samples?.count == 8000)
    }

    @Test func endManualWithoutBeginReturnsNil() {
        let segmenter = VadSegmenter()
        #expect(segmenter.endManual() == nil)
    }
}

@Suite("FileAudioSource")
@MainActor
struct FileAudioSourceTests {

    private func makeWav(samples: [Int16], sampleRate: UInt32 = 16000, channels: UInt16 = 1) -> Data {
        Wav.encode(samples: samples, sampleRate: sampleRate, channels: channels)
    }

    @Test func decodesAndSplitsIntoFiftyMillisecondChunks() throws {
        let source = try #require(FileAudioSource(wavData: makeWav(samples: [Int16](repeating: 1000, count: 2000))))

        #expect(source.sampleRate == 16000)
        #expect(source.nextChunk()?.count == 800)
        #expect(source.nextChunk()?.count == 800)
        #expect(source.nextChunk()?.count == 400) // хвост
        #expect(source.nextChunk() == nil)
    }

    @Test func rejectsWrongFormat() {
        #expect(FileAudioSource(wavData: makeWav(samples: [Int16](repeating: 0, count: 100), channels: 2)) == nil)
        #expect(FileAudioSource(wavData: makeWav(samples: [Int16](repeating: 0, count: 100), sampleRate: 48000)) == nil)
        #expect(FileAudioSource(wavData: Data()) == nil)
    }

    @Test func rewindRestartsPlayback() throws {
        let source = try #require(FileAudioSource(wavData: makeWav(samples: [Int16](repeating: 1, count: 800))))

        _ = source.nextChunk()
        #expect(source.nextChunk() == nil)

        source.rewind()
        #expect(source.nextChunk()?.count == 800)
    }
}
