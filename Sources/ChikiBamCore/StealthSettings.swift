import Foundation

/// Настройки «стелс»-режима окна: click-through и непрозрачность.
public struct StealthSettings: Equatable, Sendable {
    public static let minOpacity: Double = 0.3
    public static let maxOpacity: Double = 1.0
    public static let opacityStep: Double = 0.1

    public var clickThrough: Bool
    public var opacity: Double

    public init(clickThrough: Bool = false, opacity: Double = 1) {
        self.clickThrough = clickThrough
        self.opacity = Self.normalizedOpacity(opacity)
    }

    /// Диапазон 0.3…1.0 с округлением до десятых (чтобы не накапливать 0.7000000001).
    public static func normalizedOpacity(_ value: Double) -> Double {
        let clamped = min(maxOpacity, max(minOpacity, value))
        return (clamped * 10).rounded() / 10
    }

    /// Настройки с изменённой на `delta` непрозрачностью.
    public func adjustingOpacity(by delta: Double) -> StealthSettings {
        var copy = self
        copy.opacity = Self.normalizedOpacity(opacity + delta)
        return copy
    }

    /// Настройки с переключённым click-through.
    public func togglingClickThrough() -> StealthSettings {
        var copy = self
        copy.clickThrough.toggle()
        return copy
    }
}

/// Статус стелс-режима для индикатора в UI.
public struct StealthStatus: Equatable, Sendable {
    public var clickThrough: Bool
    public var opacity: Double
    public var message: String

    public init(clickThrough: Bool, opacity: Double, message: String) {
        self.clickThrough = clickThrough
        self.opacity = opacity
        self.message = message
    }
}
