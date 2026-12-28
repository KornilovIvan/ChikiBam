import Foundation

/// Батчинг дельт стрима ответа: флаши не чаще `interval` секунд (80 мс ≈ 12–13 Гц),
/// первый флаш — сразу. Время передаётся снаружи (тесты без таймеров).
public struct StreamBatcher: Equatable, Sendable {
    /// 80 мс → ~12.5 обновлений в секунду.
    public static let defaultInterval: Double = 0.08

    public let interval: Double
    private var pending = ""
    private var lastFlush: Double?

    public init(interval: Double = StreamBatcher.defaultInterval) {
        self.interval = interval
    }

    public var hasPending: Bool { !pending.isEmpty }

    /// Добавить порцию текста; вернёт текст для отрисовки, если пора флашить.
    public mutating func push(_ delta: String, now: Double) -> String? {
        pending += delta
        return flushIfDue(now: now)
    }

    /// Флаш, если накопилось и прошло `interval` с прошлого флаша.
    public mutating func flushIfDue(now: Double) -> String? {
        guard !pending.isEmpty else { return nil }
        if let lastFlush, now - lastFlush < interval { return nil }
        return takePending(now: now)
    }

    /// Принудительный флаш — на завершении стрима или ошибке.
    public mutating func flush() -> String? {
        guard !pending.isEmpty else { return nil }
        return takePending(now: nil)
    }

    /// Сколько ждать до следующего флаша (для таймера в UI-слое).
    public func delayUntilNextFlush(now: Double) -> Double {
        guard !pending.isEmpty else { return interval }
        guard let lastFlush else { return 0 }
        return max(0, interval - (now - lastFlush))
    }

    /// Новый стрим: забыть накопленное и время прошлого флаша.
    public mutating func reset() {
        pending = ""
        lastFlush = nil
    }

    private mutating func takePending(now: Double?) -> String {
        let output = pending
        pending = ""
        if let now { lastFlush = now }
        return output
    }
}
