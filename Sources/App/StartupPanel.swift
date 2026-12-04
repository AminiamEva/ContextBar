import AppKit

final class StartupPanel: NSPanel {
    private let status = NSTextField(wrappingLabelWithString: "")
    private let accessibilityButton = NSButton(title: "Allow Accessibility…", target: nil, action: nil)
    private let inputMonitoringButton = NSButton(title: "Allow Input Monitoring…", target: nil, action: nil)

    init(target: AnyObject, accessibilityAction: Selector, inputMonitoringAction: Selector, refreshAction: Selector) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 500, height: 220),
                   styleMask: [.titled, .closable, .nonactivatingPanel],
                   backing: .buffered, defer: false)

        title = "ContextBar"
        isReleasedWhenClosed = false
        isFloatingPanel = true
        hidesOnDeactivate = false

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

        let stack = NSStackView(views: [heading, status, buttons])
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
            status.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        center()
    }

    func showStatus(_ message: String, needsAccessibility: Bool, canRequestInputMonitoring: Bool) {
        status.stringValue = message
        accessibilityButton.isHidden = !needsAccessibility
        inputMonitoringButton.isHidden = !canRequestInputMonitoring
    }
}
