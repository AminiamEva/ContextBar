import AppKit
import UniformTypeIdentifiers

final class PinnedApplications: NSObject {
    private let key = "ContextBar.pinnedApplicationPaths"
    private var paths: [String]
    var didChange: (() -> Void)?

    override init() {
        paths = UserDefaults.standard.stringArray(forKey: key) ?? []
        super.init()
    }

    func actions() -> [BarAction] {
        paths.compactMap { path in
            guard FileManager.default.fileExists(atPath: path) else { return nil }
            let title = FileManager.default.displayName(atPath: path)
            let url = URL(fileURLWithPath: path)
            return BarAction(id: "app-" + path, symbol: "app", title: title) {
                BarActions.openApplication(url)
            }
        }
    }

    func managementMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: "Pin Application…", action: #selector(pin), keyEquivalent: "").target = self
        if !paths.isEmpty { menu.addItem(.separator()) }
        for (index, path) in paths.enumerated() {
            let url = URL(fileURLWithPath: path)
            let name = FileManager.default.fileExists(atPath: path) ? FileManager.default.displayName(atPath: path)
                : url.deletingPathExtension().lastPathComponent
            let item = menu.addItem(withTitle: name, action: nil, keyEquivalent: "")
            let options = NSMenu()
            if index > 0 {
                options.addItem(withTitle: "Move Up", action: #selector(moveUp(_:)), keyEquivalent: "").target = self
                options.items.last?.representedObject = path
            }
            if index + 1 < paths.count {
                options.addItem(withTitle: "Move Down", action: #selector(moveDown(_:)), keyEquivalent: "").target = self
                options.items.last?.representedObject = path
            }
            options.addItem(withTitle: "Unpin", action: #selector(unpin(_:)), keyEquivalent: "").target = self
            options.items.last?.representedObject = path
            item.submenu = options
        }
        return menu
    }

    @objc private func pin() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = FileManager.default.urls(for: .applicationDirectory, in: .localDomainMask).first
        panel.prompt = "Pin"
        panel.message = "Choose an application to add to ContextBar."
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url, !paths.contains(url.path) else { return }
        paths.append(url.path)
        save()
    }

    @objc private func moveUp(_ sender: NSMenuItem) { move(sender, by: -1) }
    @objc private func moveDown(_ sender: NSMenuItem) { move(sender, by: 1) }

    private func move(_ sender: NSMenuItem, by offset: Int) {
        guard let path = sender.representedObject as? String, let index = paths.firstIndex(of: path),
              paths.indices.contains(index + offset) else { return }
        paths.swapAt(index, index + offset)
        save()
    }

    @objc private func unpin(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        paths.removeAll { $0 == path }
        save()
    }

    private func save() {
        UserDefaults.standard.set(paths, forKey: key)
        didChange?()
    }
}
