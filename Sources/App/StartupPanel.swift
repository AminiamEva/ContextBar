import AppKit

final class StartupPanel: NSPanel {
    private let permissions = NSTextField(wrappingLabelWithString: "")
    private let status = NSTextField(wrappingLabelWithString: "")
    private let accessibilityButton = NSButton(title: "Open Accessibility Settings…", target: nil, action: nil)
    private let inputMonitoringButton = NSButton(title: "Open Input Monitoring…", target: nil, action: nil)

    var permissionStatusText: String { permissions.stringValue }

    init(target: AnyObject, accessibilityAction: Selector, inputMonitoringAction: Selector, refreshAction: Selector) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 540, height: 280),
                   styleMask: [.titled, .closable, .nonactivatingPanel],
                   backing: .buffered, defer: false)

        title = "ContextBar"
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isFloatingPanel = false
        level = .normal

        permissions.textColor = .secondaryLabelColor
        permissions.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)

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

        let stack = NSStackView(views: [heading, permissions, status, buttons])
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
            permissions.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        center()
    }

    func showStatus(_ message: String, accessibilityGranted: Bool, inputMonitoringGranted: Bool,
                    canRequestInputMonitoring: Bool, checkedAt: Date?) {
        let accessibility = accessibilityGranted ? "Allowed" : "Not allowed"
        let monitoring = inputMonitoringGranted ? "Allowed" : "Not allowed"
        let time = checkedAt.map { "\nLast checked: " + $0.formatted(date: .omitted, time: .standard) } ?? ""
        permissions.stringValue = "Accessibility: \(accessibility)    Input Monitoring: \(monitoring)" + time
        status.stringValue = message
        accessibilityButton.isHidden = accessibilityGranted
        inputMonitoringButton.isHidden = !canRequestInputMonitoring
    }
}
