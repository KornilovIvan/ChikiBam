import AppKit
import ChikiBamCore

/// Служебный режим шага 23: лента транскрипта на TextKit 2 без запуска приложения.
/// `ChikiBam --conversation-test [--png /tmp/conv]`
@MainActor
enum ConversationTestCommand {
    static func runIfRequested(_ arguments: [String]) async -> Int32? {
        guard arguments.contains("--conversation-test") else { return nil }
        let pngBase = value(after: "--png", in: arguments)

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let size = OverlayGeometry.defaultSize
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

        let conversation = root.conversation
        var failures = 0

        func check(_ condition: Bool, _ message: String) {
            if !condition {
                failures += 1
                print("conversation-test: FAIL \(message)")
            }
        }

        var model = TranscriptModel()

        func push(_ name: String, png: Bool = false) {
            root.updateConversation(model)
            root.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            let storageLength = conversation.textView.textStorage?.length ?? -1
            let ranges = conversation.renderedRanges.map { "\($0.location)+\($0.length)" }.joined(separator: " ")
            let offset = conversation.scrollView.contentView.bounds.origin.y
            print(
                "conversation-test: \(name) blocks=\(conversation.renderedBlockCount)"
                    + " len=\(storageLength) offsetY=\(Int(offset.rounded()))"
                    + " stuck=\(conversation.isStuckToBottom) ranges=[\(ranges)]"
            )
            if png, let pngBase {
                if let file = writePNG(root, base: pngBase, name: name) {
                    print("conversation-test: png \(file.path)")
                } else {
                    print("conversation-test: FAIL png \(name)")
                    failures += 1
                }
            }
        }

        // 1. Пустая лента.
        push("empty")
        check(conversation.renderedBlockCount == 0, "empty blocks")
        check((conversation.textView.textStorage?.length ?? -1) == 0, "empty length")

        // 2. Вопрос и начало ответа (точки-заглушка «…»).
        model.ask("What is TCP?")
        push("ask")
        check(conversation.renderedText.contains("Q: What is TCP?"), "ask text")
        let firstRange = conversation.renderedRanges.first

        model.answerStarted(id: 1, question: "What is TCP?")
        push("started")
        check(conversation.renderedBlockCount == 2, "started blocks")
        check(conversation.renderedText.contains("A:  …"), "started placeholder")

        // 3. Стрим: меняется только последний блок, первый не сдвигается.
        model.delta(id: 1, text: "TCP is a protocol.")
        push("delta1", png: true)
        check(conversation.renderedText.contains("TCP is a protocol."), "delta1 text")
        check(conversation.renderedRanges.first == firstRange, "delta1 first range stable")

        model.delta(id: 1, text: "\n\nIt guarantees ordered delivery.")
        push("delta2")
        check(conversation.renderedRanges.first == firstRange, "delta2 first range stable")
        check(conversation.renderedBlockCount == 2, "delta2 blocks")

        // 4. Частичный маркер `<<<SOLUT` не показывается.
        model.delta(id: 1, text: "\n<<<SOLUT")
        push("partial-mark")
        check(!conversation.renderedText.contains("<<<"), "partial mark hidden")
        check(conversation.renderedText.contains("ordered delivery"), "say kept with partial mark")
        check(conversation.renderedRanges.first == firstRange, "partial mark first range stable")

        // 5. Готовый ответ с Markdown: заголовок, жирный, код, список, цитата, секция.
        let rich = """
        **Quick answer**

        TCP is a *connection-oriented* protocol with **ordered** delivery and `retransmission`.

        ### Why it matters

        - Packets are numbered
          - so losses are detected
        - The receiver acknowledges them

        > TCP trades latency for reliability.

        ```swift
        // Отправка по TCP
        let socket = try Socket(host: "example.com", port: 443)
        socket.write("GET / HTTP/1.1")
        ```

        **Answer**
        Use TCP when the order of bytes matters.
        ---
        Done.
        """
        model.completed(id: 1, text: rich)
        push("rich", png: true)
        check(conversation.renderedText.contains("QUICK ANSWER"), "section uppercased")
        check(conversation.renderedText.contains("Why it matters"), "heading")
        check(conversation.renderedText.contains("•"), "bullet marker")
        check(conversation.renderedText.contains("let socket"), "code block")
        check(conversation.renderedText.contains("Copy"), "copy chip")
        check(conversation.isStuckToBottom, "stuck after long answer")

        // Верх ответа (заголовок/секция) — для визуальной сверки.
        conversation.scrollView.contentView.scroll(to: .zero)
        conversation.scrollView.reflectScrolledClipView(conversation.scrollView.contentView)
        NotificationCenter.default.post(
            name: NSView.boundsDidChangeNotification,
            object: conversation.scrollView.contentView
        )
        check(!conversation.isStuckToBottom, "scrolled to top → unstuck")
        push("rich-top", png: true)
        conversation.stickToBottom()
        check(conversation.isStuckToBottom, "stickToBottom")
        check(conversation.scrollView.contentView.bounds.origin.y > 100, "stickToBottom scrolls")

        // 6. Ошибка с вопросом для повтора, skipped, held, статус, оборванный ответ.
        model.answerStarted(id: 2, question: "And UDP?")
        model.failed(id: 2, message: "The answer didn't start in time. Try again.", retryable: true)
        model.skip("Walk me through a time you had a conflict.", reason: "No answer needed")
        model.hold("So tell me about")
        model.setStatus("Groq free limit reached — retrying in 12s…")
        model.answerStarted(id: 3, question: "Explain closures")
        model.delta(id: 3, text: "A closure captures variables from its scope")
        model.failed(id: 3, message: "Couldn't finish this answer", retryable: true)
        push("mixed", png: true)
        check(conversation.renderedText.contains("didn't start in time"), "error text")
        check(conversation.renderedText.contains("Couldn't finish this answer"), "retry note")
        check(conversation.renderedText.contains("No answer needed"), "skipped reason")
        check(conversation.renderedText.contains("Waiting for the rest…"), "held note")
        check(conversation.renderedText.contains("retrying in 12s"), "status line")
        check(conversation.renderedText.contains("Answer"), "answer chip")
        check(conversation.renderedText.contains("A closure captures"), "partial failed answer kept")

        // 7. Очистка (⌃⌥⌘K): лента пустеет.
        model.clear()
        push("cleared")
        check(conversation.renderedBlockCount == 0, "cleared blocks")
        check((conversation.textView.textStorage?.length ?? -1) == 0, "cleared length")

        // 8. Загрузка чата (paintChat): вопросы и ответы из messages.
        var restored = TranscriptModel()
        restored.load(chat: Chat(
            id: "c1",
            title: "Restored",
            updatedAt: 1,
            messages: [
                ChatMessage(kind: .user, text: "Old question"),
                ChatMessage(kind: .bot, text: "Old answer"),
                ChatMessage(kind: .error, text: "Old error"),
            ]
        ))
        model = restored
        push("restored")
        check(conversation.renderedText.contains("Q: Old question"), "restored question")
        check(conversation.renderedText.contains("Old answer"), "restored answer")
        check(conversation.renderedText.contains("Old error"), "restored error")

        // 9. Пользователь отмотал вверх — стрим больше не тащит вниз.
        model = TranscriptModel()
        model.ask("Long question") 
        for index in 0..<8 {
            model.answerStarted(id: index + 1, question: "Long question")
            var text = ""
            for line in 0..<12 {
                text += "Line \(line) of the long answer.\n\n"
            }
            model.completed(id: index + 1, text: text)
        }
        push("long")
        check(conversation.scrollView.contentView.bounds.origin.y > 100, "long answer scrolled down")
        check(conversation.isStuckToBottom, "long answer stuck")

        // Имитируем прокрутку пользователем до самого верха.
        conversation.scrollView.contentView.scroll(to: .zero)
        conversation.scrollView.reflectScrolledClipView(conversation.scrollView.contentView)
        NotificationCenter.default.post(
            name: NSView.boundsDidChangeNotification,
            object: conversation.scrollView.contentView
        )
        check(!conversation.isStuckToBottom, "user scrolled up → unstuck")

        model.answerStarted(id: 99, question: "Another")
        model.delta(id: 99, text: "New answer")
        push("scrolled-up")
        check(conversation.scrollView.contentView.bounds.origin.y == 0, "no autoscroll after user scroll")

        window.orderOut(nil)
        print("conversation-test: failures=\(failures)")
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
