import AppKit
import ChikiBamCore

/// Служебный режим шага 27: подсказка на пустом экране, окна контекста и
/// вопросов, тост — без запуска приложения.
/// `ChikiBam --sheet-test [--png /tmp/sheet]`
@MainActor
enum SheetTestCommand {
    static func runIfRequested(_ arguments: [String]) async -> Int32? {
        guard arguments.contains("--sheet-test") else { return nil }
        let pngBase = value(after: "--png", in: arguments)

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let size = NSSize(width: 780, height: 460)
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

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("chiki-sheet-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let controller = ChatsController(
            store: ChatsStore(fileURL: dir.appendingPathComponent("chats.json"), contextLimit: { 16000 }),
            configuration: .init(saveDebounce: .milliseconds(30), now: { 1000 })
        )
        controller.load()

        let context = root.contextSheet
        let questions = root.questionsSheet
        var failures = 0

        func check(_ condition: Bool, _ message: String) {
            if !condition {
                failures += 1
                print("sheet-test: FAIL \(message)")
            }
        }

        func refresh() {
            root.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }

        func snapshot(_ name: String) {
            guard let pngBase else { return }
            if let file = writePNG(root, base: pngBase, name: name) {
                print("sheet-test: png \(file.path)")
            } else {
                print("sheet-test: FAIL png \(name)")
                failures += 1
            }
        }

        func rectString(_ view: NSView, in ancestor: NSView) -> String {
            let rect = view.convert(view.bounds, to: ancestor)
            return "\(Int(rect.minX.rounded())),\(Int(rect.minY.rounded()))"
                + ",\(Int(rect.width.rounded()))x\(Int(rect.height.rounded()))"
        }

        // 1. Подсказка на пустом экране.
        var model = TranscriptModel()
        root.updateConversation(model)
        refresh()
        print(
            "sheet-test: hint visible=\(root.conversation.isHintVisible)"
                + " title=\"\(root.conversation.hintView.displayedTitle)\""
                + " rows=\(root.conversation.hintView.displayedRows.count)"
                + " frame=\(rectString(root.conversation.hintView, in: root))"
        )
        check(root.conversation.isHintVisible, "hint visible on empty chat")
        check(root.conversation.hintView.displayedTitle == "Ready when you are", "hint title")
        check(root.conversation.hintView.displayedRows.count == 7, "hint has 7 rows")
        check(
            root.conversation.hintView.displayedRows.first?.keys == ["⌃⌥⌘L"],
            "hint shows our Live hotkey"
        )
        check(
            root.conversation.hintView.displayedRows.first?.text
                == "Live listen to the interviewer, then answer",
            "hint Live description"
        )
        check(!root.conversation.hintView.isHidden, "hint view not hidden")
        check(root.conversation.renderedText.isEmpty, "empty transcript")
        snapshot("hint")

        // 2. Появилось сообщение — подсказка уходит.
        model.ask("What is TCP?")
        model.answerStarted(id: 1, question: "What is TCP?")
        model.delta(id: 1, text: "TCP is a transport protocol.")
        model.completed(id: 1)
        root.updateConversation(model)
        refresh()
        check(!root.conversation.isHintVisible, "hint hidden once messages exist")
        check(root.conversation.renderedText.contains("What is TCP?"), "conversation rendered")

        // 3. Окно контекста: заголовок, текст, лимит и счётчик.
        var contextSaved: String?
        var contextCancelled = 0
        context.onCancel = {
            contextCancelled += 1
            root.setContextSheetVisible(false)
            refresh()
        }
        context.onSave = { text in
            contextSaved = text
            controller.setContext(text, limit: 16000, for: controller.activeID)
            root.setContextSheetVisible(false)
            refresh()
        }

        let chatID = controller.activeID
        controller.rename(id: chatID, title: "What is TCP?")
        let chat = controller.chat(id: chatID)!
        context.open(
            title: ContextSheet.title(chatTitle: chat.title),
            text: chat.context,
            limit: 16000
        )
        root.setContextSheetVisible(true)
        refresh()
        print(
            "sheet-test: context window=\(rectString(context, in: root))"
                + " card=\(rectString(context.card, in: root))"
                + " title=\"\(context.displayedTitle)\""
                + " counter=\(context.displayedCounter)"
                + " pane=\(context.pane.rawValue)"
        )
        check(context.displayedTitle == "What is TCP?", "context title from chat")
        check(context.displayedCounter == "0 / 16,000", "empty counter")
        check(context.displayedLimit == 16000, "limit from settings")
        check(context.frame.size == root.bounds.size, "context sheet covers panel")
        let cardFrame = rectString(context.card, in: context)
        check(cardFrame == "63,46,655x368", "card 84% x 80% centered (got \(cardFrame))")
        check(context.pane == .write, "opens on Write")
        check(!context.editorScroll.isHidden, "editor visible on Write")
        check(context.previewScroll.isHidden, "preview hidden on Write")
        check(window.firstResponder === context.editor, "editor focused")

        // Ввод текста → счётчик и счётчик длинного контекста.
        let typed = "role: iOS dev\nstack: Swift, UIKit"
        context.setText(typed)
        refresh()
        check(context.displayedCounter == "\(typed.utf16.count) / 16,000", "counter counts typed text")
        check(!context.isCounterLong, "short context not highlighted")
        context.setText(String(repeating: "a", count: 4001))
        refresh()
        check(context.displayedCounter == "4,001 / 16,000", "counter counts long text")
        check(context.isCounterLong, "long context highlighted")

        // Лимит из настроек (500): текст обрезается, вставка сверх лимита отклоняется
        // (эквивалент maxlength у textarea).
        context.open(title: "Small", text: String(repeating: "c", count: 700), limit: 500)
        refresh()
        check(context.text.utf16.count == 500, "text clamped to limit")
        check(context.displayedCounter == "500 / 500", "counter at limit")
        let atLimit = context.text.utf16.count
        check(
            !context.textView(
                context.editor,
                shouldChangeTextIn: NSRange(location: atLimit, length: 0),
                replacementString: "xx"
            ),
            "insert past limit rejected"
        )
        check(
            context.textView(
                context.editor,
                shouldChangeTextIn: NSRange(location: 0, length: 2),
                replacementString: "c"
            ),
            "replacement inside selection allowed"
        )

        // 4. Tab / Shift-Tab по выделению.
        context.open(title: "Indent", text: "one\ntwo", limit: 16000)
        refresh()
        context.editor.setSelectedRange(NSRange(location: 0, length: 7))
        _ = context.textView(context.editor, doCommandBy: #selector(NSResponder.insertTab(_:)))
        check(context.text == "  one\n  two", "Tab indents lines")
        context.editor.setSelectedRange(NSRange(location: 0, length: context.text.utf16.count))
        _ = context.textView(context.editor, doCommandBy: #selector(NSResponder.insertBacktab(_:)))
        check(context.text == "one\ntwo", "Shift-Tab unindents lines")

        // 5. Write → Preview (через Markdown-рендер).
        context.open(title: "Preview", text: "", limit: 16000)
        refresh()
        context.previewButton.performClick(nil)
        refresh()
        check(context.pane == .preview, "Preview tab selected")
        check(context.editorScroll.isHidden, "editor hidden in Preview")
        check(!context.previewScroll.isHidden, "preview visible in Preview")
        check(context.displayedPreview == "Nothing to preview.", "empty preview text")

        let markdown = """
        **Role**: iOS engineer

        - Swift, UIKit
        - `URLSession`

        ```swift
        let x = 1
        ```
        """
        context.showPane(.write)
        context.setText(markdown)
        context.showPane(.preview)
        refresh()
        print(
            "sheet-test: preview text=\(context.displayedPreview.replacingOccurrences(of: "\n", with: " | ").prefix(90))"
        )
        check(context.displayedPreview.contains("Role"), "preview renders bold text")
        check(context.displayedPreview.contains("Swift, UIKit"), "preview renders list")
        check(context.displayedPreview.contains("let x = 1"), "preview renders code")
        check(!context.displayedPreview.contains("```"), "code fences not shown in preview")
        snapshot("context-preview")

        // 6. Write-вид и Save.
        context.showPane(.write)
        context.setText("  role: iOS dev\n\nstack: Swift  ")
        refresh()
        snapshot("context-write")
        context.saveButton.performClick(nil)
        check(contextSaved == "role: iOS dev\n\nstack: Swift", "Save trims text")
        check(controller.chat(id: chatID)?.context == "role: iOS dev\n\nstack: Swift", "context saved to chat")
        check(!root.isContextSheetVisible, "sheet closed after Save")

        // 7. Отмена: кнопка Cancel, крестик, Esc, клик по затемнению.
        context.open(title: "Cancel", text: "abc", limit: 16000)
        root.setContextSheetVisible(true)
        refresh()
        context.cancelButton.performClick(nil)
        check(contextCancelled == 1, "Cancel button closes")
        check(!root.isContextSheetVisible, "sheet hidden after Cancel")

        root.setContextSheetVisible(true)
        context.closeButton.performClick(nil)
        check(contextCancelled == 2, "× closes")

        root.setContextSheetVisible(true)
        context.cancelOperation(nil)
        check(contextCancelled == 3, "Esc closes")

        // Клик мимо карточки (в левый верхний угол затемнения).
        if let escapeEvent = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: context.convert(NSPoint(x: 4, y: 4), to: nil),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        ) {
            context.mouseDown(with: escapeEvent)
        }
        check(contextCancelled == 4, "click on backdrop closes")
        root.setContextSheetVisible(false)
        refresh()

        // 8. Окно вопросов: список из interviewerQuestions, Copy, пустое состояние.
        let chatWithQuestions = Chat(
            id: chatID,
            title: "What is TCP?",
            updatedAt: 1,
            messages: [
                ChatMessage(kind: .user, text: "What is TCP?"),
                ChatMessage(kind: .bot, text: "A transport protocol."),
                ChatMessage(kind: .user, text: "Walk me through a time you disagreed"),
            ],
            turns: [ChatTurn(role: "interviewer", text: "Tell me about SQL indexes")]
        )
        let list = QuestionsSheet.items(messages: chatWithQuestions.messages, turns: chatWithQuestions.turns)
        var copied: [String] = []
        var closed = 0
        questions.onCopy = { list in
            copied = list
            root.showToast(QuestionsSheet.copyNotice(count: list.count))
            refresh()
        }
        questions.onClose = {
            closed += 1
            root.setQuestionsSheetVisible(false)
            refresh()
        }
        questions.open(questions: list)
        root.setQuestionsSheetVisible(true)
        refresh()
        print(
            "sheet-test: questions title=\"\(questions.displayedTitle)\""
                + " list=\(questions.displayedList.replacingOccurrences(of: "\n", with: " | "))"
                + " copyEnabled=\(questions.isCopyEnabled)"
                + " card=\(rectString(questions.card, in: questions))"
        )
        check(questions.displayedTitle == "Interviewer questions (3)", "title with count")
        check(questions.displayedQuestions == [
            "What is TCP?",
            "Walk me through a time you disagreed",
            "Tell me about SQL indexes",
        ], "questions from messages + memory")
        check(questions.displayedList.hasPrefix("1.\tWhat is TCP?"), "numbered list rendered")
        check(questions.displayedList.contains("3.\tTell me about SQL indexes"), "memory question listed")
        check(questions.isCopyEnabled, "Copy enabled with questions")
        check(!questions.isEmptyMessageVisible, "empty message hidden")
        check(questions.frame.size == root.bounds.size, "questions sheet covers panel")
        snapshot("questions")

        questions.copyButton.performClick(nil)
        check(copied == list, "Copy hands list to clipboard handler")
        check(QuestionsSheet.copyText(copied) == "1. What is TCP?\n2. Walk me through a time you disagreed\n3. Tell me about SQL indexes", "plain copy text")
        check(root.toast.displayedText == "Copied 3 questions", "toast text")
        check(root.toast.isShowing, "toast shown")
        check(!root.toast.isHidden, "toast visible")
        refresh()
        snapshot("questions-toast")

        // Пустое состояние.
        questions.open(questions: [])
        refresh()
        check(questions.displayedTitle == "Interviewer questions", "title without count")
        check(questions.isEmptyMessageVisible, "empty message visible")
        check(!questions.isCopyEnabled, "Copy disabled when empty")
        check(questions.displayedList.isEmpty, "no list text when empty")
        check(questions.displayedQuestions.isEmpty, "no questions")
        questions.copyButton.performClick(nil)
        check(copied == list, "disabled Copy does nothing")
        snapshot("questions-empty")

        questions.closeButton.performClick(nil)
        check(closed == 1, "× closes questions")
        check(!root.isQuestionsSheetVisible, "questions sheet hidden")
        root.setQuestionsSheetVisible(true)
        questions.cancelOperation(nil)
        check(closed == 2, "Esc closes questions")
        root.setQuestionsSheetVisible(false)

        // 9. Тост: показ, скрытие и автогашение.
        root.showToast("Copied")
        check(root.toast.displayedText == "Copied", "toast shows text")
        check(root.toast.isShowing, "toast is showing")
        refresh()
        let toastFrame = rectString(root.toast, in: root)
        print("sheet-test: toast frame=\(toastFrame) text=\"\(root.toast.displayedText)\"")
        check(toastFrame.hasPrefix("3"), "toast centred near bottom")
        root.toast.hide()
        check(!root.toast.isShowing, "toast hides")
        check(root.toast.isHidden, "toast view hidden")

        root.toast.show("Auto hide", duration: 0.06)
        check(root.toast.isShowing, "toast restarted")
        try? await Task.sleep(for: .milliseconds(250))
        check(!root.toast.isShowing, "toast auto-hides")
        check(root.toast.isHidden, "toast hidden after timeout")

        // 10. Тема: окна и подсказка перекрашиваются.
        PanelTheme.apply(theme: .light, fontSize: 16)
        root.applyTheme()
        root.updateConversation(TranscriptModel())
        refresh()
        let lightCard = context.card.layer?.backgroundColor.flatMap { NSColor(cgColor: $0) }
        print("sheet-test: light card bg=\(colorString(lightCard))")
        check(colorString(lightCard) == "255,255,255@96", "context card uses light background")
        check(root.conversation.isHintVisible, "hint back on empty transcript")
        snapshot("hint-light")
        PanelTheme.apply(theme: .dark, fontSize: 16)
        root.applyTheme()
        refresh()

        window.orderOut(nil)
        print("sheet-test: failures=\(failures)")
        return failures == 0 ? 0 : 1
    }

    private static func colorString(_ color: NSColor?) -> String {
        guard let color = color?.usingColorSpace(.sRGB) else { return "nil" }
        let r = Int((color.redComponent * 255).rounded())
        let g = Int((color.greenComponent * 255).rounded())
        let b = Int((color.blueComponent * 255).rounded())
        let a = Int((color.alphaComponent * 100).rounded())
        return "\(r),\(g),\(b)@\(a)"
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
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else {
            return nil
        }
        return arguments[index + 1]
    }
}
