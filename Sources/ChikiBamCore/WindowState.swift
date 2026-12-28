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

/// Состояние окна-оверлея: фрейм, непрозрачность и видимость списка чатов.
public struct WindowState: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var frame: WindowFrame
    public var opacity: Double
    /// Боковая панель чатов открыта (эталон: `localStorage.chatsOpen`, по умолчанию да).
    public var chatsOpen: Bool

    public init(
        version: Int = WindowState.currentVersion,
        frame: WindowFrame,
        opacity: Double = 1,
        chatsOpen: Bool = true
    ) {
        self.version = version
        self.frame = frame
        self.opacity = opacity
        self.chatsOpen = chatsOpen
    }

    /// Терпимое чтение: в старых `window-state.json` поля `chatsOpen` нет.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? WindowState.currentVersion
        frame = try container.decode(WindowFrame.self, forKey: .frame)
        opacity = try container.decodeIfPresent(Double.self, forKey: .opacity) ?? 1
        chatsOpen = try container.decodeIfPresent(Bool.self, forKey: .chatsOpen) ?? true
    }
}
