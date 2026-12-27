import Foundation

/// Политика живучести захвата звука: backoff переподключения, health-check, порог фолбэка.
public enum AudioCapturePolicy {
    /// Задержки переподключения (как `RETRY_MS` эталона: 0.5/1/2/4/8), затем каждые 8 с.
    public static let retryDelays: [Double] = [0.5, 1, 2, 4, 8]

    /// После стольких подряд неудач tap переключаемся на `SCStreamAudioSource`.
    public static let tapFailureLimit = 2

    /// Нет аппаратных колбэков дольше этого времени при активном выводе звука → tap мёртв.
    public static let heartbeatTimeout: Double = 3

    public enum HealthDecision: Equatable, Sendable {
        case ok
        case rebuild
    }

    /// Задержка перед попыткой `attempt` (0 — первая): 0.5, 1, 2, 4, 8, 8, 8…
    public static func retryDelay(attempt: Int) -> Double {
        retryDelays[min(max(0, attempt), retryDelays.count - 1)]
    }

    /// Здоров ли захват. Отсутствие колбэков — норма, если в системе никто не играет звук
    /// (Core Audio tap не вызывает IOProc в тишине). Пересобираем, только если звук выводится,
    /// а колбэков нет дольше `heartbeatTimeout`.
    public static func health(secondsSinceCallback: Double, outputActive: Bool) -> HealthDecision {
        guard outputActive else { return .ok }
        return secondsSinceCallback > heartbeatTimeout ? .rebuild : .ok
    }

    /// Пора ли переключаться с tap на SCStream (после `tapFailureLimit` неудач подряд).
    public static func shouldFallbackToScreenCapture(tapFailures: Int) -> Bool {
        tapFailures >= tapFailureLimit
    }
}
