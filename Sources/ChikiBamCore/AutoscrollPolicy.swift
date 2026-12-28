import Foundation

/// Автопистон транскрипта: «прилипание» к низу, пока пользователь не отмотал
/// вверх дальше `stickIfWithin` (24 pt). Возврат к низу — снова прилипает.
public struct AutoscrollPolicy: Equatable, Sendable {
    public static let defaultStickIfWithin: Double = 24

    public let stickIfWithin: Double
    /// Прилип ли вид к низу (по последнему действию пользователя).
    public private(set) var isStuck: Bool

    public init(stickIfWithin: Double = AutoscrollPolicy.defaultStickIfWithin, isStuck: Bool = true) {
        self.stickIfWithin = stickIfWithin
        self.isStuck = isStuck
    }

    /// Расстояние от текущей позиции до низа контента (не меньше нуля).
    public func distanceFromBottom(contentHeight: Double, viewportHeight: Double, offsetY: Double) -> Double {
        max(0, contentHeight - viewportHeight - offsetY)
    }

    /// Пользователь прокрутил: пересчитать прилипание.
    public mutating func userScrolled(contentHeight: Double, viewportHeight: Double, offsetY: Double) {
        let distance = distanceFromBottom(contentHeight: contentHeight, viewportHeight: viewportHeight, offsetY: offsetY)
        isStuck = distance <= stickIfWithin
    }

    /// Нужно ли прокрутить вниз после роста контента (или при открытии чата).
    public func shouldPin(contentHeight: Double, viewportHeight: Double, offsetY: Double) -> Bool {
        guard isStuck else { return false }
        return distanceFromBottom(contentHeight: contentHeight, viewportHeight: viewportHeight, offsetY: offsetY) > 0.5
    }

    /// Новая сессия/чат — снова прилипаем.
    public mutating func reset() {
        isStuck = true
    }

    /// Принудительно отлипнуть (например, при открытии старого чата).
    public mutating func unstick() {
        isStuck = false
    }
}
