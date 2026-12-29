import AppKit

extension NSView {
    /// Пересоздать tracking area для hover-событий (`mouseEntered`/`mouseExited`,
    /// при необходимости с `mouseMoved`). Вызывать из `updateTrackingAreas()`.
    func refreshHoverTracking(
        options: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeAlways, .inVisibleRect]
    ) {
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: options, owner: self, userInfo: nil))
    }
}
