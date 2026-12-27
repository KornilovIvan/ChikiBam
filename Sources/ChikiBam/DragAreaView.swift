import AppKit

/// Временная drag-зона: тянет окно за свободное место (шаг 6).
/// На шаге 21 её заменит шапка Header — перетаскивание останется только за ней.
final class DragAreaView: NSView {
    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}
