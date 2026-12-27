import AppKit
import CoreGraphics
import ImageIO
@preconcurrency import ScreenCaptureKit
import UniformTypeIdentifiers
import ChikiBamCore

struct ScreenshotResult {
    let jpegData: Data
    let pixelWidth: Int
    let pixelHeight: Int
    /// Описание источника для лога: «whole screen» или «window <App>».
    let sourceDescription: String
}

enum ScreenshotError: Error, CustomStringConvertible {
    case permissionDenied
    case noDisplay
    case captureFailed(String)

    var description: String {
        switch self {
        case .permissionDenied: return "Screen Recording permission is required"
        case .noDisplay: return "No display available"
        case .captureFailed(let reason): return "Capture failed: \(reason)"
        }
    }
}

/// Снимок экрана через ScreenCaptureKit с фолбэком на `/usr/sbin/screencapture`.
@MainActor
final class ScreenshotService {
    private let log: AppLog

    init(log: AppLog = .shared) {
        self.log = log
    }

    /// Снимок для вопроса: дисплей с курсором → кроп по окну на переднем плане →
    /// ресайз до 1600 → JPEG 75 %.
    func captureForQuestion() async throws -> ScreenshotResult {
        guard ScreenPermission.isGranted else { throw ScreenshotError.permissionDenied }
        guard let screen = screenUnderCursor() ?? NSScreen.screens.first else { throw ScreenshotError.noDisplay }

        let (image, displayFrame) = try await captureDisplay(screen: screen, showsCursor: true)

        var resultImage = image
        var sourceDescription = "whole screen"

        if let front = frontWindow() {
            if let rect = ScreenshotRules.cropRect(
                display: displayFrame,
                window: front.bounds,
                imageSize: CGSize(width: image.width, height: image.height)
            ), let cropped = image.cropping(to: rect) {
                resultImage = cropped
                sourceDescription = "window \(front.app ?? "?")"
            }
        }

        let target = ScreenshotRules.resizeSize(pixelSize: CGSize(width: resultImage.width, height: resultImage.height))
        if Int(target.width) != resultImage.width || Int(target.height) != resultImage.height,
           let resized = resize(resultImage, to: target) {
            resultImage = resized
        }

        guard let data = jpegData(from: resultImage, quality: ScreenshotRules.jpegQuality) else {
            throw ScreenshotError.captureFailed("JPEG encode")
        }

        log.write("screen: \(sourceDescription) \(resultImage.width)×\(resultImage.height)")
        return ScreenshotResult(
            jpegData: data,
            pixelWidth: resultImage.width,
            pixelHeight: resultImage.height,
            sourceDescription: sourceDescription
        )
    }

    /// Снимок того, что видят зрители в прямоугольнике оверлея (StealthCheck).
    /// `appKitRect` — `panel.frame` в координатах AppKit (bottom-left).
    /// Собственные окна исключаются из захвата.
    func captureBehindOverlay(appKitRect: CGRect) async throws -> ScreenshotResult {
        guard ScreenPermission.isGranted else { throw ScreenshotError.permissionDenied }
        guard let primary = NSScreen.screens.first else { throw ScreenshotError.noDisplay }

        // AppKit (bottom-left) → CG (top-left).
        let cgRect = CGRect(
            x: appKitRect.minX,
            y: primary.frame.height - appKitRect.maxY,
            width: appKitRect.width,
            height: appKitRect.height
        )

        let screen = NSScreen.screens.first(where: { $0.frame.intersects(appKitRect) }) ?? primary
        let (image, displayFrame) = try await captureDisplay(screen: screen, showsCursor: false)

        guard let pixelRect = ScreenshotRules.pixelRect(
            pointRect: cgRect,
            display: displayFrame,
            imageSize: CGSize(width: image.width, height: image.height)
        ), let cropped = image.cropping(to: pixelRect) else {
            throw ScreenshotError.captureFailed("overlay rect is outside the display")
        }

        guard let data = jpegData(from: cropped, quality: 0.85) else {
            throw ScreenshotError.captureFailed("JPEG encode")
        }

        return ScreenshotResult(
            jpegData: data,
            pixelWidth: cropped.width,
            pixelHeight: cropped.height,
            sourceDescription: "overlay area"
        )
    }

    // MARK: - Захват

    private func captureDisplay(screen: NSScreen, showsCursor: Bool) async throws -> (image: CGImage, displayFrame: CGRect) {
        let displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value

        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == displayID }) ?? content.displays.first else {
                throw ScreenshotError.noDisplay
            }

            // Явно исключаем собственные окна (в дополнение к sharingType = .none).
            let ownPID = ProcessInfo.processInfo.processIdentifier
            let ownWindows = content.windows.filter { $0.owningApplication?.processID == ownPID }

            let pixelSize = ScreenshotRules.capturePixelSize(
                pointSize: display.frame.size,
                scale: screen.backingScaleFactor
            )
            let config = SCStreamConfiguration()
            config.width = max(1, Int(pixelSize.width))
            config.height = max(1, Int(pixelSize.height))
            config.showsCursor = showsCursor
            config.capturesAudio = false

            let filter = SCContentFilter(display: display, excludingWindows: ownWindows)
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            return (image, display.frame)
        } catch let error as ScreenshotError {
            throw error
        } catch {
            log.write("screen: ScreenCaptureKit failed (\(error)), trying screencapture")
            if let fallback = await captureWithScreencaptureTool() {
                return fallback
            }
            throw ScreenshotError.captureFailed("\(error)")
        }
    }

    /// Фолбэк: `/usr/sbin/screencapture -x -m -t jpg` (основной дисплей; уважает `sharingType = .none`).
    private func captureWithScreencaptureTool() async -> (image: CGImage, displayFrame: CGRect)? {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("chikibam-shot-\(UUID().uuidString)", isDirectory: true)
        let file = dir.appendingPathComponent("screen.jpg")
        let path = file.path
        defer { try? FileManager.default.removeItem(at: dir) }

        let ok = await Task.detached { () -> Bool in
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            task.arguments = ["-x", "-m", "-t", "jpg", path]
            do {
                try task.run()
            } catch {
                return false
            }
            task.waitUntilExit()
            return task.terminationStatus == 0
        }.value

        guard ok, let data = try? Data(contentsOf: file),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }

        // `screencapture -m` снимает основной дисплей; его CG-фрейм начинается с (0, 0).
        let primary = NSScreen.screens.first
        let frame = CGRect(
            x: 0,
            y: 0,
            width: primary?.frame.width ?? CGFloat(image.width),
            height: primary?.frame.height ?? CGFloat(image.height)
        )
        return (image, frame)
    }

    // MARK: - Окно на переднем плане

    private func frontWindow() -> (bounds: CGRect, app: String?)? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        let ownPID = ProcessInfo.processInfo.processIdentifier

        for raw in list {
            guard let layer = raw[kCGWindowLayer as String] as? Int,
                  let alpha = raw[kCGWindowAlpha as String] as? Double,
                  let pid = raw[kCGWindowOwnerPID as String] as? Int,
                  let boundsDict = raw[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict) else {
                continue
            }
            if ScreenshotRules.isFrontWindowCandidate(
                layer: layer,
                alpha: alpha,
                ownerPID: Int32(pid),
                bounds: bounds,
                ownPID: ownPID
            ) {
                return (bounds, raw[kCGWindowOwnerName as String] as? String)
            }
        }
        return nil
    }

    // MARK: - Картинки

    private func screenUnderCursor() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) }
    }

    private func resize(_ image: CGImage, to size: CGSize) -> CGImage? {
        let width = max(1, Int(size.width))
        let height = max(1, Int(size.height))
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else {
            return nil
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    private func jpegData(from image: CGImage, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        let properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
