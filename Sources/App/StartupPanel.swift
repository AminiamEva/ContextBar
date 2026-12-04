import AppKit

final class StartupPanel: NSWindow {
    private let permissions = NSTextField(wrappingLabelWithString: "")
    private let installation = NSTextField(wrappingLabelWithString: "")
    private let status = NSTextField(wrappingLabelWithString: "")
    private let accessibilityButton = NSButton(title: "Open Accessibility Settings…", target: nil, action: nil)
    private let inputMonitoringButton = NSButton(title: "Open Input Monitoring…", target: nil, action: nil)

    private let restart = NSButton(title: "Restart ContextBar", target: nil, action: nil)
    private let reveal = NSButton(title: "Show in Finder", target: nil, action: nil)

    var permissionStatusText: String { permissions.stringValue }

    init(target: AnyObject, accessibilityAction: Selector, inputMonitoringAction: Selector,
         refreshAction: Selector, restartAction: Selector, revealAction: Selector) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 550, height: 355),
                   styleMask: [.titled, .closable, .miniaturizable],
                   backing: .buffered, defer: false)

        title = "ContextBar"
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .normal

        permissions.textColor = .secondaryLabelColor
        permissions.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)

        installation.textColor = .secondaryLabelColor
        installation.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        installation.isSelectable = true
        installation.maximumNumberOfLines = 2

        let heading = NSTextField(labelWithString: "ContextBar Status")
        heading.font = .systemFont(ofSize: 19, weight: .semibold)

        accessibilityButton.target = target
        accessibilityButton.action = accessibilityAction
        inputMonitoringButton.target = target
        inputMonitoringButton.action = inputMonitoringAction
        let refresh = NSButton(title: "Refresh", target: target, action: refreshAction)
        let buttons = NSStackView(views: [accessibilityButton, inputMonitoringButton, refresh])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        restart.target = target
        restart.action = restartAction
        reveal.target = target
        reveal.action = revealAction
        let recoveryButtons = NSStackView(views: [restart, reveal])
        recoveryButtons.orientation = .horizontal
        recoveryButtons.spacing = 8

        let stack = NSStackView(views: [heading, permissions, status, buttons, installation, recoveryButtons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()
        container.addSubview(stack)
        contentView = container
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -16),
            status.widthAnchor.constraint(equalTo: stack.widthAnchor),
            permissions.widthAnchor.constraint(equalTo: stack.widthAnchor),
            installation.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        center()
    }

    func showStatus(_ message: String, accessibilityGranted: Bool, inputMonitoringGranted: Bool,
                    optionInputVerified: Bool, checkedAt: Date?, appURL: URL) {
        let accessibility = accessibilityGranted ? "Allowed" : "Not granted to this copy"
        let monitoring = inputMonitoringGranted ? "Allowed"
            : optionInputVerified ? "Option input verified" : "Not granted to this copy"
        let time = checkedAt.map { "\nLast checked: " + $0.formatted(date: .omitted, time: .standard) } ?? ""
        permissions.stringValue = "Accessibility: \(accessibility)\nInput Monitoring: \(monitoring)" + time
        status.stringValue = message
        installation.stringValue = "Running copy: " + appURL.path
        accessibilityButton.isHidden = accessibilityGranted
        inputMonitoringButton.isHidden = inputMonitoringGranted || optionInputVerified
        restart.isHidden = accessibilityGranted && (inputMonitoringGranted || optionInputVerified)
    }
}
