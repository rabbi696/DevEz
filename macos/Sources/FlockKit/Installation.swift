import CryptoKit
import Foundation

/// Setting Flock up from the app. build-app.sh puts the flock CLI next to the app's executable;
/// `flock install` copies it to the data dir, registers the daemon's LaunchAgent and, with one
/// password prompt, sets up DNS and trusts the CA. Development builds (`swift run`) have no
/// bundled CLI and leave installing to the terminal.
public struct Installation: Sendable {
    /// The CLI shipped with this app, or nil for a development build.
    public var bundledFlock: URL?
    /// Where `flock install` puts the CLI.
    public var installedFlock: URL
    /// The daemon's LaunchAgent, written by `flock install`.
    public var launchAgent: URL
    /// Older installations put their agent in macOS's auto-loaded login directory.
    public var legacyLaunchAgents: [URL]
    /// launchctl is injectable so the app's launch and quit lifecycle can be exercised in tests.
    public var launchctl: URL

    public init(bundledFlock: URL?, installedFlock: URL = FlockPaths.flockBinary, launchAgent: URL = Installation.defaultLaunchAgent, legacyLaunchAgents: [URL] = [], launchctl: URL = URL(fileURLWithPath: "/bin/launchctl")) {
        self.bundledFlock = bundledFlock
        self.installedFlock = installedFlock
        self.launchAgent = launchAgent
        self.legacyLaunchAgents = legacyLaunchAgents
        self.launchctl = launchctl
    }

    /// The installation of the running app.
    public static var current: Installation {
        let binDir = Bundle.main.executableURL?.deletingLastPathComponent()
        let bundledDevez = binDir?.appendingPathComponent("devez")
        if let bundledDevez, FileManager.default.isExecutableFile(atPath: bundledDevez.path) {
            return Installation(bundledFlock: bundledDevez, legacyLaunchAgents: legacyLaunchAgents)
        }
        let bundledFlock = binDir?.appendingPathComponent("flock")
        return Installation(bundledFlock: bundledFlock.flatMap { FileManager.default.isExecutableFile(atPath: $0.path) ? $0 : nil }, legacyLaunchAgents: legacyLaunchAgents)
    }

    public static var defaultLaunchAgent: URL {
        FlockPaths.root.appendingPathComponent("launchd/dev.devez.daemon.plist")
    }

    public static var legacyLaunchAgents: [URL] {
        let agents = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents")
        return [agents.appendingPathComponent("dev.devez.daemon.plist"),
                agents.appendingPathComponent("dev.flock.daemon.plist")]
    }

    private var existingLaunchAgent: URL? {
        ([launchAgent] + legacyLaunchAgents).first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// The CLI and an agent plist are installed; the daemon starts when DevEz opens.
    public var isSetUp: Bool {
        FileManager.default.fileExists(atPath: installedFlock.path) && existingLaunchAgent != nil
    }

    /// Flock isn't set up for this user yet, and this app can do it.
    public var needsSetup: Bool { bundledFlock != nil && !isSetUp }

    private var launchDomain: String { "gui/\(getuid())" }
    private var launchTarget: String { launchDomain + "/" + (existingLaunchAgent ?? launchAgent).deletingPathExtension().lastPathComponent }
    private func isUnloaded(_ state: Result) -> Bool {
        !state.ok && (state.output.isEmpty || state.output.contains("Could not find service"))
    }

    /// Reopening the app starts its already installed daemon without repeating privileged setup.
    public func startDaemon() async -> Result {
        if let bundledFlock,
           !FileManager.default.fileExists(atPath: launchAgent.path),
           legacyLaunchAgents.contains(where: { FileManager.default.fileExists(atPath: $0.path) }) {
            let migration = await Self.run(bundledFlock, ["install", "--migrate-agent-only"])
            guard migration.ok else { return migration }
        }
        guard isSetUp else { return Result(ok: false, output: "DevEz is not set up yet — run `devez install`.") }
        if (await Self.run(launchctl, ["print", launchTarget])).ok {
            return Result(ok: true, output: "", status: 0)
        }
        let agent = existingLaunchAgent ?? launchAgent
        var result = await Self.run(launchctl, ["bootstrap", launchDomain, agent.path])
        // bootout can release a job shortly after returning; launchd reports EIO until then.
        for _ in 0..<20 where !result.ok && result.output.contains("Input/output error") {
            try? await Task.sleep(for: .milliseconds(250))
            result = await Self.run(launchctl, ["bootstrap", launchDomain, agent.path])
        }
        return result
    }

    /// Unloading launchd's KeepAlive job lets the daemon shut down its managed services.
    public func stopDaemon() async -> Result {
        let state = await Self.run(launchctl, ["print", launchTarget])
        if !state.ok {
            return isUnloaded(state) ? Result(ok: true, output: "", status: 0) : state
        }
        let result = await Self.run(launchctl, ["bootout", launchTarget])
        guard result.ok else { return result }
        // launchctl may return before the job has actually left the domain.
        for _ in 0..<40 {
            let state = await Self.run(launchctl, ["print", launchTarget])
            if isUnloaded(state) {
                return result
            }
            if !state.ok { return state }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return Result(ok: false, output: "DevEz's background service did not stop within 10 seconds.")
    }

    /// The installed CLI should be replaced by the bundled one: it differs, and the installed one is
    /// what this app installed last time (`recorded`, or nothing is recorded yet). A CLI installed
    /// by hand from another build is left alone.
    public func needsUpdate(recorded: String?) -> Bool {
        guard let bundledFlock, isSetUp else { return false }
        let installed = Self.hash(installedFlock)
        if installed == Self.hash(bundledFlock) {
            return false
        }
        return recorded?.isEmpty ?? true || recorded == installed
    }

    /// An older installed DevEz CLI may predate the app's start/stop commands. That CLI must be
    /// upgraded even if it was installed by hand, or the app could open without starting its sites
    /// and could not stop its services on Quit.
    public func needsLifecycleUpgrade() async -> Bool {
        guard bundledFlock != nil, isSetUp else { return false }
        let result = await Self.run(installedFlock, ["start", "--help"])
        return !result.ok && result.output.contains("unknown command")
    }

    /// SHA-256 of a file, hex; empty when it can't be read.
    public static func hash(_ url: URL) -> String {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return "" }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Output of a CLI run.
    public struct Result: Sendable, Equatable {
        public var ok: Bool
        public var output: String
        /// The CLI's exit status.
        public var status: Int32

        public init(ok: Bool, output: String, status: Int32 = 1) {
            self.ok = ok
            self.output = output
            self.status = status
        }

        /// The password dialog was cancelled: flock exits with exitDeclined (internal/cli/exitcodes.go).
        public var permissionDeclined: Bool { status == 4 }
    }

    /// Runs `flock install` from the bundled CLI, passing each output line to onLine.
    public func install(onLine: (@Sendable (String) -> Void)? = nil) async -> Result {
        guard let bundledFlock else {
            return Result(ok: false, output: "This build of DevEz has no bundled CLI — run `devez install` in a terminal.")
        }
        return await Self.run(bundledFlock, ["install"], onLine: onLine)
    }

    /// Another program on one of Flock's ports, or answering for the TLD (`flock conflicts --json`).
    /// The first setup waits until it is quit.
    public struct Conflict: Decodable, Sendable, Equatable, Hashable {
        public var port: Int?
        /// The resolver file another program set up for the TLD.
        public var file: String?
        /// What Flock needs the port for: "HTTP", "*.test DNS".
        public var service: String
        /// "Herd (nginx-arm64, pid 812)".
        public var holder: String
        /// What to quit: "Herd", or the program when no app is known.
        public var app: String
        /// "quit Herd", "run `brew services stop nginx`".
        public var hint: String?
        public var message: String

        public init(port: Int? = nil, file: String? = nil, service: String, holder: String, app: String, hint: String? = nil, message: String = "") {
            self.port = port
            self.file = file
            self.service = service
            self.holder = holder
            self.app = app
            self.hint = hint
            self.message = message
        }
    }

    /// One app to quit and what it is in the way of.
    public struct ConflictingApp: Sendable, Equatable, Identifiable {
        public var app: String
        public var hint: String?
        public var conflicts: [Conflict]
        public var id: String { app }

        /// "Quit Herd", "Run `brew services stop nginx`".
        public var title: String {
            guard let hint, let first = hint.first else { return String(localized: "app.conflict.quit \(app)") }
            return first.uppercased() + hint.dropFirst()
        }

        /// "It uses port 80 (HTTP) and port 443 (HTTPS), and answers for *.test."
        public var detail: String {
            let holder = conflicts.first?.holder ?? app
            let ports = Self.joined(conflicts.compactMap { c in c.port.map { String(localized: "app.conflict.port \(String($0)) \(c.service)") } })
            let dns = conflicts.first(where: { $0.file != nil }).map { "\($0.service.replacingOccurrences(of: " DNS", with: "")) (\($0.file!))" }
            let text = switch (ports.isEmpty, dns) {
            case (false, let dns?): String(localized: "app.uses_and_answers_for \(holder) \(ports) \(dns)")
            case (false, nil): String(localized: "app.program_uses_ports \(holder) \(ports)")
            case (true, let dns?): String(localized: "app.answers_for \(holder) \(dns)")
            case (true, nil): "\(holder)."
            }
            return text.prefix(1).uppercased() + text.dropFirst()
        }

        private static func joined(_ items: [String]) -> String {
            items.count < 2 ? items.joined() : String(localized: "common.list.and \(items.dropLast().joined(separator: ", ")) \(items.last!)")
        }
    }

    /// The conflicts grouped by the app to quit, in the order they were found.
    public static func group(_ conflicts: [Conflict]) -> [ConflictingApp] {
        var apps: [ConflictingApp] = []
        for c in conflicts {
            if let i = apps.firstIndex(where: { $0.app == c.app }) {
                apps[i].conflicts.append(c)
            } else {
                apps.append(ConflictingApp(app: c.app, hint: c.hint, conflicts: [c]))
            }
        }
        return apps
    }

    /// Asks the bundled CLI which other programs use Flock's ports. Empty when there are none, and
    /// when the check itself fails: `flock install` checks again and reports them.
    public func conflicts() async -> [Conflict] {
        guard let bundledFlock else { return [] }
        let result = await Self.run(bundledFlock, ["conflicts", "--json"])
        struct Response: Decodable { var conflicts: [Conflict] }
        guard result.ok, let response = try? FlockJSON.decoder().decode(Response.self, from: Data(result.output.utf8)) else {
            return []
        }
        return response.conflicts
    }

    /// The CLI to uninstall with: the bundled one, else the installed one.
    public var uninstaller: URL? {
        bundledFlock ?? (FileManager.default.isExecutableFile(atPath: installedFlock.path) ? installedFlock : nil)
    }

    /// Runs a flock command without a terminal (stdin is /dev/null, so it asks for the administrator
    /// password with macOS' dialog), streaming stdout and stderr line by line.
    public static func run(_ binary: URL, _ arguments: [String], onLine: (@Sendable (String) -> Void)? = nil) async -> Result {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = binary
            process.arguments = arguments
            process.standardInput = FileHandle.nullDevice
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe

            let collector = LineCollector(onLine: onLine)
            pipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                    collector.finish()
                } else {
                    collector.append(data)
                }
            }
            process.terminationHandler = { process in
                // Wait for the pipe to drain: the handler sees end-of-file once the CLI's output is read.
                collector.waitUntilFinished()
                continuation.resume(returning: Result(ok: process.terminationStatus == 0, output: collector.output, status: process.terminationStatus))
            }
            do {
                try process.run()
            } catch {
                pipe.fileHandleForReading.readabilityHandler = nil
                continuation.resume(returning: Result(ok: false, output: String(localized: "app.could_not_run \(binary.path) \(error.localizedDescription)")))
            }
        }
    }
}

/// Splits streamed output into lines; called from the pipe's and the process' threads.
private final class LineCollector: @unchecked Sendable {
    private let lock = NSCondition()
    private var buffer = Data()
    private var text = ""
    private var finished = false
    private let onLine: (@Sendable (String) -> Void)?

    init(onLine: (@Sendable (String) -> Void)?) {
        self.onLine = onLine
    }

    func append(_ data: Data) {
        lock.lock()
        buffer.append(data)
        var lines: [String] = []
        while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
            lines.append(String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self))
            buffer.removeSubrange(buffer.startIndex...newline)
        }
        lines.forEach { text += $0 + "\n" }
        lock.unlock()
        lines.forEach { onLine?($0) }
    }

    func finish() {
        lock.lock()
        var last: String?
        if !buffer.isEmpty {
            last = String(decoding: buffer, as: UTF8.self)
            text += last!
            buffer.removeAll()
        }
        finished = true
        lock.broadcast()
        lock.unlock()
        if let last {
            onLine?(last)
        }
    }

    func waitUntilFinished() {
        lock.lock()
        // A child that left the pipe open (a daemon it started) must not hold the result forever.
        let deadline = Date().addingTimeInterval(5)
        while !finished, lock.wait(until: deadline) {}
        lock.unlock()
    }

    var output: String {
        lock.lock()
        defer { lock.unlock() }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
