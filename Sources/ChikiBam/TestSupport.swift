import AppKit
import ChikiBamCore

/// Общие помощники CLI-режимов `--*-test`: счётчик провалов, окно с
/// `PanelRootView`, временная папка, PNG-снимки и разбор аргументов.

/// Счётчик провалов проверок CLI-режима.
@MainActor
final class TestChecks {
    let name: String
    private(set) var failures = 0

    init(_ name: String) {
        self.name = name
    }

    func check(_ condition: Bool, _ message: String) {
        guard !condition else { return }
        fail(message)
    }

    func fail(_ message: String) {
        failures += 1
        print("\(name)-test: FAIL \(message)")
    }

    /// Итог: «<name>-test: failures=N» и код выхода для `exit`.
    func finish() -> Int32 {
        print("\(name)-test: failures=\(failures)")
        return failures == 0 ? 0 : 1
    }
}

/// Окно с `PanelRootView` для UI-проверок без запуска приложения.
@MainActor
enum TestWindow {
    static func make(
        size: NSSize = OverlayGeometry.defaultSize
    ) -> (root: PanelRootView, window: NSWindow) {
        NSApplication.shared.setActivationPolicy(.accessory)
        let root = PanelRootView(frame: NSRect(origin: .zero, size: size))
        root.autoresizingMask = [.width, .height]
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.contentView = root
        window.setFrameOrigin(NSPoint(x: 80, y: 80))
        window.orderFrontRegardless()
        root.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        return (root, window)
    }
}

/// Временная папка CLI-проверки (удаляется по `deinit`).
@MainActor
final class TestDirectory {
    let url: URL

    init(_ prefix: String) {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("chiki-\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    func file(_ name: String) -> URL {
        url.appendingPathComponent(name)
    }
}

/// Значение аргумента после флага (`--png /tmp/x`).
@MainActor
func testArgument(_ flag: String, in arguments: [String]) -> String? {
    guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else {
        return nil
    }
    return arguments[index + 1]
}

/// PNG-снимок вью в файл `<base>-<name>.png`; `nil` — не удалось сохранить.
@MainActor
func writeTestPNG(_ view: NSView, base: String, name: String) -> URL? {
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
    view.cacheDisplay(in: view.bounds, to: rep)
    guard let data = rep.representation(using: .png, properties: [:]) else { return nil }
    let url = URL(fileURLWithPath: "\(base)-\(name).png")
    do {
        try data.write(to: url)
        return url
    } catch {
        return nil
    }
}

/// Прямоугольник строкой `x,y,wxh` (для логов CLI-режимов).
@MainActor
func testRectString(_ rect: NSRect) -> String {
    let x = Int(rect.origin.x.rounded())
    let y = Int(rect.origin.y.rounded())
    let width = Int(rect.size.width.rounded())
    let height = Int(rect.size.height.rounded())
    return "\(x),\(y),\(width)x\(height)"
}

/// Цвет строкой `r,g,b@a` (для CLI-проверок темы).
@MainActor
func testColorString(_ color: NSColor?) -> String {
    guard let color = color?.usingColorSpace(.sRGB) else { return "nil" }
    let r = Int((color.redComponent * 255).rounded())
    let g = Int((color.greenComponent * 255).rounded())
    let b = Int((color.blueComponent * 255).rounded())
    let a = Int((color.alphaComponent * 100).rounded())
    return "\(r),\(g),\(b)@\(a)"
}
