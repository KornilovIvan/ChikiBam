import AppKit
import ChikiBamCore

/// Кнопка «+  New chat» (эталон: `.chat-new`): прозрачная, слева, hover — surface-3.
@MainActor
final class NewChatButton: NSButton {
    var onClick: (() -> Void)?
    private var hovering = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        target = self
        action = #selector(handleClick)
        title = ""
        setAccessibilityLabel("New chat")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    @objc private func handleClick() {
        onClick?()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        if hovering {
            PanelTheme.surface3.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        }
        let plus = NSAttributedString(string: "+", attributes: [
            .font: PanelTheme.sans(16),
            .foregroundColor: PanelTheme.text2,
        ])
        let label = NSAttributedString(string: "New chat", attributes: [
            .font: PanelTheme.sans(12.5, weight: .semibold),
            .foregroundColor: PanelTheme.text,
        ])
        let plusSize = plus.size()
        let labelSize = label.size()
        let x = bounds.minX + 10
        let centerY = bounds.midY
        plus.draw(at: NSPoint(x: x, y: centerY - plusSize.height / 2))
        label.draw(at: NSPoint(x: x + plusSize.width + 8, y: centerY - labelSize.height / 2))
    }
}

/// Полотно списка чатов внутри скролла (эталон: `#chat-list` + `.chat-row`).
/// Строки рисуются вручную: заголовок, hover-иконки «✎»/«×», строка подтверждения.
@MainActor
final class ChatListCanvas: NSView {
    struct Row: Equatable {
        var id: String
        var title: String
        var isActive: Bool
        var mode: ChatRowMode
    }

    enum Part {
        case none
        case rename
        case delete
    }

    static let rowHeight: CGFloat = 34
    static let rowInset: CGFloat = 8
    static let listPadTop: CGFloat = 4
    static let listPadBottom: CGFloat = 10
    private static let iconSize: CGFloat = 22

    var rows: [Row] = [] {
        didSet {
            if rows != oldValue {
                needsDisplay = true
            }
        }
    }

    var onOpen: ((String) -> Void)?
    var onRenameRequest: ((String) -> Void)?
    var onDeleteRequest: ((String) -> Void)?
    var onConfirmDelete: ((String) -> Void)?
    var onCancelDelete: (() -> Void)?

    private var hoveredRow: Int?
    private var hoveredPart: Part = .none

    override var isFlipped: Bool { true }

    override var acceptsFirstResponder: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    static func contentHeight(rowCount: Int) -> CGFloat {
        listPadTop + CGFloat(rowCount) * rowHeight + listPadBottom
    }

    /// Кадр строки в координатах полотна.
    func rowRect(_ index: Int) -> NSRect {
        NSRect(
            x: Self.rowInset,
            y: Self.listPadTop + CGFloat(index) * Self.rowHeight,
            width: max(0, bounds.width - Self.rowInset * 2),
            height: Self.rowHeight
        )
    }

    private func iconRects(in row: NSRect) -> (rename: NSRect, delete: NSRect) {
        let delete = NSRect(
            x: row.maxX - 4 - Self.iconSize,
            y: row.minY + (row.height - Self.iconSize) / 2,
            width: Self.iconSize,
            height: Self.iconSize
        )
        let rename = NSRect(
            x: delete.minX - Self.iconSize,
            y: delete.minY,
            width: Self.iconSize,
            height: Self.iconSize
        )
        return (rename, delete)
    }

    private func confirmRects(in row: NSRect) -> (delete: NSRect, cancel: NSRect) {
        let font = PanelTheme.sans(13, weight: .semibold)
        let cancelWidth = ceil(Self.textWidth("Cancel", font: font)) + 12
        let deleteWidth = ceil(Self.textWidth("Delete", font: font)) + 12
        let cancel = NSRect(x: row.maxX - cancelWidth, y: row.minY, width: cancelWidth, height: row.height)
        let delete = NSRect(x: cancel.minX - 2 - deleteWidth, y: row.minY, width: deleteWidth, height: row.height)
        return (delete, cancel)
    }

    private static func textWidth(_ text: String, font: NSFont) -> CGFloat {
        NSAttributedString(string: text, attributes: [.font: font]).size().width
    }

    // MARK: - Рисование

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        for (index, row) in rows.enumerated() {
            let rect = rowRect(index)
            guard rect.intersects(dirtyRect) else { continue }

            if row.isActive {
                PanelTheme.surface3.setFill()
                NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8).fill()
            } else if hoveredRow == index, row.mode == .normal {
                PanelTheme.surface2.setFill()
                NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8).fill()
            }

            switch row.mode {
            case .normal:
                drawNormal(row: row, rect: rect, hovered: hoveredRow == index)
            case .confirmDelete:
                drawConfirm(rect: rect)
            case .rename:
                // Заголовок закрыт полем ввода (NSTextField поверх полотна).
                break
            }
        }
    }

    private func drawNormal(row: Row, rect: NSRect, hovered: Bool) {
        let icons = iconRects(in: rect)
        let titleRect = NSRect(
            x: rect.minX + 8,
            y: rect.minY,
            width: max(0, icons.rename.minX - (rect.minX + 8) - 4),
            height: rect.height
        )
        let color = (row.isActive || hovered) ? PanelTheme.text : PanelTheme.text2
        drawText(row.title, in: titleRect, font: PanelTheme.sans(13), color: color, alignment: .left)

        guard hovered else { return }
        let renameColor = hoveredPart == .rename ? PanelTheme.text : PanelTheme.muted
        let deleteColor = hoveredPart == .delete ? PanelTheme.danger : PanelTheme.muted
        drawCentered("✎", in: icons.rename, color: renameColor)
        drawCentered("×", in: icons.delete, color: deleteColor)
    }

    private func drawConfirm(rect: NSRect) {
        let buttons = confirmRects(in: rect)
        let askRect = NSRect(
            x: rect.minX + 8,
            y: rect.minY,
            width: max(0, buttons.delete.minX - (rect.minX + 8) - 4),
            height: rect.height
        )
        drawText(ChatsSidebar.deleteAsk, in: askRect, font: PanelTheme.sans(13), color: PanelTheme.text, alignment: .left)
        drawText(
            ChatsSidebar.deleteConfirm,
            in: buttons.delete,
            font: PanelTheme.sans(13, weight: .semibold),
            color: PanelTheme.danger,
            alignment: .center
        )
        drawText(
            ChatsSidebar.deleteCancel,
            in: buttons.cancel,
            font: PanelTheme.sans(13, weight: .semibold),
            color: PanelTheme.muted,
            alignment: .center
        )
    }

    private func drawText(_ text: String, in rect: NSRect, font: NSFont, color: NSColor, alignment: NSTextAlignment) {
        guard rect.width > 1 else { return }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = .byTruncatingTail
        let attributed = NSAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph,
        ])
        let size = attributed.size()
        let y = rect.minY + ((rect.height - size.height) / 2).rounded()
        attributed.draw(
            with: NSRect(x: rect.minX, y: y, width: rect.width, height: size.height),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine]
        )
    }

    private func drawCentered(_ glyph: String, in rect: NSRect, color: NSColor) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let attributed = NSAttributedString(string: glyph, attributes: [
            .font: PanelTheme.sans(12),
            .foregroundColor: color,
            .paragraphStyle: paragraph,
        ])
        let size = attributed.size()
        attributed.draw(
            with: NSRect(x: rect.minX, y: rect.minY + (rect.height - size.height) / 2, width: rect.width, height: size.height),
            options: [.usesLineFragmentOrigin]
        )
    }

    // MARK: - Мышь

    private func rowIndex(at point: NSPoint) -> Int? {
        guard point.x >= Self.rowInset, point.x <= bounds.width - Self.rowInset else { return nil }
        let offset = point.y - Self.listPadTop
        guard offset >= 0 else { return nil }
        let index = Int(offset / Self.rowHeight)
        return rows.indices.contains(index) ? index : nil
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let index = rowIndex(at: point), rows.indices.contains(index) else { return }
        let row = rows[index]
        let rect = rowRect(index)

        switch row.mode {
        case .confirmDelete:
            let buttons = confirmRects(in: rect)
            if buttons.cancel.contains(point) {
                onCancelDelete?()
            } else if buttons.delete.contains(point) {
                onConfirmDelete?(row.id)
            } else {
                // Клик мимо кнопок — снять подтверждение и открыть чат (как в эталоне).
                onCancelDelete?()
                onOpen?(row.id)
            }

        case .rename:
            break

        case .normal:
            let icons = iconRects(in: rect)
            if icons.delete.contains(point) {
                onDeleteRequest?(row.id)
                return
            }
            if icons.rename.contains(point) {
                onRenameRequest?(row.id)
                return
            }
            if event.clickCount >= 2 {
                // Двойной клик по строке — переименование (эталон: `ondblclick` на `.chat-open`).
                onRenameRequest?(row.id)
                return
            }
            onOpen?(row.id)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    override func mouseMoved(with event: NSEvent) {
        updateHover(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        updateHover(at: nil)
    }

    private func updateHover(at point: NSPoint?) {
        var rowIndexFound: Int?
        var part: Part = .none
        if let point, let index = rowIndex(at: point), rows.indices.contains(index) {
            rowIndexFound = index
            if rows[index].mode == .normal {
                let icons = iconRects(in: rowRect(index))
                if icons.delete.contains(point) {
                    part = .delete
                } else if icons.rename.contains(point) {
                    part = .rename
                }
            }
        }
        guard rowIndexFound != hoveredRow || part != hoveredPart else { return }
        hoveredRow = rowIndexFound
        hoveredPart = part
        needsDisplay = true
    }
}

/// Боковая панель чатов (эталон: `aside#chats`): кнопка скрытия, «+ New chat»,
/// прокручиваемый список. Данные — только из `ChatsController` (через `update`).
@MainActor
final class ChatsSidebarView: NSView, NSTextFieldDelegate {
    let hideButton = PanelButton(symbol: "sidebar.left", style: .ghost)
    let newChatButton = NewChatButton()
    let scrollView = SmoothScrollView()
    let canvas = ChatListCanvas()
    let renameField = InputField()

    var onHide: (() -> Void)?
    var onNew: (() -> Void)?
    var onSelect: ((String) -> Void)?
    var onRename: ((String, String) -> Void)?
    var onDelete: ((String) -> Void)?

    private let rightBorder = NSView()
    private var rows: [ChatRow] = []
    private var state = SidebarState()
    private var renameID: String?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - API

    /// Обновить список (чаты + активный) из `ChatsController`.
    func update(chats: [Chat], activeID: String) {
        let next = ChatsSidebar.rows(chats: chats, activeID: activeID)
        rows = next
        if let id = state.pendingDelete, !next.contains(where: { $0.id == id }) {
            state.cancel()
        }
        if let pendingRename = state.pendingRename, !next.contains(where: { $0.id == pendingRename }) {
            endRenameField()
        }
        applyRows()
    }

    // Для проверок `--sidebar-test`.
    var displayedRows: [ChatListCanvas.Row] { canvas.rows }
    var pendingState: SidebarState { state }

    /// Смена темы: перекрасить фон, границы, поле переименования и полотно списка.
    func applyTheme() {
        layer?.backgroundColor = PanelTheme.sunken.cgColor
        rightBorder.layer?.backgroundColor = PanelTheme.line.cgColor
        renameField.font = PanelTheme.sans(13)
        renameField.textColor = PanelTheme.text
        renameField.layer?.borderColor = (renameField.currentEditor() != nil
            ? PanelTheme.line2
            : NSColor.clear).cgColor
        hideButton.applyTheme()
        newChatButton.needsDisplay = true
        canvas.needsDisplay = true
    }

    // MARK: - Разметка

    private func configure() {
        wantsLayer = true
        layer?.backgroundColor = PanelTheme.sunken.cgColor

        rightBorder.wantsLayer = true
        rightBorder.layer?.backgroundColor = PanelTheme.line.cgColor
        addSubview(rightBorder)

        hideButton.translatesAutoresizingMaskIntoConstraints = true
        hideButton.toolTip = "Hide chats"
        hideButton.onClick = { [weak self] in self?.onHide?() }
        addSubview(hideButton)

        newChatButton.translatesAutoresizingMaskIntoConstraints = true
        newChatButton.onClick = { [weak self] in self?.onNew?() }
        addSubview(newChatButton)

        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        addSubview(scrollView)

        canvas.frame = NSRect(x: 0, y: 0, width: 100, height: 0)
        canvas.autoresizingMask = []
        canvas.onOpen = { [weak self] id in self?.handleOpen(id) }
        canvas.onRenameRequest = { [weak self] id in self?.beginRename(id) }
        canvas.onDeleteRequest = { [weak self] id in self?.requestDelete(id) }
        canvas.onConfirmDelete = { [weak self] id in self?.confirmDelete(id) }
        canvas.onCancelDelete = { [weak self] in self?.cancelPending() }
        scrollView.documentView = canvas

        renameField.translatesAutoresizingMaskIntoConstraints = true
        renameField.isBordered = false
        renameField.drawsBackground = false
        renameField.focusRingType = .none
        renameField.font = PanelTheme.sans(13)
        renameField.textColor = PanelTheme.text
        renameField.isEditable = true
        renameField.isSelectable = true
        renameField.usesSingleLineMode = true
        renameField.lineBreakMode = .byTruncatingTail
        renameField.cell?.isScrollable = true
        renameField.wantsLayer = true
        renameField.layer?.cornerRadius = 8
        renameField.layer?.borderWidth = 1
        renameField.layer?.borderColor = NSColor.clear.cgColor
        renameField.delegate = self
        renameField.onFocusChange = { [weak self] focused in
            self?.renameField.layer?.borderColor = (focused ? PanelTheme.line2 : NSColor.clear).cgColor
        }
        renameField.isHidden = true
        addSubview(renameField)
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let height = bounds.height

        rightBorder.frame = NSRect(x: width - 1, y: 0, width: 1, height: height)

        let hideSize = hideButton.intrinsicContentSize
        hideButton.frame = NSRect(
            x: width - 8 - hideSize.width,
            y: 8,
            width: hideSize.width,
            height: hideSize.height
        )

        let newY: CGFloat = 8 + hideSize.height + 6
        newChatButton.frame = NSRect(x: 8, y: newY, width: max(0, width - 16), height: 34)

        let listY = newY + 34 + 8
        scrollView.frame = NSRect(x: 0, y: listY, width: width, height: max(0, height - listY))

        layoutCanvas()
        layoutRenameField()
    }

    private func layoutCanvas() {
        let contentWidth = scrollView.contentSize.width
        let contentHeight = max(
            ChatListCanvas.contentHeight(rowCount: canvas.rows.count),
            scrollView.contentSize.height
        )
        canvas.frame = NSRect(x: 0, y: 0, width: contentWidth, height: contentHeight)
    }

    private func layoutRenameField() {
        guard let id = renameID, let index = canvas.rows.firstIndex(where: { $0.id == id }) else {
            renameField.isHidden = true
            return
        }
        let rect = canvas.convert(canvas.rowRect(index), to: self)
        renameField.frame = rect
        renameField.isHidden = false
    }

    // MARK: - Список

    private func applyRows() {
        let models = rows.map {
            ChatListCanvas.Row(id: $0.id, title: $0.title, isActive: $0.isActive, mode: state.mode(for: $0.id))
        }
        if canvas.rows != models {
            canvas.rows = models
        }
        layoutCanvas()
        layoutRenameField()
        needsLayout = true
    }

    private func handleOpen(_ id: String) {
        if state.pendingDelete != nil || state.pendingRename != nil {
            state.cancel()
            applyRows()
        }
        onSelect?(id)
    }

    private func requestDelete(_ id: String) {
        endRenameField()
        state.requestDelete(id)
        applyRows()
    }

    private func confirmDelete(_ id: String) {
        let target = state.confirmDelete() ?? id
        applyRows()
        onDelete?(target)
    }

    private func cancelPending() {
        state.cancel()
        applyRows()
    }

    // MARK: - Переименование

    private func beginRename(_ id: String) {
        endRenameField()
        guard let row = rows.first(where: { $0.id == id }) else { return }
        state.requestRename(id)
        renameID = id
        applyRows()
        renameField.stringValue = row.title
        layoutRenameField()
        window?.makeFirstResponder(renameField)
        // Выделить весь текст для замены (как `select()` в эталоне).
        // Важно: не `selectText(_:)` — он завершает редактирование и присылает
        // `controlTextDidEndEditing`, из-за чего режим переименования сразу гаснет.
        if let editor = renameField.currentEditor() {
            editor.selectedRange = NSRange(location: 0, length: renameField.stringValue.utf16.count)
        }
    }

    /// Закрыть поле без сохранения (сброс режима).
    private func endRenameField() {
        renameID = nil
        _ = state.finishRename()
        renameField.isHidden = true
    }

    private func commitRename() {
        guard let id = renameID else { return }
        let value = renameField.stringValue
        endRenameField()
        if window?.firstResponder === renameField.currentEditor() {
            window?.makeFirstResponder(nil)
        }
        applyRows()
        onRename?(id, value)
    }

    private func cancelRename() {
        guard renameID != nil else { return }
        endRenameField()
        if window?.firstResponder === renameField.currentEditor() {
            window?.makeFirstResponder(nil)
        }
        applyRows()
    }

    // MARK: - Поле ввода (Enter — сохранить, Esc — отмена, blur — сохранить)

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            commitRename()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            cancelRename()
            return true
        }
        return false
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        // Потеря фокуса = сохранить (эталон: blur сохраняет, если не Escape).
        // Событие приходит и от чужих полей (смена first responder в окне) — берём только своё.
        guard (obj.object as? NSTextField) === renameField else { return }
        if renameID != nil {
            commitRename()
        }
    }
}
