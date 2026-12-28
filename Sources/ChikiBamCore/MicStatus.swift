import Foundation

/// Режим микрофона в шапке (эталон: `audio-state` → `micState.mode`).
public enum MicMode: String, CaseIterable, Sendable {
    case off
    case starting
    case recording
    case live
}

/// Фаза микрофона: тишина, речь, расшифровка (эталон: `micState.phase`).
public enum MicPhase: String, CaseIterable, Sendable {
    case idle
    case speech
    case transcribing
}

/// Сигнальный цвет шапки (эталон: CSS-переменная `--c` у `.micbar`).
public enum MicSignal: String, CaseIterable, Sendable {
    case muted
    case amber
    case recording
    case listening
    case speech
    case transcribing
}

/// Состояние шапки: режим, фаза, уровень для метра и начало отсчёта таймера.
public struct MicState: Equatable, Sendable {
    public var mode: MicMode
    public var phase: MicPhase
    /// Уровень для метра 0…1 (уже по лог-кривой `meterLevel`).
    public var level: Double
    /// Момент старта Live/записи в мс (`0` — не идёт, таймер пуст).
    public var since: Double

    public init(mode: MicMode = .off, phase: MicPhase = .idle, level: Double = 0, since: Double = 0) {
        self.mode = mode
        self.phase = phase
        self.level = level
        self.since = since
    }

    /// Идёт Live или ручная запись (в эталоне: `on = mode === 'recording' || mode === 'live'`).
    public var isActive: Bool { mode == .recording || mode == .live }

    /// Начало отсчёта таймера; `0`, когда режим не активен.
    public var timeAnchor: Double { isActive ? since : 0 }
}

/// Тексты, цвета и правила индикаторов шапки (порт `micTexts`/`renderMic` из
/// `renderer.js`). Горячие клавиши в подписях берутся из `HotkeyDefaults`.
public enum MicStatus {
    public static let barCount = 7
    /// Высоты полосок метра (эталон: 6/10/14/18/14/10/6).
    public static let barHeights: [Double] = [6, 10, 14, 18, 14, 10, 6]
    /// Затемнение метра в режимах off/starting.
    public static let meterIdleAlpha: Double = 0.35
    /// Через сколько гаснет обычное уведомление в подписи (эталон: 4.5 с).
    public static let noticeSeconds: Double = 4.5

    public static var liveKey: String {
        HotkeyDefaults.bindings[.live]?.displayString ?? "⌃⌥⌘L"
    }

    public static var recordKey: String {
        HotkeyDefaults.bindings[.recordNow]?.displayString ?? "⌃⌥⌘R"
    }

    /// Лог-кривая RMS → 0…1 для метра (эталон: `meterLevel`).
    public static func meterLevel(rms: Float) -> Double {
        let value = Double(max(rms, 1e-4))
        let level = (log10(value) + 2.6) / 2
        return max(0, min(1, level))
    }

    /// Основная подпись (`mic-label`).
    public static func label(for state: MicState) -> String {
        switch state.mode {
        case .starting:
            return "Starting…"
        case .recording:
            return state.phase == .speech ? "Recording · hearing sound" : "Recording"
        case .live:
            switch state.phase {
            case .transcribing: return "Listening · transcribing…"
            case .speech: return "Listening · hearing speech"
            case .idle: return "Listening"
            }
        case .off:
            return state.phase == .transcribing ? "Transcribing…" : "Not listening"
        }
    }

    /// Подпись под основной (`mic-sub`), когда уведомления нет.
    public static func sub(for state: MicState) -> String {
        switch state.mode {
        case .starting:
            return "Opening system audio"
        case .recording:
            return "Interviewer · press \(recordKey) to stop and answer"
        case .live:
            return "Interviewer · \(liveKey) to stop"
        case .off:
            return state.phase == .transcribing
                ? "Turning speech into text"
                : "\(liveKey) live listen · \(recordKey) record"
        }
    }

    /// Сигнальный цвет (эталон: порядок правил CSS — transcribing перекрывает mode).
    public static func signal(for state: MicState) -> MicSignal {
        if state.phase == .transcribing { return .transcribing }
        switch state.mode {
        case .starting: return .amber
        case .recording: return .recording
        case .live: return state.phase == .speech ? .speech : .listening
        case .off: return .muted
        }
    }

    /// Залита ли точка статуса: в off (без расшифровки) она только контурная.
    public static func dotFilled(for state: MicState) -> Bool {
        !(state.mode == .off && state.phase != .transcribing)
    }

    /// Пульсирует ли кольцо вокруг точки.
    public static func pulses(for state: MicState) -> Bool {
        state.mode != .off || state.phase == .transcribing
    }

    /// Период пульсации в секундах (эталон: 1.8 с; речь — 0.9 с; расшифровка — 1.2 с).
    public static func pulsePeriod(for state: MicState) -> Double {
        if state.phase == .transcribing { return 1.2 }
        if state.phase == .speech { return 0.9 }
        return 1.8
    }

    /// Какие полоски метра горят: `on && level > (i + 0.5) / 7`.
    public static func litBars(for state: MicState) -> [Bool] {
        let on = state.isActive
        return (0..<barCount).map { index in
            on && state.level > (Double(index) + 0.5) / Double(barCount)
        }
    }

    /// Прозрачность метра: 0.35 в off/starting, иначе 1.
    public static func meterAlpha(for state: MicState) -> Double {
        (state.mode == .off || state.mode == .starting) ? meterIdleAlpha : 1
    }

    /// Таймер «m:ss» (эталон: `renderMicTime`); пусто, если отсчёт не идёт.
    public static func time(since: Double, now: Double) -> String {
        guard since > 0 else { return "" }
        let seconds = max(0, (now - since) / 1000)
        let whole = Int(seconds.rounded(.down))
        return "\(whole / 60):\(String(format: "%02d", whole % 60))"
    }

    public static func time(for state: MicState, now: Double) -> String {
        time(since: state.timeAnchor, now: now)
    }

    /// Текст индикатора stealth (эталон: `showStealthStatus`): «🖱✕» и/или «NN%».
    public static func stealthText(_ status: StealthStatus?) -> String {
        guard let status else { return "" }
        var parts: [String] = []
        if status.clickThrough { parts.append("🖱✕") }
        if status.opacity < 0.999 {
            parts.append("\(Int((status.opacity * 100).rounded()))%")
        }
        return parts.joined(separator: " ")
    }
}
