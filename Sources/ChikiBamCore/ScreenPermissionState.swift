import Foundation

/// Состояние разрешения на запись экрана.
public enum ScreenPermissionState: Equatable, Sendable {
    /// Разрешение действует — можно снимать экран.
    case granted
    /// Разрешения нет, пользователь ещё не ходил в настройки.
    case notGranted
    /// Пользователь уже включал разрешение, но текущий процесс его не видит — нужен перезапуск.
    case needsRestart
}

/// Чистая логика определения состояния (без обращений к системе).
public enum ScreenPermissionLogic {
    /// - Parameters:
    ///   - preflight: `CGPreflightScreenCaptureAccess()`
    ///   - functionalProbe: удалось ли получить контент через ScreenCaptureKit
    ///   - userReportedGrant: пользователь уже открывал настройки разрешения в этой сессии
    public static func resolve(
        preflight: Bool,
        functionalProbe: Bool,
        userReportedGrant: Bool
    ) -> ScreenPermissionState {
        if preflight || functionalProbe { return .granted }
        return userReportedGrant ? .needsRestart : .notGranted
    }
}
