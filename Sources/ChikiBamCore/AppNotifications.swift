import Foundation

/// Имена распределённых уведомлений (DistributedNotificationCenter) между экземплярами приложения.
public enum AppNotifications {
    /// Второй экземпляр просит уже запущенный показать окно.
    public static let showOverlay = Notification.Name("com.chikibam.app.show")
}
