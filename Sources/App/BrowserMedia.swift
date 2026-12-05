import AppKit
import Foundation

protocol PlaybackTimeline: AnyObject {
    var progress: CGFloat? { get }
    var didChange: (() -> Void)? { get set }
    func seek(to fraction: CGFloat) -> Bool
    func matches(_ other: any PlaybackTimeline) -> Bool
}

enum BrowserMedia {
    static let origin = "chrome-extension://jolkflafbgknchmhaddkgighahccmecd/"
    static let hostName = "io.github.aminiameva.contextbar.media"

    private static let channels = [
        "com.microsoft.edgemac": "Microsoft Edge",
        "com.microsoft.edgemac.Beta": "Microsoft Edge Beta",
        "com.microsoft.edgemac.Dev": "Microsoft Edge Dev",
        "com.microsoft.edgemac.Canary": "Microsoft Edge Canary"
    ]

    struct Report: Codable {
        let token: String
        let position: Double
        let duration: Double
        let paused: Bool
        let supportsTransport: Bool?

        var isValid: Bool {
            UUID(uuidString: token) != nil && position.isFinite && duration.isFinite
                && duration > 0 && (0...duration).contains(position)
        }
    }

    struct Snapshot: Codable {
        let report: Report
        let updated: TimeInterval
    }

    struct Command: Codable {
        let id: String
        let token: String
        let fraction: Double?
        let paused: Bool?
        let updated: TimeInterval
    }

    private struct Reply: Codable {
        let command: Command?
    }

    private static var cache: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/io.github.aminiameva.contextbar/Browser Media", isDirectory: true)
    }

    static func snapshot() -> Snapshot? {
        guard let value = read(Snapshot.self, file: "playback.json"),
              value.report.isValid, fresh(value.updated, maximum: 3) else { return nil }
        return value
    }

    static func supports(_ app: NSRunningApplication) -> Bool {
        app.bundleIdentifier.flatMap { channels[$0] } != nil
    }

    static func queueSeek(token: String, fraction: CGFloat) -> Bool {
        guard fraction.isFinite, (0...1).contains(fraction), snapshot()?.report.token == token else { return false }
        return queueCommand(token: token, fraction: Double(fraction), paused: nil)
    }

    static func queuePlayback(token: String, paused: Bool) -> Bool {
        guard let report = snapshot()?.report, report.token == token, report.supportsTransport == true
        else { return false }
        return queueCommand(token: token, fraction: nil, paused: paused)
    }

    private static func queueCommand(token: String, fraction: Double?, paused: Bool?) -> Bool {
        let command = Command(id: UUID().uuidString, token: token, fraction: fraction, paused: paused,
                              updated: ProcessInfo.processInfo.systemUptime)
        return (try? write(command, file: "seek.json")) != nil
    }

    static func register() throws -> URL {
        guard let executable = Bundle.main.executableURL,
              let extensionFolder = Bundle.main.resourceURL?.appendingPathComponent("EdgeMedia", isDirectory: true),
              FileManager.default.fileExists(atPath: extensionFolder.appendingPathComponent("manifest.json").path)
        else { throw CocoaError(.fileNoSuchFile) }

        let home = FileManager.default.homeDirectoryForCurrentUser
        let support = home.appendingPathComponent("Library/Application Support", isDirectory: true)
        let stable = support.appendingPathComponent("Microsoft Edge", isDirectory: true)
        let browserFolders = [stable] + channels.values.filter { $0 != "Microsoft Edge" }.compactMap { name in
            let path = support.appendingPathComponent(name, isDirectory: true)
            return FileManager.default.fileExists(atPath: path.path) ? path : nil
        }

        let manifest: [String: Any] = [
            "name": hostName, "description": "ContextBar playback and seek bridge",
            "path": executable.path, "type": "stdio", "allowed_origins": [origin]
        ]
        let data = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
        for browser in browserFolders {
            let folder = browser.appendingPathComponent("NativeMessagingHosts", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: folder.appendingPathComponent(hostName + ".json"), options: .atomic)
        }
        return extensionFolder
    }

    static func runHost(input: FileHandle = .standardInput, output: FileHandle = .standardOutput) throws {
        while let header = try readExactly(4, from: input) {
            let size = Int(UInt32(littleEndian: header.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }))
            guard (1...4096).contains(size), let payload = try readExactly(size, from: input) else { return }
            guard let report = try? JSONDecoder().decode(Report.self, from: payload), report.isValid else { return }

            try write(Snapshot(report: report, updated: ProcessInfo.processInfo.systemUptime), file: "playback.json")
            let pending: Command? = read(Command.self, file: "seek.json").flatMap { command in
                command.token == report.token && fresh(command.updated, maximum: 2) ? command : nil
            }
            let reply = try JSONEncoder().encode(Reply(command: pending))
            var replySize = UInt32(reply.count).littleEndian
            try output.write(contentsOf: withUnsafeBytes(of: &replySize) { Data($0) })
            try output.write(contentsOf: reply)
        }
    }

    private static func readExactly(_ count: Int, from input: FileHandle) throws -> Data? {
        var data = Data()
        while data.count < count {
            guard let next = try input.read(upToCount: count - data.count), !next.isEmpty else { return nil }
            data.append(next)
        }
        return data
    }

    private static func fresh(_ updated: TimeInterval, maximum: TimeInterval) -> Bool {
        (0...maximum).contains(ProcessInfo.processInfo.systemUptime - updated)
    }

    private static func read<Value: Decodable>(_ type: Value.Type, file: String) -> Value? {
        guard let data = try? Data(contentsOf: cache.appendingPathComponent(file)), data.count < 4096 else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func write<Value: Encodable>(_ value: Value, file: String) throws {
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(value).write(to: cache.appendingPathComponent(file), options: .atomic)
    }
}

final class BrowserPlaybackTimeline: PlaybackTimeline {
    private let token: String
    private let pid: pid_t
    private var timer: Timer?
    var didChange: (() -> Void)?

    init?(application: NSRunningApplication) {
        guard BrowserMedia.supports(application), let snapshot = BrowserMedia.snapshot() else { return nil }
        token = snapshot.report.token
        pid = application.processIdentifier
        let timer = Timer(timeInterval: 0.75, repeats: true) { [weak self] _ in self?.didChange?() }
        timer.tolerance = 0.15
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    deinit { timer?.invalidate() }

    var progress: CGFloat? {
        guard let report = BrowserMedia.snapshot()?.report, report.token == token else { return nil }
        return CGFloat(report.position / report.duration)
    }

    func seek(to fraction: CGFloat) -> Bool {
        BarActions.canAct(on: pid) && BrowserMedia.queueSeek(token: token, fraction: fraction)
    }

    func matches(_ other: any PlaybackTimeline) -> Bool {
        guard let other = other as? BrowserPlaybackTimeline else { return false }
        return token == other.token && pid == other.pid
    }
}
