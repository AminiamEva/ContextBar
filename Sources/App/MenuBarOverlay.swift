import AppKit
import ApplicationServices
import CoreGraphics
import Geometry

final class MenuBarOverlay: NSObject {
    private let anchor: NSStatusBarButton
    private let panel: NSPanel
    private var refreshTimer: Timer?
    private var sessionActive = true
    private var sleeping = false
    private var icons: [NSImageView] = []
    private var optionDown = false
    private var selection: Int?
    private var layoutVisible = false
    var statusDidChange: ((String) -> Void)?
    private(set) var statusMessage = "正在检测菜单栏…" {
        didSet {
            if oldValue != statusMessage {
                statusDidChange?(statusMessage)
            }
        }
    }

    static let controls = [
        ("speaker.wave.2", "Volume"),
        ("sun.max", "Brightness"),
        ("playpause", "Playback"),
        ("rectangle.on.rectangle", "Windows"),
        ("clipboard", "Clipboard")
    ]

    init(anchor: NSStatusBarButton) {
        self.anchor = anchor
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: true)
        super.init()
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle, .fullScreenAuxiliary]
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) - 1)
        panel.contentView = makeStrip()

        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(environmentChanged(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        workspace.addObserver(self, selector: #selector(environmentChanged(_:)), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(sessionResigned(_:)), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        workspace.addObserver(self, selector: #selector(sessionBecameActive(_:)), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        workspace.addObserver(self, selector: #selector(willSleep(_:)), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(didWake(_:)), name: NSWorkspace.didWakeNotification, object: nil)

        let notifications = NotificationCenter.default
        notifications.addObserver(self, selector: #selector(environmentChanged(_:)), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        if let window = anchor.window {
            notifications.addObserver(self, selector: #selector(environmentChanged(_:)), name: NSWindow.didMoveNotification, object: window)
            notifications.addObserver(self, selector: #selector(environmentChanged(_:)), name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
        invalidate()
    }

    func invalidate() {
        panel.orderOut(nil)
        layoutVisible = false
        refreshTimer?.invalidate()
        guard sessionActive, !sleeping else {
            statusMessage = "当前会话已暂停。"
            return
        }
        refreshTimer = Timer.scheduledTimer(timeInterval: 0.15, target: self,
                                            selector: #selector(update(_:)), userInfo: nil, repeats: false)
    }

    func setOptionDown(_ down: Bool) {
        optionDown = down
        if !down {
            selection = nil
        }
        refreshTints()
        if layoutVisible {
            reportVisibleLayout()
        } else if AXIsProcessTrusted() {
            statusDidChange?(statusMessage)
        }
    }

    func setSelection(_ selection: Int?) {
        guard self.selection != selection else { return }
        self.selection = selection
        refreshTints()
    }

    private func refreshTints() {
        for (index, icon) in icons.enumerated() {
            icon.contentTintColor = index == selection ? .controlAccentColor
                : optionDown ? .labelColor : .secondaryLabelColor
        }
    }

    private func reportVisibleLayout() {
        statusMessage = optionDown ? "菜单栏已显示。Option 已激活。" : "菜单栏已显示。按住 Option 激活，松开即恢复。"
    }

    @objc private func environmentChanged(_ notification: Notification) {
        invalidate()
    }

    @objc private func sessionResigned(_ notification: Notification) {
        sessionActive = false
        invalidate()
    }

    @objc private func sessionBecameActive(_ notification: Notification) {
        sessionActive = true
        invalidate()
    }

    @objc private func willSleep(_ notification: Notification) {
        sleeping = true
        invalidate()
    }

    @objc private func didWake(_ notification: Notification) {
        sleeping = false
        invalidate()
    }

    @objc private func update(_ timer: Timer) {
        refreshTimer = nil
        guard sessionActive, !sleeping else { return }
        guard AXIsProcessTrusted() else {
            statusMessage = "尚未授权。请打开辅助功能设置，启用 ContextBar 后重新检测。"
            return
        }
        guard let frontmost = NSWorkspace.shared.frontmostApplication,
              let anchorWindow = anchor.window, anchorWindow.occlusionState.contains(.visible),
              let screen = anchorWindow.screen, let desktopTop = NSScreen.screens.first?.frame.maxY
        else {
            statusMessage = "系统状态项当前不可见。请显示菜单栏后重新检测。"
            return
        }

        let barHeight = screen.frame.maxY - screen.visibleFrame.maxY
        let nominalHeight = max(screen.safeAreaInsets.top, NSStatusBar.system.thickness)
        guard barHeight >= NSStatusBar.system.thickness - 2, barHeight <= nominalHeight + 2,
              barHeight > 0
        else {
            statusMessage = "系统菜单栏当前不可用或高度无法确认。"
            return
        }

        let bar = CGRect(x: screen.frame.minX, y: screen.frame.maxY - barHeight,
                         width: screen.frame.width, height: barHeight)
        guard let menus = MenuBarBounds.applicationRects(pid: frontmost.processIdentifier, desktopTop: desktopTop),
              menus.contains(where: { $0.intersects(bar) })
        else {
            statusMessage = "读不到前台应用菜单边界。请切换到 Finder 后重新检测。"
            return
        }
        guard let items = MenuBarBounds.statusRects(anchorWindow: anchorWindow.windowNumber,
                                                    menuBar: bar, desktopTop: desktopTop)
        else {
            statusMessage = "无法确认右侧系统状态项边界。"
            return
        }

        var cutout: CGRect?
        if screen.safeAreaInsets.top > 0 {
            guard let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea,
                  right.minX > left.maxX
            else {
                statusMessage = "无法确认刘海区域边界。"
                return
            }
            cutout = CGRect(x: left.maxX, y: bar.minY,
                            width: right.minX - left.maxX, height: bar.height)
        }

        guard let frame = MenuBarGeometry.overlayFrame(in: bar, after: menus, before: items,
                                                       excluding: cutout, preferredWidth: 150,
                                                       minimumWidth: 110)
        else {
            statusMessage = "系统菜单栏剩余的安全空间不足。"
            return
        }

        panel.setFrame(frame, display: false)
        panel.orderFrontRegardless()
        layoutVisible = true
        reportVisibleLayout()
    }

    private func makeStrip() -> NSView {
        let container = NSView()
        let strip = NSStackView()
        strip.translatesAutoresizingMaskIntoConstraints = false
        strip.orientation = .horizontal
        strip.distribution = .fillEqually
        strip.alignment = .centerY
        strip.spacing = 0

        for (symbol, label) in Self.controls {
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
            let icon = NSImageView()
            icon.image = image?.withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
            icon.contentTintColor = .secondaryLabelColor
            icon.imageScaling = .scaleNone
            icon.toolTip = label
            icons.append(icon)
            strip.addArrangedSubview(icon)
        }

        container.addSubview(strip)
        NSLayoutConstraint.activate([
            strip.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            strip.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            strip.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])
        return container
    }
}
