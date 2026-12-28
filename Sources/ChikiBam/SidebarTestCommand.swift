import AppKit
import ChikiBamCore

/// Служебный режим шага 25: список чатов (`ChatsSidebar`) без запуска приложения.
/// `ChikiBam --sidebar-test [--png /tmp/sidebar]`
@MainActor
enum SidebarTestCommand {
    /// Монотонные часы для сортировки по `updatedAt` (каждый вызов +1000 мс).
    private final class Clock: @unchecked Sendable {
        private var value: Double = 1000
        func next() -> Double {
            value += 1000
            return value
        }
    }

    static func runIfRequested(_ arguments: [String]) async -> Int32? {
        guard arguments.contains("--sidebar-test") else { return nil }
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
            .appendingPathComponent("chiki-sidebar-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let clock = Clock()
        let controller = ChatsController(
            store: ChatsStore(fileURL: dir.appendingPathComponent("chats.json"), contextLimit: { 16000 }),
            configuration: .init(saveDebounce: .milliseconds(30), now: { clock.next() })
        )

        let sidebar = root.sidebar
        var failures = 0

        func check(_ condition: Bool, _ message: String) {
            if !condition {
                failures += 1
                print("sidebar-test: FAIL \(message)")
            }
        }

        func sync() {
            root.sidebar.update(chats: controller.chats, activeID: controller.activeID)
        }

        func refresh() {
            root.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }

        // Та же проводка, что в AppDelegate (только на ChatsController).
        controller.onEvent = { event in
            switch event {
            case .changed:
                sync()
            case .sidebarChanged(let open):
                root.setSidebarVisible(open)
            case .saveFailed:
                break
            }
            refresh()
        }
        sidebar.onHide = { controller.setSidebarOpen(false) }
        sidebar.onNew = { _ = controller.newChat() }
        sidebar.onSelect = { id in _ = controller.select(id: id) }
        sidebar.onRename = { id, title in _ = controller.rename(id: id, title: title) }
        sidebar.onDelete = { id in _ = controller.delete(id: id) }
        root.header.chatsButton.onClick = { controller.setSidebarOpen(true) }

        func snapshot(_ name: String) {
            guard let pngBase else { return }
            if let file = writePNG(root, base: pngBase, name: name) {
                print("sidebar-test: png \(file.path)")
            } else {
                print("sidebar-test: FAIL png \(name)")
                failures += 1
            }
        }

        func listRect() -> String {
            let rect = sidebar.scrollView.convert(sidebar.scrollView.bounds, to: root)
            return "\(Int(rect.minX.rounded())),\(Int(rect.minY.rounded()))"
                + ",\(Int(rect.width.rounded()))x\(Int(rect.height.rounded()))"
        }

        // 1. Стартовое состояние: один пустой чат, сайдбар открыт (196 px).
        controller.load()
        root.setSidebarVisible(controller.isSidebarOpen)
        sync()
        refresh()

        print(
            "sidebar-test: open sidebar=\(Int(sidebar.frame.width))x\(Int(sidebar.frame.height))"
                + " workspaceX=\(Int(root.workspace.frame.minX))"
                + " list=\(listRect())"
                + " rows=\(sidebar.displayedRows.count)"
                + " chatsBtn=\(root.header.chatsButton.isHidden ? "hidden" : "shown")"
                + " hideBtn=\(Int(sidebar.hideButton.frame.width))x\(Int(sidebar.hideButton.frame.height))"
                + " newBtn=\(Int(sidebar.newChatButton.frame.width))x\(Int(sidebar.newChatButton.frame.height))"
        )
        check(sidebar.frame.width == PanelTheme.sidebarWidth, "sidebar width 196")
        check(root.workspace.frame.minX == PanelTheme.sidebarWidth, "workspace shifted by 196")
        check(root.header.chatsButton.isHidden, "chats button hidden while sidebar open")
        check(!sidebar.isHidden, "sidebar visible")
        check(sidebar.displayedRows.count == 1, "one blank chat at start")
        check(sidebar.displayedRows.first?.title == "New chat", "blank chat title")
        check(sidebar.displayedRows.first?.isActive == true, "blank chat active")
        check(ChatListCanvas.rowHeight == 34, "row height 34")
        check(ChatListCanvas.listPadTop == 4, "list pad top 4")
        check(sidebar.newChatButton.frame.height == 34, "new chat button height 34")
        snapshot("open")

        // 2. Сообщение в чате: заголовок из первого вопроса, новый чат сверху.
        controller.append(ChatAppend(kind: .user, text: "What is TCP?"))
        let firstID = controller.activeID
        check(controller.activeChat.title == "What is TCP?", "title from first question")
        check(controller.newChat() != nil, "new chat created")
        controller.append(ChatAppend(kind: .user, text: "Second question"))
        let secondID = controller.activeID
        refresh()

        var rows = sidebar.displayedRows
        print("sidebar-test: two chats rows=\(rows.map { "\($0.title)|\($0.isActive ? "active" : "-")|\($0.mode)" })")
        check(rows.count == 2, "two chats in list")
        check(rows.map(\.id) == [secondID, firstID], "newest first")
        check(rows[0].isActive && !rows[1].isActive, "active chat is the newest")
        check(rows[1].title == "What is TCP?", "first chat title kept")
        check(sidebar.canvas.rows.count == 2, "canvas rows updated")
        check(sidebar.canvas.bounds.height >= ChatListCanvas.contentHeight(rowCount: 2), "canvas fits rows")

        // 3. Клик по строке → выбор чата (через ChatsController).
        sidebar.canvas.onOpen?(firstID)
        refresh()
        rows = sidebar.displayedRows
        check(controller.activeID == firstID, "select via row click")
        check(rows.first(where: { $0.isActive })?.id == firstID, "active row moved")
        check(rows.map(\.id) == [secondID, firstID], "order unchanged after select")
        snapshot("selected")

        // 4. Переименование: ✎ → поле ввода → Enter.
        sidebar.canvas.onRenameRequest?(firstID)
        refresh()
        check(sidebar.pendingState.pendingRename == firstID, "rename mode pending")
        check(sidebar.displayedRows.first(where: { $0.id == firstID })?.mode == .rename, "row in rename mode")
        check(!sidebar.renameField.isHidden, "rename field visible")
        check(sidebar.renameField.stringValue == "What is TCP?", "rename field prefilled")
        snapshot("rename")
        sidebar.renameField.stringValue = "  TCP   basics "
        let enterHandled = sidebar.control(
            sidebar.renameField,
            textView: NSTextView(),
            doCommandBy: #selector(NSResponder.insertNewline(_:))
        )
        refresh()
        check(enterHandled, "Enter handled by rename field")
        check(controller.chat(id: firstID)?.title == "TCP basics", "rename trimmed/collapsed")
        check(sidebar.renameField.isHidden, "rename field hidden after Enter")
        check(sidebar.pendingState.pendingRename == nil, "rename mode cleared")
        check(sidebar.displayedRows.first(where: { $0.id == firstID })?.title == "TCP basics", "row shows new title")

        // 4b. Esc — отмена без сохранения.
        sidebar.canvas.onRenameRequest?(firstID)
        sidebar.renameField.stringValue = "Should not be saved"
        _ = sidebar.control(
            sidebar.renameField,
            textView: NSTextView(),
            doCommandBy: #selector(NSResponder.cancelOperation(_:))
        )
        refresh()
        check(controller.chat(id: firstID)?.title == "TCP basics", "Esc cancels rename")
        check(sidebar.renameField.isHidden, "rename field hidden after Esc")
        check(sidebar.pendingState.pendingRename == nil, "no pending rename after Esc")

        // 4c. Потеря фокуса — сохранение.
        sidebar.canvas.onRenameRequest?(firstID)
        sidebar.renameField.stringValue = "Blurred title"
        sidebar.controlTextDidEndEditing(Notification(
            name: NSControl.textDidEndEditingNotification,
            object: sidebar.renameField
        ))
        refresh()
        check(controller.chat(id: firstID)?.title == "Blurred title", "blur saves rename")

        // 4d. Пустое имя — игнорируется.
        sidebar.canvas.onRenameRequest?(firstID)
        sidebar.renameField.stringValue = "   "
        _ = sidebar.control(
            sidebar.renameField,
            textView: NSTextView(),
            doCommandBy: #selector(NSResponder.insertNewline(_:))
        )
        refresh()
        check(controller.chat(id: firstID)?.title == "Blurred title", "empty rename ignored")

        // 5. Удаление: × → строка подтверждения → Cancel / Delete.
        sidebar.canvas.onDeleteRequest?(secondID)
        refresh()
        check(sidebar.pendingState.pendingDelete == secondID, "delete pending")
        check(sidebar.displayedRows.first(where: { $0.id == secondID })?.mode == .confirmDelete, "row in confirm mode")
        snapshot("confirm")
        sidebar.canvas.onCancelDelete?()
        refresh()
        check(sidebar.pendingState.pendingDelete == nil, "cancel clears pending delete")
        check(controller.chat(id: secondID) != nil, "cancel keeps chat")
        check(sidebar.displayedRows.first(where: { $0.id == secondID })?.mode == .normal, "row back to normal")

        sidebar.canvas.onDeleteRequest?(secondID)
        sidebar.canvas.onConfirmDelete?(secondID)
        refresh()
        rows = sidebar.displayedRows
        print("sidebar-test: after delete rows=\(rows.map { "\($0.title)|\($0.isActive ? "active" : "-")" })")
        check(controller.chat(id: secondID) == nil, "chat deleted")
        check(rows.count == 1, "one chat left")
        check(rows[0].id == firstID && rows[0].isActive, "remaining chat active")

        // 6. Удаление последнего чата → создаётся пустой «New chat».
        sidebar.canvas.onDeleteRequest?(firstID)
        sidebar.canvas.onConfirmDelete?(firstID)
        refresh()
        rows = sidebar.displayedRows
        check(rows.count == 1, "blank chat recreated after deleting last")
        check(rows[0].title == "New chat", "recreated chat is blank")
        check(rows[0].isActive, "recreated chat active")

        // 7. «+ New chat»: из пустого чата не создаёт, из занятого — создаёт.
        sidebar.newChatButton.performClick(nil)
        refresh()
        check(sidebar.displayedRows.count == 1, "new chat ignored while active is blank")
        controller.append(ChatAppend(kind: .user, text: "Make me busy"))
        refresh()
        sidebar.newChatButton.performClick(nil)
        refresh()
        rows = sidebar.displayedRows
        print("sidebar-test: after new rows=\(rows.map { "\($0.title)|\($0.isActive ? "active" : "-")" })")
        check(rows.count == 2, "new chat button creates chat")
        check(rows[0].title == "New chat" && rows[0].isActive, "new blank chat first and active")

        // 8. Сворачивание: кнопка в сайдбаре → панель исчезает, в шапке появляется кнопка.
        sidebar.hideButton.performClick(nil)
        refresh()
        print(
            "sidebar-test: collapsed sidebar=\(Int(sidebar.frame.width))"
                + " hidden=\(sidebar.isHidden)"
                + " workspaceX=\(Int(root.workspace.frame.minX))"
                + " chatsBtn=\(root.header.chatsButton.isHidden ? "hidden" : "shown")"
        )
        check(controller.isSidebarOpen == false, "sidebar state closed")
        check(sidebar.isHidden, "sidebar hidden")
        check(sidebar.frame.width == 0, "sidebar width 0")
        check(root.workspace.frame.minX == 0, "workspace takes full width")
        check(root.workspace.frame.width == root.bounds.width, "workspace full width")
        check(!root.header.chatsButton.isHidden, "chats button visible in header")
        snapshot("collapsed")

        // 9. Разворачивание кнопкой в шапке.
        root.header.chatsButton.performClick(nil)
        refresh()
        check(controller.isSidebarOpen, "sidebar state open again")
        check(sidebar.frame.width == PanelTheme.sidebarWidth, "sidebar width restored")
        check(root.workspace.frame.minX == PanelTheme.sidebarWidth, "workspace shifted again")
        check(root.header.chatsButton.isHidden, "chats button hidden again")
        check(sidebar.displayedRows.count == 2, "rows kept after reopen")

        // 10. Геометрия строки: первая строка начинается с отступа 8/4, высота 34.
        let firstRow = sidebar.canvas.rowRect(0)
        check(firstRow.minX == 8 && firstRow.minY == 4, "row origin 8,4")
        check(firstRow.height == 34, "row height 34")
        check(firstRow.width == sidebar.canvas.bounds.width - 16, "row inset 8 both sides")

        // 11. Данные переживают перезапуск: chats.json записан.
        controller.flush()
        let reloaded = ChatsController(store: ChatsStore(
            fileURL: dir.appendingPathComponent("chats.json"),
            contextLimit: { 16000 }
        ))
        reloaded.load()
        let restored = ChatsSidebar.rows(chats: reloaded.chats, activeID: reloaded.activeID)
        print("sidebar-test: reloaded rows=\(restored.map(\.title))")
        check(restored.count == 2, "chats persisted")
        check(restored.contains(where: { $0.title == "New chat" }), "blank chat persisted")
        check(restored.contains(where: { $0.title == "Make me busy" }), "named chat persisted")
        check(reloaded.isSidebarOpen, "sidebar open flag default after restart")

        window.orderOut(nil)
        print("sidebar-test: failures=\(failures)")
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
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else {
            return nil
        }
        return arguments[index + 1]
    }
}
