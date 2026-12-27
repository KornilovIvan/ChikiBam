import AppKit
import ChikiBamCore

/// StealthCheck: снимает экран, вырезает прямоугольник оверлея и показывает превью —
/// то, что видят зрители шаринга на месте оверлея.
@MainActor
final class StealthCheckController {
    private let service: ScreenshotService
    private let log: AppLog
    private var window: PreviewWindow?

    init(service: ScreenshotService = ScreenshotService(), log: AppLog = .shared) {
        self.service = service
        self.log = log
    }

    func run(panel: OverlayPanel) async {
        do {
            let result = try await service.captureBehindOverlay(appKitRect: panel.frame)
            guard let image = NSImage(data: result.jpegData) else {
                throw ScreenshotError.captureFailed("preview image decode")
            }
            log.write("stealth check: \(result.pixelWidth)×\(result.pixelHeight)")
            showPreview(image: image, caption: Self.caption(for: panel.frame))
        } catch {
            log.write("stealth check failed: \(error)")
            showPreview(image: nil, caption: "Stealth check failed: \(error)")
        }
    }

    private static func caption(for frame: CGRect) -> String {
        let size = "\(Int(frame.width))×\(Int(frame.height)) at \(Int(frame.origin.x)),\(Int(frame.origin.y))"
        return "What screen-share viewers see here (\(size)). "
            + "If you can't see the overlay in this image, it is hidden from screen sharing."
    }

    private func showPreview(image: NSImage?, caption: String) {
        if window == nil {
            window = PreviewWindow()
        }
        window?.show(image: image, caption: caption)
    }
}
