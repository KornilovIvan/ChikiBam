import AppKit

/// Временное окно превью для StealthCheck (пока нет основного UI).
@MainActor
final class PreviewWindow: NSPanel {
    private let imageView = NSImageView()
    private let captionLabel = NSTextField(wrappingLabelWithString: "")

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 440),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        title = "ChikiBam — Stealth Check"
        isReleasedWhenClosed = false
        center()
        setupContent()
    }

    func show(image: NSImage?, caption: String) {
        imageView.image = image
        captionLabel.stringValue = caption
        NSApp.activate()
        makeKeyAndOrderFront(nil)
    }

    private func setupContent() {
        captionLabel.font = .systemFont(ofSize: 12)
        captionLabel.textColor = .labelColor
        captionLabel.maximumNumberOfLines = 3
        captionLabel.lineBreakMode = .byWordWrapping

        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        imageView.setContentHuggingPriority(.defaultLow, for: .vertical)
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        let stack = NSStackView(views: [captionLabel, imageView])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 16),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -16),
            captionLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            imageView.widthAnchor.constraint(equalTo: stack.widthAnchor),
            imageView.heightAnchor.constraint(greaterThanOrEqualToConstant: 200)
        ])
        contentView = container
    }
}
