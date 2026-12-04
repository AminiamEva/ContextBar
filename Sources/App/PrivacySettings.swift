import AppKit

enum PrivacySettings {
    case accessibility
    case inputMonitoring

    private var anchor: String {
        switch self {
        case .accessibility: return "Privacy_Accessibility"
        case .inputMonitoring: return "Privacy_ListenEvent"
        }
    }

    var manualPath: String {
        switch self {
        case .accessibility:
            return "System Settings → Privacy & Security → Accessibility (Device Control and Data Access on some macOS versions)."
        case .inputMonitoring:
            return "System Settings → Privacy & Security → Input Monitoring."
        }
    }

    var setupInstructions: String {
        switch self {
        case .accessibility:
            return "Enable ContextBar in Accessibility. If it is missing, click + and select ContextBar.app."
        case .inputMonitoring:
            return "If ContextBar is missing from Input Monitoring, click + and select ContextBar.app in Applications. The ContextBar menu can show the running app in Finder."
        }
    }

    @discardableResult
    func openPane() -> Bool {
        let panes = [
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(anchor)",
            "x-apple.systempreferences:com.apple.preference.security?\(anchor)"
        ]
        return panes.compactMap(URL.init(string:)).contains { NSWorkspace.shared.open($0) }
    }

    func open() -> Bool {
        if openPane() { return true }

        if let privacyURL = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"),
           NSWorkspace.shared.open(privacyURL) {
            return true
        }

        guard let settings = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.systempreferences")
        else { return false }
        return NSWorkspace.shared.open(settings)
    }
}
