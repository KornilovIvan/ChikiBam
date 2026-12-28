import AppKit

/// Простое окно онбординга разрешения на запись экрана.
/// Действия обрабатывает `ScreenPermissionController`.
@MainActor
final class OnboardingWindow: NSPanel {
    var onOpenSettings: (() -> Void)?
    var onCheckAgain: (() -> Void)?
    var onResetPermission: (() -> Void)?
    var onRelaunch: (() -> Void)?
    var onQuit: (() -> Void)?

    private let statusLabel = NSTextField(wrappingLabelWithString: "")

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 280),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        title = "ChikiBam — Screen Recording"
        isReleasedWhenClosed = false
        center()
        setupContent()
    }

    func setStatus(_ text: String) {
        statusLabel.stringValue = text
    }

    private func setupContent() {
        let heading = NSTextField(labelWithString: "ChikiBam needs Screen Recording")
        heading.font = .boldSystemFont(ofSize: 15)

        let body = NSTextField(wrappingLabelWithString: """
            Screen capture is used when you press ⌃⌥S to read what is on your screen. \
            Open System Settings → Privacy & Security → Screen Recording and turn on ChikiBam. \
            macOS applies the change only after ChikiBam is restarted.
            """)
        body.font = .systemFont(ofSize: 12)
        body.textColor = .labelColor

        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.maximumNumberOfLines = 3
        statusLabel.lineBreakMode = .byWordWrapping

        let openButton = NSButton(title: "Open System Settings", target: self, action: #selector(openSettingsClicked))
        openButton.bezelStyle = .rounded
        openButton.keyEquivalent = "\r"

        let checkButton = NSButton(title: "Check Again", target: self, action: #selector(checkAgainClicked))
        checkButton.bezelStyle = .rounded

        let resetButton = NSButton(title: "Reset Permission", target: self, action: #selector(resetClicked))
        resetButton.bezelStyle = .rounded
        resetButton.toolTip = "Removes the stale macOS permission record if the switch is on but ChikiBam still asks for access"

        let relaunchButton = NSButton(title: "Quit & Reopen", target: self, action: #selector(relaunchClicked))
        relaunchButton.bezelStyle = .rounded

        let quitButton = NSButton(title: "Quit", target: self, action: #selector(quitClicked))
        quitButton.bezelStyle = .rounded

        let firstRow = NSStackView(views: [openButton, checkButton, resetButton])
        firstRow.orientation = .horizontal
        firstRow.spacing = 8
        let secondRow = NSStackView(views: [relaunchButton, quitButton])
        secondRow.orientation = .horizontal
        secondRow.spacing = 8
        let buttons = NSStackView(views: [firstRow, secondRow])
        buttons.orientation = .vertical
        buttons.alignment = .leading
        buttons.spacing = 8

        let stack = NSStackView(views: [heading, body, statusLabel, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -20),
            body.widthAnchor.constraint(equalTo: stack.widthAnchor),
            statusLabel.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        contentView = container
    }

    @objc private func openSettingsClicked() { onOpenSettings?() }
    @objc private func checkAgainClicked() { onCheckAgain?() }
    @objc private func resetClicked() { onResetPermission?() }
    @objc private func relaunchClicked() { onRelaunch?() }
    @objc private func quitClicked() { onQuit?() }
}
