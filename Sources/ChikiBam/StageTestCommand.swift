import AppKit
import ChikiBamCore

/// Служебный режим шага 24: вкладки Talk/Solution и панель решения без запуска приложения.
/// `ChikiBam --stage-test [--png /tmp/stage]`
@MainActor
enum StageTestCommand {
    static func runIfRequested(_ arguments: [String]) async -> Int32? {
        guard arguments.contains("--stage-test") else { return nil }
        let pngBase = value(after: "--png", in: arguments)

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let wideSize = OverlayGeometry.defaultSize
        let root = PanelRootView(frame: NSRect(origin: .zero, size: wideSize))
        root.autoresizingMask = [.width, .height]
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: wideSize),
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

        let stage = root.stage
        var failures = 0

        func check(_ condition: Bool, _ message: String) {
            if !condition {
                failures += 1
                print("stage-test: FAIL \(message)")
            }
        }

        func frameInStage(_ view: NSView) -> NSRect {
            view.convert(view.bounds, to: stage)
        }

        func rectString(_ rect: NSRect) -> String {
            let x = Int(rect.origin.x.rounded())
            let y = Int(rect.origin.y.rounded())
            let width = Int(rect.size.width.rounded())
            let height = Int(rect.size.height.rounded())
            return "\(x),\(y),\(width)x\(height)"
        }

        func apply(_ state: SolutionState, name: String, png: Bool = false) {
            root.updateSolution(state)
            root.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            print(
                "stage-test: \(name) stage=\(Int(stage.bounds.width))x\(Int(stage.bounds.height))"
                    + " narrow=\(stage.isNarrow) tab=\(stage.displayedTab.rawValue)"
                    + " tabs=\(stage.isTabsVisible) panelHidden=\(stage.solutionPanel.isHidden)"
                    + " panel=\(rectString(frameInStage(stage.solutionPanel)))"
                    + " talk=\(rectString(frameInStage(stage.conversation)))"
                    + " leftBorder=\(stage.solutionPanel.showsLeftBorder)"
            )
            if png, let pngBase {
                if let file = writePNG(root, base: pngBase, name: name) {
                    print("stage-test: png \(file.path)")
                } else {
                    print("stage-test: FAIL png \(name)")
                    failures += 1
                }
            }
        }

        let solution = """
        ```swift
        func reverse(_ s: String) -> String {
            String(s.reversed())
        }
        ```

        **Answer**
        - `reversed()` returns a lazy sequence, `String(...)` makes it a string.
        - One pass, O(n) time.
        """

        // 1. Решения нет: лента на всю ширину, панели и вкладок не видно.
        var store = SolutionStore()
        var state = store.state(for: "a")
        apply(state, name: "closed")
        check(!stage.isTabsVisible, "closed tabs hidden")
        check(stage.solutionPanel.isHidden, "closed panel hidden")
        check(frameInStage(stage.conversation).width == stage.bounds.width, "closed talk full width")

        // 2. Широкое окно (780): панель решения встаёт рядом — 58 % / 42 %.
        state = store.mutate("a") { $0.show(solution, narrow: stage.isNarrow) }
        apply(state, name: "wide-solution", png: true)
        check(state.isOpen, "wide open")
        check(stage.displayedTab == .talk, "wide tab stays talk")
        check(!stage.isTabsVisible, "wide tabs hidden")
        check(!stage.solutionPanel.isHidden, "wide panel visible")
        check(stage.solutionPanel.showsLeftBorder, "wide left border")
        check(stage.solutionPanel.renderedText.contains("func reverse"), "solution text rendered")
        check(stage.solutionPanel.renderedText.contains("reversed() returns a lazy sequence"), "solution list rendered")
        let talkWide = frameInStage(stage.conversation).width
        let panelWide = frameInStage(stage.solutionPanel).width
        check(abs(talkWide + panelWide - stage.bounds.width) <= 1, "wide widths cover stage")
        check(abs(talkWide / stage.bounds.width - 0.58) < 0.02, "wide talk ~58%")
        check(
            stage.solutionPanel.textView.frame.width == stage.solutionPanel.scrollView.contentSize.width,
            "panel text width follows container"
        )
        check(
            stage.conversation.textView.frame.width == stage.conversation.scrollView.contentSize.width,
            "talk text width follows container"
        )

        // 3. Узкое окно (560): появляются вкладки, показывается только Talk (вкладка сохранена).
        window.setContentSize(NSSize(width: 560, height: 460))
        root.layoutSubtreeIfNeeded()
        apply(state, name: "narrow-talk", png: true)
        check(stage.isNarrow, "narrow detected")
        check(stage.isTabsVisible, "narrow tabs visible")
        check(!stage.conversation.isHidden, "narrow talk visible")
        check(stage.solutionPanel.isHidden, "narrow talk: panel hidden")
        check(frameInStage(stage.conversation).width == stage.bounds.width, "narrow talk full width")
        check(stage.tabsBar.talkButton.title == "Talk", "tab title talk")
        check(stage.tabsBar.solutionButton.title == "Solution", "tab title solution")

        // 4. Переключение на Solution (клик по вкладке): панель на всю ширину.
        stage.tabsBar.solutionButton.performClick(nil)
        check(root.stage.displayedTab == .talk, "no callback wired in CLI → tab unchanged")
        state = store.mutate("a") { $0.select(.solution) }
        apply(state, name: "narrow-solution", png: true)
        check(state.tab == .solution, "narrow tab solution")
        check(stage.conversation.isHidden, "narrow solution: talk hidden")
        check(!stage.solutionPanel.isHidden, "narrow solution: panel visible")
        check(!stage.solutionPanel.showsLeftBorder, "narrow solution: no left border")
        check(frameInStage(stage.solutionPanel).width == stage.bounds.width, "narrow panel full width")

        // 5. Авто-переход: маркер в узком окне открывает вкладку Solution.
        var auto = SolutionState()
        auto.show("```\nnew solution\n```", narrow: stage.isNarrow)
        store.mutate("b") { $0.show("```\nnew solution\n```", narrow: stage.isNarrow) }
        apply(auto, name: "auto-switch")
        check(auto.tab == .solution, "auto switch to solution in narrow")
        check(auto.isOpen, "auto open")

        // 6. «×»: закрыть, вкладка Talk; авто-показ молчит до нового запуска.
        stage.solutionPanel.closeButton.performClick(nil)
        check(stage.displayedTab == .solution, "no close callback in CLI")
        auto.dismiss()
        apply(auto, name: "dismissed")
        check(!auto.isOpen, "dismissed closed")
        check(auto.tab == .talk, "dismissed tab talk")
        check(stage.solutionPanel.isHidden, "dismissed panel hidden")
        check(!stage.isTabsVisible, "dismissed tabs hidden")

        auto.show("code 2", narrow: true)
        apply(auto, name: "dismissed-stream")
        check(!auto.isOpen, "still closed after show without run start")

        auto.allowAutoOpen()
        auto.show("code 3", narrow: true)
        apply(auto, name: "reopened")
        check(auto.isOpen, "reopened after allowAutoOpen")
        check(auto.tab == .solution, "reopened on solution tab")

        // 7. Чип «Solution» на сообщении (только у завершённого ответа с маркером).
        var model = TranscriptModel()
        model.ask("Reverse a string")
        model.answerStarted(id: 1, question: "Reverse a string")
        model.delta(id: 1, text: "Use reversed().\n<<<SOLUTION>>>\nlet s = String(\"abc\".reversed())")
        model.completed(id: 1)
        root.updateConversation(model)
        root.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let text = stage.conversation.renderedText
        check(text.contains("Solution"), "message has Solution chip")
        check(text.contains("Copy"), "message has Copy chip")
        check(!text.contains("<<<"), "solution marker hidden in talk")

        // 8. Вкладки по чатам: у каждого чата своя.
        store.mutate("a2") { $0.show("x", narrow: false) }
        check(store.tab(for: "a") == .solution, "chat a keeps solution tab")
        check(store.tab(for: "a2") == .talk, "chat a2 talk tab")
        check(store.tab(for: "b") == .solution, "chat b auto-switched tab")

        // 9. Назад в широкое окно: обе части видны, вкладки скрыты.
        window.setContentSize(wideSize)
        root.layoutSubtreeIfNeeded()
        state = store.mutate("a") { $0.select(.solution) }
        apply(state, name: "wide-again", png: true)
        check(!stage.isNarrow, "wide again")
        check(!stage.isTabsVisible, "wide tabs hidden again")
        check(!stage.conversation.isHidden, "wide talk visible")
        check(!stage.solutionPanel.isHidden, "wide panel visible")
        check(stage.solutionPanel.showsLeftBorder, "wide left border again")

        window.orderOut(nil)
        print("stage-test: failures=\(failures)")
        return failures == 0 ? 0 : 1
    }

    private static func writePNG(_ view: NSView, base: String, name: String) -> URL? {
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
}
