import AppKit

final class StartupPanel: NSPanel {
    private let status = NSTextField(wrappingLabelWithString: "")
    private let permissionButton = NSButton(title: "打开辅助功能设置", target: nil, action: nil)

    init(target: AnyObject, permissionAction: Selector, refreshAction: Selector) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 440, height: 200),
                   styleMask: [.titled, .closable, .nonactivatingPanel],
                   backing: .buffered, defer: false)

        title = "ContextBar"
        isReleasedWhenClosed = false
        isFloatingPanel = true
        hidesOnDeactivate = false

        let heading = NSTextField(labelWithString: "ContextBar 已启动")
        heading.font = .systemFont(ofSize: 19, weight: .semibold)
        let stage = NSTextField(labelWithString: "P2 Option 激活测试")
        stage.textColor = .secondaryLabelColor

        permissionButton.target = target
        permissionButton.action = permissionAction
        let refresh = NSButton(title: "重新检测", target: target, action: refreshAction)
        let buttons = NSStackView(views: [permissionButton, refresh])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        let stack = NSStackView(views: [heading, stage, status, buttons])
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

    func showStatus(_ message: String, canRequestPermission: Bool) {
        status.stringValue = message
        permissionButton.isHidden = !canRequestPermission
    }
}
