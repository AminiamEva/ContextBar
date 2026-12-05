import AppKit
import CryptoKit
import Darwin
import Foundation
import ApplicationServices
import CoreGraphics
import Security

enum AppUpdates {
    private static let identifier = "io.github.aminiameva.contextbar"
    private static let repository = "AminiamEva/ContextBar"
    private static let archiveName = "ContextBar-arm64.zip"
    private static let sizeLimit = 32 * 1024 * 1024
    private static let lastCheckKey = "lastAutomaticUpdateCheck"
    static let automaticKey = "automaticallyInstallUpdates"

    enum CheckFrequency: Int, CaseIterable {
        case hourly = 1
        case sixHours = 6
        case daily = 24
        case weekly = 168

        var title: String {
            switch self {
            case .hourly: return "Every hour"
            case .sixHours: return "Every 6 hours"
            case .daily: return "Daily"
            case .weekly: return "Weekly"
            }
        }

        var interval: TimeInterval { TimeInterval(rawValue) * 3600 }
    }

    private static let frequencyKey = "automaticUpdateCheckHours"

    static func checkFrequency(in defaults: UserDefaults = .standard) -> CheckFrequency {
        CheckFrequency(rawValue: defaults.integer(forKey: frequencyKey)) ?? .sixHours
    }

    static func setCheckFrequency(_ frequency: CheckFrequency, in defaults: UserDefaults = .standard) {
        defaults.set(frequency.rawValue, forKey: frequencyKey)
    }

    struct Release: Codable {
        let tag_name: String
        let draft: Bool
        let assets: [Asset]
    }

    struct Asset: Codable {
        let name: String
        let size: Int
        let digest: String?
    }

    struct Update: Codable {
        let version: String
        let size: Int
        let digest: String

        var isValid: Bool {
            AppUpdates.versionParts(version) != nil && (1...AppUpdates.sizeLimit).contains(size)
                && digest.range(of: #"^sha256:[0-9a-f]{64}$"#, options: .regularExpression) != nil
        }
    }

    struct PermissionMigration: Codable {
        let accessibility: Bool
        let inputMonitoring: Bool

        var hasPreviousGrants: Bool { accessibility || inputMonitoring }

        static var current: Self {
            Self(accessibility: AXIsProcessTrusted(), inputMonitoring: CGPreflightListenEventAccess())
        }

        var needsReview: Bool {
            (accessibility && !AXIsProcessTrusted()) || (inputMonitoring && !CGPreflightListenEventAccess())
        }
    }

    enum UpdateError: LocalizedError {
        case invalidResponse, invalidArchive, invalidBundle, signingIdentityChanged, installLocation, couldNotInstall

        var errorDescription: String? {
            switch self {
            case .invalidResponse: return "The GitHub release could not be read."
            case .invalidArchive: return "The download did not match the GitHub release checksum."
            case .invalidBundle: return "The downloaded ContextBar app did not pass signature or version checks."
            case .signingIdentityChanged: return "The update does not match ContextBar’s existing Apple signing identity. The current copy is still installed."
            case .installLocation: return "Move ContextBar to a writable Applications folder before updating."
            case .couldNotInstall: return "ContextBar could not replace the existing app. The current copy is still installed."
            }
        }
    }

    static var automatic: Bool {
        isAutomaticEnabled(in: .standard)
    }

    private static func isAutomaticEnabled(in defaults: UserDefaults) -> Bool {
        defaults.bool(forKey: automaticKey)
    }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    private static var storage: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/\(identifier)/Updates", isDirectory: true)
    }

    private static var manifest: URL { storage.appendingPathComponent("pending.json") }

    static func nextAutomaticCheck(now: Date = Date(), in defaults: UserDefaults = .standard) -> Date? {
        guard isAutomaticEnabled(in: defaults) else { return nil }
        guard let previous = defaults.object(forKey: lastCheckKey) as? Date, previous <= now else { return now }
        return max(now, previous.addingTimeInterval(checkFrequency(in: defaults).interval))
    }

    static func recordCheck(at date: Date = Date(), in defaults: UserDefaults = .standard) {
        defaults.set(date, forKey: lastCheckKey)
    }

    static func verifyCheckFrequency() -> Bool {
        let suite = "io.github.aminiameva.contextbar.frequency-test.\(UUID())"
        guard let defaults = UserDefaults(suiteName: suite) else { return false }
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        guard checkFrequency(in: defaults) == .sixHours, nextAutomaticCheck(now: now, in: defaults) == nil
        else { return false }
        defaults.set(true, forKey: automaticKey)
        guard nextAutomaticCheck(now: now, in: defaults) == now else { return false }
        recordCheck(at: now.addingTimeInterval(-7200), in: defaults)
        guard nextAutomaticCheck(now: now, in: defaults) == now.addingTimeInterval(4 * 3600) else { return false }
        setCheckFrequency(.hourly, in: defaults)
        guard nextAutomaticCheck(now: now, in: defaults) == now else { return false }
        setCheckFrequency(.weekly, in: defaults)
        guard checkFrequency(in: defaults) == .weekly,
              nextAutomaticCheck(now: now, in: defaults) == now.addingTimeInterval(166 * 3600) else { return false }
        defaults.set(false, forKey: automaticKey)
        return nextAutomaticCheck(now: now, in: defaults) == nil
    }

    private static func versionParts(_ version: String) -> [Int]? {
        guard version.range(of: #"^[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}$"#, options: .regularExpression) != nil
        else { return nil }
        return version.split(separator: ".").compactMap { Int($0) }
    }

    private static func isNewer(_ candidate: String, than current: String) -> Bool {
        guard let a = versionParts(candidate), let b = versionParts(current) else { return false }
        return b.lexicographicallyPrecedes(a)
    }

    static func newest(in releases: [Release], after current: String) -> Update? {
        releases.compactMap { release -> Update? in
            guard !release.draft, release.tag_name.hasPrefix("v"),
                  let asset = release.assets.first(where: { $0.name == archiveName }),
                  let digest = asset.digest else { return nil }
            let update = Update(version: String(release.tag_name.dropFirst()), size: asset.size, digest: digest)
            return update.isValid && isNewer(update.version, than: current) ? update : nil
        }.max(by: { isNewer($1.version, than: $0.version) })
    }

    static func verifyReleaseSelection() -> Bool {
        let asset = Asset(name: archiveName, size: 1024, digest: "sha256:" + String(repeating: "a", count: 64))
        let releases = [
            Release(tag_name: "v0.4.9", draft: false, assets: [asset]),
            Release(tag_name: "v0.4.10", draft: false, assets: [asset]),
            Release(tag_name: "v1.0.0", draft: true, assets: [asset]),
            Release(tag_name: "v0.5.0", draft: false, assets: [Asset(name: archiveName, size: 1024, digest: nil)])
        ]
        return newest(in: releases, after: "0.4.8")?.version == "0.4.10"
            && newest(in: releases, after: "0.4.10") == nil
    }

    static func check() async throws -> Update? {
        let url = URL(string: "https://api.github.com/repos/\(repository)/releases?per_page=30")!
        var request = URLRequest(url: url, timeoutInterval: 25)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.scheme == "https", http.url?.host == "api.github.com", data.count < 2_000_000
        else { throw UpdateError.invalidResponse }
        return newest(in: try JSONDecoder().decode([Release].self, from: data), after: currentVersion)
    }

    private static func archive(for update: Update) -> URL {
        storage.appendingPathComponent("ContextBar-\(update.version).zip")
    }

    static func pending(after version: String = currentVersion) -> Update? {
        guard let data = try? Data(contentsOf: manifest),
              let update = try? JSONDecoder().decode(Update.self, from: data),
              update.isValid, isNewer(update.version, than: version),
              FileManager.default.fileExists(atPath: archive(for: update).path) else { return nil }
        return update
    }

    static func download(_ update: Update) async throws {
        guard update.isValid, isNewer(update.version, than: currentVersion),
              let url = URL(string: "https://github.com/\(repository)/releases/download/v\(update.version)/\(archiveName)")
        else { throw UpdateError.invalidResponse }
        let (location, response) = try await URLSession.shared.download(for: URLRequest(url: url, timeoutInterval: 60))
        let allowedHosts: Set<String> = ["github.com", "release-assets.githubusercontent.com", "objects.githubusercontent.com"]
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let finalURL = http.url, finalURL.scheme == "https",
              let host = finalURL.host, allowedHosts.contains(host)
        else { throw UpdateError.invalidResponse }

        let data = try checkedArchive(location, update)
        try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try data.write(to: archive(for: update), options: .atomic)
        try JSONEncoder().encode(update).write(to: manifest, options: .atomic)
    }

    private static func checkedArchive(_ url: URL, _ update: Update) throws -> Data {
        guard update.isValid,
              let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size == update.size else { throw UpdateError.invalidArchive }
        let bytes = try Data(contentsOf: url)
        let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        guard "sha256:" + hash == update.digest else { throw UpdateError.invalidArchive }
        return bytes
    }

    static func launchInstaller(relaunch: Bool) throws {
        guard pending() != nil else { throw UpdateError.invalidBundle }
        let app = Bundle.main.bundleURL.resolvingSymlinksInPath()
        let parent = app.deletingLastPathComponent()
        let fm = FileManager.default
        guard app.pathExtension == "app", !app.path.contains("/AppTranslocation/"),
              fm.isWritableFile(atPath: parent.path) else { throw UpdateError.installLocation }

        let helperDirectory = storage.appendingPathComponent("installer-\(UUID().uuidString)", isDirectory: true)
        let helperApp = helperDirectory.appendingPathComponent("ContextBar.app", isDirectory: true)
        try fm.createDirectory(at: helperDirectory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            try fm.copyItem(at: app, to: helperApp)
            guard let executable = Bundle(url: helperApp)?.executableURL else { throw UpdateError.invalidBundle }
            let grants = PermissionMigration.current
            let process = Process()
            process.executableURL = executable
            process.arguments = ["--install-contextbar-update", app.path, String(getpid()), relaunch ? "relaunch" : "quit",
                                 grants.accessibility ? "1" : "0", grants.inputMonitoring ? "1" : "0"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
        } catch {
            try? fm.removeItem(at: helperDirectory)
            throw error
        }
    }

    static func runInstaller(for destination: URL, waitingFor pid: pid_t, relaunch: Bool,
                             previousGrants: PermissionMigration) throws {
        guard pid > 1, destination.pathExtension == "app",
              let bundle = Bundle(url: destination), bundle.bundleIdentifier == identifier,
              let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let update = pending(after: version) else { throw UpdateError.invalidBundle }

        let deadline = ProcessInfo.processInfo.systemUptime + 15
        while kill(pid, 0) == 0, ProcessInfo.processInfo.systemUptime < deadline {
            Thread.sleep(forTimeInterval: 0.1)
        }
        guard kill(pid, 0) != 0, errno == ESRCH else { throw UpdateError.couldNotInstall }

        let fm = FileManager.default
        let parent = destination.deletingLastPathComponent()
        let workspace = parent.appendingPathComponent(".contextbar-update-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: workspace, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: workspace) }

        let source = workspace.appendingPathComponent(archiveName)
        try checkedArchive(archive(for: update), update).write(to: source)
        try run("/usr/bin/ditto", ["-x", "-k", source.path, workspace.path])
        let incoming = workspace.appendingPathComponent("ContextBar.app", isDirectory: true)
        let directory = try incoming.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard directory.isDirectory == true, directory.isSymbolicLink != true,
              let replacement = Bundle(url: incoming), replacement.bundleIdentifier == identifier,
              replacement.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == update.version
        else { throw UpdateError.invalidBundle }
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", incoming.path])
        let preservesIdentity = try verifyUpdateIdentity(current: destination, incoming: incoming)
        guard renameatx_np(AT_FDCWD, destination.path, AT_FDCWD, incoming.path, UInt32(RENAME_SWAP)) == 0
        else { throw UpdateError.couldNotInstall }

        try? fm.removeItem(at: manifest)
        try? fm.removeItem(at: archive(for: update))
        if !preservesIdentity && previousGrants.hasPreviousGrants {
            try? JSONEncoder().encode(previousGrants).write(to: permissionReceipt, options: .atomic)
        }
        if relaunch {
            _ = NSWorkspace.shared.open(destination)
        }
    }

    private static func run(_ executable: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw UpdateError.invalidBundle }
    }

    private static func verifyUpdateIdentity(current: URL, incoming: URL) throws -> Bool {
        let flags = SecCSFlags()
        var existingCode: SecStaticCode?
        var newCode: SecStaticCode?
        var designated: SecRequirement?
        var appleAnchor: SecRequirement?
        guard SecStaticCodeCreateWithPath(current as CFURL, flags, &existingCode) == errSecSuccess,
              SecStaticCodeCreateWithPath(incoming as CFURL, flags, &newCode) == errSecSuccess,
              let existingCode, let newCode,
              SecCodeCopyDesignatedRequirement(existingCode, flags, &designated) == errSecSuccess,
              let designated,
              SecRequirementCreateWithString("anchor apple generic" as CFString, flags, &appleAnchor) == errSecSuccess,
              let appleAnchor else { throw UpdateError.invalidBundle }

        let sameIdentity = SecStaticCodeCheckValidity(newCode, flags, designated) == errSecSuccess
        let appleSigned = SecStaticCodeCheckValidity(existingCode, flags, appleAnchor) == errSecSuccess
        if appleSigned && !sameIdentity { throw UpdateError.signingIdentityChanged }
        return sameIdentity
    }

    static func cleanInstaller(_ executable: URL) {
        let contents = executable.deletingLastPathComponent().deletingLastPathComponent()
        let app = contents.deletingLastPathComponent()
        let helperDirectory = app.deletingLastPathComponent()
        guard app.lastPathComponent == "ContextBar.app",
              helperDirectory.deletingLastPathComponent().standardizedFileURL == storage.standardizedFileURL,
              helperDirectory.lastPathComponent.hasPrefix("installer-") else { return }
        try? FileManager.default.removeItem(at: helperDirectory)
    }

    private static var permissionReceipt: URL { storage.appendingPathComponent("permission-review.json") }

    static func takePermissionMigration() -> PermissionMigration? {
        guard let data = try? Data(contentsOf: permissionReceipt) else { return nil }
        try? FileManager.default.removeItem(at: permissionReceipt)
        return try? JSONDecoder().decode(PermissionMigration.self, from: data)
    }

    static func recordInstallerError(_ error: Error) {
        try? Data(error.localizedDescription.utf8).write(to: storage.appendingPathComponent("failure.txt"), options: .atomic)
    }

    static func takeInstallerError() -> String? {
        let receipt = storage.appendingPathComponent("failure.txt")
        guard let message = try? String(contentsOf: receipt, encoding: .utf8) else { return nil }
        try? FileManager.default.removeItem(at: receipt)
        return message
    }
}
