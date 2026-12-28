import Foundation
import Testing
@testable import ChikiBamCore

@Suite("MicStatus")
struct MicStatusTests {
    // MARK: - Тексты

    @Test("Подписи и подсказки по режимам и фазам (как micTexts эталона)")
    func labelsAndSubs() {
        #expect(MicStatus.label(for: MicState()) == "Not listening")
        #expect(MicStatus.sub(for: MicState()) == "⌃⌥⌘L live listen · ⌃⌥⌘R record")

        #expect(MicStatus.label(for: MicState(mode: .starting)) == "Starting…")
        #expect(MicStatus.sub(for: MicState(mode: .starting)) == "Opening system audio")

        #expect(MicStatus.label(for: MicState(mode: .recording)) == "Recording")
        #expect(MicStatus.label(for: MicState(mode: .recording, phase: .speech)) == "Recording · hearing sound")
        #expect(
            MicStatus.sub(for: MicState(mode: .recording, phase: .speech))
                == "Interviewer · press ⌃⌥⌘R to stop and answer"
        )

        #expect(MicStatus.label(for: MicState(mode: .live)) == "Listening")
        #expect(MicStatus.label(for: MicState(mode: .live, phase: .speech)) == "Listening · hearing speech")
        #expect(MicStatus.label(for: MicState(mode: .live, phase: .transcribing)) == "Listening · transcribing…")
        #expect(MicStatus.sub(for: MicState(mode: .live)) == "Interviewer · ⌃⌥⌘L to stop")

        #expect(MicStatus.label(for: MicState(mode: .off, phase: .transcribing)) == "Transcribing…")
        #expect(MicStatus.sub(for: MicState(mode: .off, phase: .transcribing)) == "Turning speech into text")

        #expect(MicStatus.liveKey == "⌃⌥⌘L")
        #expect(MicStatus.recordKey == "⌃⌥⌘R")
    }

    // MARK: - Сигнальные цвета

    @Test("Сигнальный цвет: transcribing перекрывает режим (порядок правил CSS)")
    func signals() {
        #expect(MicStatus.signal(for: MicState()) == .muted)
        #expect(MicStatus.signal(for: MicState(mode: .off, phase: .transcribing)) == .transcribing)
        #expect(MicStatus.signal(for: MicState(mode: .starting)) == .amber)
        #expect(MicStatus.signal(for: MicState(mode: .starting, phase: .speech)) == .amber)
        #expect(MicStatus.signal(for: MicState(mode: .recording)) == .recording)
        #expect(MicStatus.signal(for: MicState(mode: .recording, phase: .speech)) == .recording)
        #expect(MicStatus.signal(for: MicState(mode: .recording, phase: .transcribing)) == .transcribing)
        #expect(MicStatus.signal(for: MicState(mode: .live)) == .listening)
        #expect(MicStatus.signal(for: MicState(mode: .live, phase: .speech)) == .speech)
        #expect(MicStatus.signal(for: MicState(mode: .live, phase: .transcribing)) == .transcribing)
    }

    // MARK: - Точка

    @Test("Точка: контур в покое, пульс в активных режимах и при расшифровке")
    func dotRules() {
        #expect(MicStatus.barCount == 7)
        #expect(MicStatus.barHeights == [6, 10, 14, 18, 14, 10, 6])

        #expect(!MicStatus.dotFilled(for: MicState()))
        #expect(MicStatus.dotFilled(for: MicState(mode: .off, phase: .transcribing)))
        #expect(MicStatus.dotFilled(for: MicState(mode: .live)))
        #expect(MicStatus.dotFilled(for: MicState(mode: .recording)))
        #expect(MicStatus.dotFilled(for: MicState(mode: .starting)))

        #expect(!MicStatus.pulses(for: MicState()))
        #expect(MicStatus.pulses(for: MicState(mode: .live)))
        #expect(MicStatus.pulses(for: MicState(mode: .recording)))
        #expect(MicStatus.pulses(for: MicState(mode: .starting)))
        #expect(MicStatus.pulses(for: MicState(mode: .off, phase: .transcribing)))

        #expect(MicStatus.pulsePeriod(for: MicState(mode: .live)) == 1.8)
        #expect(MicStatus.pulsePeriod(for: MicState(mode: .live, phase: .speech)) == 0.9)
        #expect(MicStatus.pulsePeriod(for: MicState(mode: .live, phase: .transcribing)) == 1.2)
    }

    // MARK: - Метр

    @Test("Метр: лог-кривая RMS → 0…1")
    func meterLevel() {
        #expect(MicStatus.meterLevel(rms: 0) == 0)
        #expect(MicStatus.meterLevel(rms: 0.00001) == 0)
        #expect(MicStatus.meterLevel(rms: 1) == 1)          // 1.3 → кламп
        #expect(abs(MicStatus.meterLevel(rms: 0.006) - 0.1891) < 0.001)
        #expect(abs(MicStatus.meterLevel(rms: 0.1) - 0.8) < 0.001)
        #expect(abs(MicStatus.meterLevel(rms: 0.2) - 0.9505) < 0.001)
    }

    @Test("Метр: горят полоски выше порога (i + 0.5) / 7, только в recording/live")
    func litBars() {
        let loud = MicState(mode: .live, phase: .speech, level: 1)
        #expect(MicStatus.litBars(for: loud) == Array(repeating: true, count: 7))

        let quiet = MicState(mode: .live, level: 0)
        #expect(MicStatus.litBars(for: quiet) == Array(repeating: false, count: 7))

        let half = MicState(mode: .live, level: 0.5)
        #expect(MicStatus.litBars(for: half) == [true, true, true, false, false, false, false])

        // В покое и при старте полоски не горят даже при громком уровне.
        #expect(MicStatus.litBars(for: MicState(mode: .off, level: 1)) == Array(repeating: false, count: 7))
        #expect(MicStatus.litBars(for: MicState(mode: .starting, level: 1)) == Array(repeating: false, count: 7))

        // 0.7 > 0.643 (i = 4), но не > 0.786 (i = 5) → пять полосок.
        let recording = MicState(mode: .recording, phase: .speech, level: 0.7)
        #expect(MicStatus.litBars(for: recording) == [true, true, true, true, true, false, false])
    }

    @Test("Метр: прозрачность 0.35 в off/starting")
    func meterAlpha() {
        #expect(MicStatus.meterAlpha(for: MicState()) == 0.35)
        #expect(MicStatus.meterAlpha(for: MicState(mode: .off, phase: .transcribing)) == 0.35)
        #expect(MicStatus.meterAlpha(for: MicState(mode: .starting)) == 0.35)
        #expect(MicStatus.meterAlpha(for: MicState(mode: .live)) == 1)
        #expect(MicStatus.meterAlpha(for: MicState(mode: .recording)) == 1)
    }

    // MARK: - Таймер

    @Test("Таймер: m:ss, пусто без активного режима")
    func timer() {
        #expect(MicStatus.time(since: 0, now: 999_999) == "")
        #expect(MicStatus.time(since: 1000, now: 1000) == "0:00")
        #expect(MicStatus.time(since: 1000, now: 7999) == "0:06")
        #expect(MicStatus.time(since: 1000, now: 8000) == "0:07")
        #expect(MicStatus.time(since: 1000, now: 66_000) == "1:05")
        #expect(MicStatus.time(since: 1_000_000, now: 4_605_000) == "60:05")
        #expect(MicStatus.time(since: 5000, now: 4000) == "0:00")

        // В покое since игнорируется, в recording/live — считается.
        let off = MicState(mode: .off, since: 1000)
        #expect(MicStatus.time(for: off, now: 66_000) == "")
        let live = MicState(mode: .live, since: 1000)
        #expect(MicStatus.time(for: live, now: 66_000) == "1:05")
        let recording = MicState(mode: .recording, since: 5000)
        #expect(MicStatus.time(for: recording, now: 8000) == "0:03")
        let liveTranscribing = MicState(mode: .live, phase: .transcribing, since: 1000)
        #expect(MicStatus.time(for: liveTranscribing, now: 66_000) == "1:05")
    }

    // MARK: - Stealth-индикатор

    @Test("Stealth: «🖱✕» и процент прозрачности")
    func stealthText() {
        #expect(MicStatus.stealthText(nil) == "")
        #expect(MicStatus.stealthText(StealthStatus(clickThrough: false, opacity: 1, message: "")) == "")
        #expect(MicStatus.stealthText(StealthStatus(clickThrough: true, opacity: 1, message: "")) == "🖱✕")
        #expect(MicStatus.stealthText(StealthStatus(clickThrough: false, opacity: 0.5, message: "")) == "50%")
        #expect(MicStatus.stealthText(StealthStatus(clickThrough: true, opacity: 0.5, message: "")) == "🖱✕ 50%")
        #expect(MicStatus.stealthText(StealthStatus(clickThrough: false, opacity: 0.8, message: "")) == "80%")
        // 0.999 округляется до 100% — процент не показываем.
        #expect(MicStatus.stealthText(StealthStatus(clickThrough: false, opacity: 0.9995, message: "")) == "")
    }
}
