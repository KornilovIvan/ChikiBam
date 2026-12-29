import AppKit
import ChikiBamCore

/// Служебный режим шага 22: собрать оверлей без запуска приложения, прогнать
/// состояния шапки/нижней панели, распечатать кадры и (по желанию) сохранить PNG.
/// `ChikiBam --panel-test [--size 780x460] [--png /tmp/panel]`
@MainActor
enum PanelTestCommand {
    static func runIfRequested(_ arguments: [String]) async -> Int32? {
        guard arguments.contains("--panel-test") else { return nil }

        let size = parseSize(arguments) ?? OverlayGeometry.defaultSize
        let pngBase = testArgument("--png", in: arguments)

        let (root, window) = TestWindow.make(size: size)

        let checks = TestChecks("panel")
        let check = checks.check

        func apply(
            name: String,
            mic: MicState,
            notice: String = "",
            noticeBusy: Bool = false,
            stealth: StealthStatus? = nil,
            input: InputBarState = InputBarState(),
            now: Double = 60_000,
            savePNG: Bool = false
        ) {
            root.updateHeader(
                mic: mic,
                notice: notice,
                noticeBusy: noticeBusy,
                stealthText: MicStatus.stealthText(stealth),
                now: now
            )
            root.updateInput(input)
            root.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            dump(root, name)
            if savePNG, let pngBase {
                if let file = writeTestPNG(root, base: pngBase, name: name) {
                    print("panel-test: png \(file.path)")
                } else {
                    checks.fail("png \(name)")
                }
            }
        }

        // 1. Покой: «Not listening», пустое поле, кнопка Send выключена.
        apply(name: "off", mic: MicState(), savePNG: true)
        check(root.header.displayedLabel == "Not listening", "off label")
        check(root.header.displayedSub == MicStatus.sub(for: MicState()), "off sub")
        check(root.header.displayedTime.isEmpty, "off time empty")
        check(root.inputBar.sendButton.title == "Send", "off send title")
        check(root.inputBar.sendButton.isEnabled == false, "off send disabled")
        check(root.inputBar.liveButton.title == "◉ Live", "off live title")
        check(root.inputBar.contextButton.isHidden == false, "off context visible")

        // 2. Live + речь, таймер 1:05, текст в поле → Send активна.
        apply(
            name: "live",
            mic: MicState(mode: .live, phase: .speech, level: 0.7, since: 1000),
            input: InputBarState(text: "What is TCP?", isLive: true),
            now: 66_000,
            savePNG: true
        )
        check(root.header.displayedLabel == "Listening · hearing speech", "live label")
        check(root.header.displayedSub.isEmpty, "live sub empty")
        check(root.header.displayedTime == "1:05", "live time")
        check(root.inputBar.liveButton.title == "◉ Stop", "live button title")
        check(root.inputBar.sendButton.isEnabled, "live send enabled")
        check(root.inputBar.sendButton.title == "Send", "live send title")

        // 3. Занятость: ответ идёт, расшифровка, «Thinking…», Send → «…».
        apply(
            name: "busy",
            mic: MicState(mode: .live, phase: .transcribing, level: 0.2, since: 1000),
            notice: "Thinking…",
            noticeBusy: true,
            input: InputBarState(text: "And UDP?", isBusy: true, isLive: true),
            now: 66_000,
            savePNG: true
        )
        check(root.header.displayedLabel == "Listening · transcribing…", "busy label")
        check(root.header.displayedSub == "Thinking…", "busy notice")
        check(root.inputBar.sendButton.title == "…", "busy send title")
        check(root.inputBar.sendButton.isEnabled, "busy send enabled (queue has room)")

        // 4. Ручная запись + stealth-индикатор.
        apply(
            name: "recording",
            mic: MicState(mode: .recording, phase: .speech, level: 0.9, since: 5000),
            stealth: StealthStatus(clickThrough: true, opacity: 0.5, message: ""),
            input: InputBarState(text: "resume notes", isRecording: true),
            now: 8000
        )
        check(root.header.displayedLabel == "Recording · hearing sound", "recording label")
        check(root.header.displayedTime == "0:03", "recording time")
        check(root.header.displayedStealth == "🖱✕ 50%", "stealth text")

        // 5. Очередь заполнена: «Not queued…» и Send выключена.
        apply(
            name: "queue-full",
            mic: MicState(),
            notice: "Not queued — three questions are already waiting",
            noticeBusy: true,
            input: InputBarState(text: "another", isBusy: true, queued: 3)
        )
        check(root.inputBar.sendButton.isEnabled == false, "queue full send disabled")
        check(root.header.displayedLabel == "Not listening", "queue full label")
        check(root.header.displayedSub.hasPrefix("Not queued"), "queue full notice")

        // 6. Минимальный размер окна 240×160: окно не зажимается, панель компактная.
        window.setContentSize(OverlayGeometry.minSize)
        root.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        apply(name: "min", mic: MicState(mode: .live, phase: .idle, level: 0.4, since: 0), input: InputBarState(text: "x"))
        let headerFrame = root.header.convert(root.header.bounds, to: root)
        let liveFrame = root.inputBar.liveButton.convert(root.inputBar.liveButton.bounds, to: root)
        let sendFrame = root.inputBar.sendButton.convert(root.inputBar.sendButton.bounds, to: root)
        print("panel-test: min live=\(testRectString(liveFrame)) send=\(testRectString(sendFrame))")
        check(Int(root.bounds.width) == Int(OverlayGeometry.minSize.width), "min window width")
        check(Int(root.bounds.height) == Int(OverlayGeometry.minSize.height), "min window height")
        check(headerFrame.width == OverlayGeometry.minSize.width, "min header width")
        check(root.inputBar.contextButton.isHidden, "min context hidden")
        check(root.inputBar.questionsButton.isHidden, "min questions hidden")
        check(root.inputBar.screenButton.title == "🖥", "min screen compact")
        check(sendFrame.maxX <= root.bounds.width + 0.5 && sendFrame.minX > liveFrame.maxX, "min send visible")
        check(liveFrame.minX >= 0 && liveFrame.width > 20, "min live visible")
        check(root.header.displayedLabel == "Listening", "min label")

        // 7. Назад к обычной ширине: кнопки возвращаются, боковая панель — 196 px.
        window.setContentSize(size)
        root.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        apply(name: "full", mic: MicState(), input: InputBarState(text: "back"))
        check(root.inputBar.contextButton.isHidden == false, "full context visible")
        check(root.inputBar.screenButton.title == "🖥 Send screen", "full screen title")
        let fullSend = root.inputBar.sendButton.convert(root.inputBar.sendButton.bounds, to: root)
        check(abs(fullSend.maxX - (size.width - 10)) < 1, "full send right edge")

        root.setSidebarVisible(true)
        root.layoutSubtreeIfNeeded()
        let sidebarFrame = root.sidebar.convert(root.sidebar.bounds, to: root)
        let contentFrame = root.content.convert(root.content.bounds, to: root)
        print("panel-test: sidebar=\(testRectString(sidebarFrame)) content=\(testRectString(contentFrame))")
        check(sidebarFrame.width == PanelTheme.sidebarWidth, "sidebar width")
        check(contentFrame.minX == PanelTheme.sidebarWidth, "content shifted by sidebar")
        root.setSidebarVisible(false)

        // 8. Ввод: фокус по хоткею, Enter — отправить, Esc — снять фокус, клик по кнопке.
        var sent = 0
        var screenRequests = 0
        var contextClicks = 0
        root.inputBar.onSend = { sent += 1 }
        root.inputBar.onSendScreen = { screenRequests += 1 }
        root.inputBar.onContext = { contextClicks += 1 }
        window.makeKeyAndOrderFront(nil)
        root.focusInput()
        check(root.inputBar.isFieldFocused, "focus via hotkey")
        root.inputBar.setText("What is TCP?")
        root.updateInput(InputBarState(text: root.inputBar.text))
        check(root.inputBar.sendButton.isEnabled, "send enabled with text")

        let dummyEditor = NSTextView()
        let handledEnter = root.inputBar.control(
            NSTextField(),
            textView: dummyEditor,
            doCommandBy: #selector(NSResponder.insertNewline(_:))
        )
        check(handledEnter, "enter handled")
        check(sent == 1, "enter sends")

        root.focusInput()
        check(root.inputBar.isFieldFocused, "refocus")
        let handledEscape = root.inputBar.control(
            NSTextField(),
            textView: dummyEditor,
            doCommandBy: #selector(NSResponder.cancelOperation(_:))
        )
        check(handledEscape, "escape handled")
        check(!root.inputBar.isFieldFocused, "escape unfocuses")

        root.inputBar.sendButton.performClick(nil)
        check(sent == 2, "send button click")
        root.inputBar.screenButton.performClick(nil)
        check(screenRequests == 1, "send screen click")
        root.inputBar.contextButton.performClick(nil)
        check(contextClicks == 1, "context click")

        let unhandled = root.inputBar.control(
            NSTextField(),
            textView: dummyEditor,
            doCommandBy: #selector(NSResponder.moveUp(_:))
        )
        check(!unhandled, "other keys pass through")

        window.orderOut(nil)

        // 9. Окно-оверлей: системные кнопки. Красная прячет панель, зелёная —
        //    zoom, жёлтая скрыта (приложению без Dock-иконки сворачиваться некуда).
        let panel = OverlayPanel()
        let panelRoot = PanelRootView(frame: NSRect(origin: .zero, size: size))
        panelRoot.autoresizingMask = [.width, .height]
        panel.contentView = panelRoot
        panel.setFrameOrigin(NSPoint(x: 80, y: 80))
        panel.show()
        panelRoot.layoutSubtreeIfNeeded()
        check(panel.styleMask.contains(.titled), "panel titled")
        check(panel.titleVisibility == .hidden, "panel title hidden")
        let closeButton = panel.standardWindowButton(.closeButton)
        let miniButton = panel.standardWindowButton(.miniaturizeButton)
        let zoomButton = panel.standardWindowButton(.zoomButton)
        check(closeButton != nil, "panel close button")
        check(miniButton?.isHidden == true, "panel miniaturize hidden")
        check(zoomButton != nil, "panel zoom button")
        check(panel.isVisible, "panel visible before close")
        print("panel-test: buttons right edge=\(testRectString(zoomButton?.convert(zoomButton?.bounds ?? .zero, to: nil) ?? .zero))")
        if let zoomButton {
            let before = panel.frame
            zoomButton.performClick(nil)
            check(panel.frame != before, "panel zoom changes frame")
        }
        closeButton?.performClick(nil)
        check(!panel.isVisible, "panel hidden after close button")
        panel.orderOut(nil)

        return checks.finish()
    }

    // MARK: - Вспомогательное

    private static func dump(_ root: PanelRootView, _ name: String) {
        let size = root.bounds.size
        let header = root.header.convert(root.header.bounds, to: root)
        let content = root.content.convert(root.content.bounds, to: root)
        let bar = root.inputBar.convert(root.inputBar.bounds, to: root)
        print(
            "panel-test: \(name) root=\(Int(size.width))x\(Int(size.height))"
                + " header=\(testRectString(header)) content=\(testRectString(content)) inputBar=\(testRectString(bar))"
        )
        print(
            "panel-test:   label=\"\(root.header.displayedLabel)\""
                + " sub=\"\(root.header.displayedSub)\""
                + " time=\"\(root.header.displayedTime)\""
                + " stealth=\"\(root.header.displayedStealth)\""
                + " send=\"\(root.inputBar.sendButton.title)\" enabled=\(root.inputBar.sendButton.isEnabled)"
                + " liveBtn=\"\(root.inputBar.liveButton.title)\""
        )
    }

    private static func testRectString(_ rect: NSRect) -> String {
        let x = Int(rect.origin.x.rounded())
        let y = Int(rect.origin.y.rounded())
        let width = Int(rect.size.width.rounded())
        let height = Int(rect.size.height.rounded())
        return "\(x),\(y),\(width)x\(height)"
    }

    private static func writeTestPNG(_ view: NSView, base: String, name: String) -> URL? {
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

    private static func value(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    private static func parseSize(_ arguments: [String]) -> CGSize? {
        guard let raw = testArgument("--size", in: arguments) else { return nil }
        let parts = raw.lowercased().split(separator: "x")
        guard parts.count == 2, let width = Double(parts[0]), let height = Double(parts[1]) else { return nil }
        return CGSize(width: width, height: height)
    }
}
