import CoreGraphics
import Foundation

/// Фрейм окна в координатах AppKit (левый нижний угол экрана) — то, что пишется в `window-state.json`.
public struct WindowFrame: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public init(_ rect: CGRect) {
        self.init(
            x: Double(rect.origin.x),
            y: Double(rect.origin.y),
            width: Double(rect.width),
            height: Double(rect.height)
        )
    }

    public var rect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }
}

/// Состояние окна-оверлея: фрейм и непрозрачность.
public struct WindowState: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var frame: WindowFrame
    public var opacity: Double

    public init(version: Int = WindowState.currentVersion, frame: WindowFrame, opacity: Double = 1) {
        self.version = version
        self.frame = frame
        self.opacity = opacity
    }
}
