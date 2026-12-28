import Foundation

/// Плавная прокрутка для «дискретных» устройств (колесо мыши).
///
/// Тачпад присылает поток пиксельных событий (`hasPreciseScrollingDeltas`),
/// и `NSScrollView` двигает контент равномерно. Колесо мыши присылает редкие
/// шаги по 3 «строки», и AppKit применяет каждый шаг мгновенно: половина
/// кадров стоит на месте, а на некоторых контент прыгает на 30–40 pt — это и
/// выглядит как рывки. Модель накапливает цель и плавно подтягивает к ней
/// текущее смещение каждый кадр (экспоненциальное сглаживание).
public struct SmoothScrollModel: Equatable {
    /// Пунктов на «строку» колеса — столько же, сколько делает сам AppKit
    /// (шаг 11 pt на строку при замере на этом приложении).
    public static let pointsPerLine: CGFloat = 10
    /// Постоянная времени сглаживания (с): шаг 30 pt доезжает примерно за 0.25 с.
    public static let timeConstant: Double = 0.05
    /// Ближе этого к цели — считаем, что доехали (pt).
    public static let settleEpsilon: CGFloat = 0.25

    /// Фактическое смещение контента (pt).
    public private(set) var current: CGFloat
    /// Желаемое смещение (pt).
    public private(set) var target: CGFloat

    public init(current: CGFloat = 0) {
        self.current = current
        self.target = current
    }

    /// Идёт ли ещё анимация.
    public var isAnimating: Bool { current != target }

    /// Подхватить смещение извне (старт анимации, внешняя прокрутка).
    public mutating func sync(current: CGFloat) {
        self.current = current
        target = current
    }

    /// Шаг колеса: прибавляем к цели и ограничиваем диапазоном `[0, maxOffset]`.
    /// Положительная дельта — прокрутка вверх: в flipped-координатах
    /// смещение контента при этом уменьшается.
    public mutating func add(lines: Double, maxOffset: CGFloat) {
        let limit = max(0, maxOffset)
        let next = target - CGFloat(lines) * Self.pointsPerLine
        target = min(max(0, next), limit)
        current = min(max(0, current), limit)
    }

    /// Один кадр: подвинуть `current` к `target`. Возвращает новое смещение.
    @discardableResult
    public mutating func advance(dt: Double) -> CGFloat {
        guard isAnimating, dt > 0 else { return current }
        let k = 1 - exp(-dt / Self.timeConstant)
        current += (target - current) * CGFloat(k)
        // Доехали — фиксируем ровно цель, чтобы не тянуть хвост.
        if abs(target - current) < Self.settleEpsilon {
            current = target
        }
        return current
    }

    /// Остановить: остаёмся на месте (дальше колесо снова стартует с этого места).
    public mutating func stop() {
        target = current
    }
}
