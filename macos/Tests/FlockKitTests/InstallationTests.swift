import Foundation
import Testing
@testable import FlockKit

@Suite struct InstallationTests {
    private let dir: URL

    init() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("flock-installation-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    private func file(_ name: String, _ contents: String) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try Data(contents.utf8).write(to: url)
        return url
    }

    @Test func daemonPlistIsOutsideAutomaticallyLoadedLoginAgents() {
        let expected = FlockPaths.root.appendingPathComponent("launchd/dev.devez.daemon.plist")
        #expect(Installation.defaultLaunchAgent == expected)
    }

    @Test func oldLoginAgentStillCountsAsSetupBeforeMigration() throws {
        let installed = try file("installed-cli", "")
        let old = try file("dev.devez.daemon.plist", "")
        let manual = dir.appendingPathComponent("launchd/dev.devez.daemon.plist")
        let installation = Installation(bundledFlock: nil, installedFlock: installed,
                                        launchAgent: manual, legacyLaunchAgents: [old])
        #expect(installation.isSetUp)
    }

    @Test func quitUsesTheNewAgentAfterMigrationWhileAppIsOpen() async throws {
        let installed = try file("installed-cli", "")
        let old = try file("dev.flock.daemon.plist", "")
        let manual = dir.appendingPathComponent("launchd/dev.devez.daemon.plist")
        let launchctl = try file("launchctl", """
        #!/bin/sh
        cd "$(dirname "$0")"
        echo "$1 $2 $3" >> calls
        case "$1" in
          print) test -f loaded ;;
          bootstrap) touch loaded ;;
          bootout) rm loaded ;;
          *) exit 2 ;;
        esac
        """)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: launchctl.path)
        let installation = Installation(bundledFlock: nil, installedFlock: installed,
                                        launchAgent: manual, legacyLaunchAgents: [old], launchctl: launchctl)
        #expect((await installation.startDaemon()).ok)
        try FileManager.default.createDirectory(at: manual.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: manual)
        try FileManager.default.removeItem(at: old)
        #expect((await installation.stopDaemon()).ok)
        let calls = try String(contentsOf: dir.appendingPathComponent("calls"), encoding: .utf8)
        #expect(calls.contains("bootstrap gui/\(getuid()) \(old.path)"))
        #expect(calls.contains("bootout gui/\(getuid())/dev.devez.daemon"))
    }

    @Test func openingMigratesTheOldAgentWithoutReplacingInstalledCLI() async throws {
        let old = try file("dev.devez.daemon.plist", "")
        let manual = dir.appendingPathComponent("launchd/dev.devez.daemon.plist")
        let installed = try file("installed-cli", "custom CLI")
        let bundled = try file("bundled-cli", """
        #!/bin/sh
        cd "$(dirname "$0")"
        echo "$@" > migration-args
        mkdir -p launchd
        touch launchd/dev.devez.daemon.plist
        rm dev.devez.daemon.plist
        """)
        let launchctl = try file("launchctl", """
        #!/bin/sh
        cd "$(dirname "$0")"
        case "$1" in
          print) exit 113 ;;
          bootstrap) echo "$3" > bootstrap-path ;;
          *) exit 2 ;;
        esac
        """)
        for executable in [bundled, launchctl] {
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        }
        let installation = Installation(bundledFlock: bundled, installedFlock: installed,
                                        launchAgent: manual, legacyLaunchAgents: [old], launchctl: launchctl)
        #expect((await installation.startDaemon()).ok)
        #expect(try String(contentsOf: dir.appendingPathComponent("migration-args"), encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines) == "install --migrate-agent-only")
        #expect(try String(contentsOf: installed, encoding: .utf8) == "custom CLI")
        #expect(try String(contentsOf: dir.appendingPathComponent("bootstrap-path"), encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines) == manual.path)
    }

    @Test func needsSetupOnlyWithABundledCLI() throws {
        let missing = dir.appendingPathComponent("missing")
        let bundled = try file("bundled", "v2")
        #expect(Installation(bundledFlock: bundled, installedFlock: missing, launchAgent: missing).needsSetup)
        #expect(!Installation(bundledFlock: nil, installedFlock: missing, launchAgent: missing).needsSetup)

        let installed = try file("installed", "v2")
        let agent = try file("agent.plist", "")
        let setUp = Installation(bundledFlock: bundled, installedFlock: installed, launchAgent: agent)
        #expect(setUp.isSetUp && !setUp.needsSetup)
        // The CLI alone isn't enough: without the LaunchAgent nothing starts the daemon.
        #expect(Installation(bundledFlock: bundled, installedFlock: installed, launchAgent: missing).needsSetup)
    }

    @Test func updatesOnlyWhatThisAppInstalled() throws {
        let bundled = try file("bundled", "v2")
        let installed = try file("installed", "v1")
        let agent = try file("agent.plist", "")
        let installation = Installation(bundledFlock: bundled, installedFlock: installed, launchAgent: agent)
        let v1 = Installation.hash(installed)

        #expect(installation.needsUpdate(recorded: nil))
        #expect(installation.needsUpdate(recorded: v1))
        // Installed by hand from another build since: left alone.
        #expect(!installation.needsUpdate(recorded: Installation.hash(bundled) + "x"))

        try Data("v2".utf8).write(to: installed)
        #expect(!installation.needsUpdate(recorded: v1))
        #expect(!Installation(bundledFlock: nil, installedFlock: installed, launchAgent: agent).needsUpdate(recorded: nil))
    }

    @Test func upgradesAnOldCLIThatCannotStartOrStopTheDaemon() async throws {
        let bundled = try file("bundled", "new CLI")
        let installed = try file("installed", "#!/bin/sh\necho 'Error: unknown command \"start\" for \"devez\"' >&2\nexit 1\n")
        let agent = try file("agent.plist", "")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: installed.path)
        let installation = Installation(bundledFlock: bundled, installedFlock: installed, launchAgent: agent)
        #expect(!installation.needsUpdate(recorded: "custom CLI"))
        #expect(await installation.needsLifecycleUpgrade())

        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: installed)
        #expect(!(await installation.needsLifecycleUpgrade()))
    }

    @Test func runStreamsOutputAndReportsFailures() async throws {
        let script = try file("flock", "#!/bin/sh\necho \"✓ first $1\"\necho second >&2\nprintf 'no newline'\nexit 3\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

        let lines = Lines()
        let result = await Installation.run(script, ["install"]) { lines.add($0) }
        #expect(!result.ok)
        #expect(result.status == 3)
        #expect(!result.permissionDeclined)
        #expect(result.output == "✓ first install\nsecond\nno newline")
        #expect(lines.all == ["✓ first install", "second", "no newline"])

        let declined = Installation.Result(ok: false, output: "Error: privileged setup: administrator permission was declined", status: 4)
        #expect(declined.permissionDeclined)

        // The message alone, without the exit status, is a failure: the apps don't match the text.
        let failed = Installation.Result(ok: false, output: "Error: privileged setup: administrator permission was declined", status: 1)
        #expect(!failed.permissionDeclined)
    }

    @Test func quittingUnloadsTheDaemonAndReopeningStartsIt() async throws {
        let agent = try file("dev.flock.daemon.plist", "")
        let installed = try file("installed-cli", "")
        let launchctl = try file("launchctl", """
        #!/bin/sh
        cd "$(dirname "$0")"
        echo "$1 $2 $3" >> calls
        case "$1" in
          print)
            if test -f stopping; then
              count=$(cat stopping-count)
              count=$((count + 1))
              echo "$count" > stopping-count
              if test "$count" -ge 3; then rm loaded stopping; fi
            fi
            test -f loaded ;;
          bootstrap) touch loaded ;;
          bootout) echo 0 > stopping-count; touch stopping ;;
          *) exit 2 ;;
        esac
        """)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: launchctl.path)
        let installation = Installation(bundledFlock: nil, installedFlock: installed, launchAgent: agent, launchctl: launchctl)

        #expect((await installation.startDaemon()).ok)
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("loaded").path))
        #expect((await installation.startDaemon()).ok)
        #expect((await installation.stopDaemon()).ok)
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("loaded").path))
        #expect((await installation.stopDaemon()).ok)

        let calls = try String(contentsOf: dir.appendingPathComponent("calls"), encoding: .utf8)
        #expect(calls.components(separatedBy: "bootstrap ").count - 1 == 1)
        #expect(calls.components(separatedBy: "bootout ").count - 1 == 1)
        #expect(calls.contains("dev.flock.daemon"))
    }

    @Test func quitReportsLaunchctlErrors() async throws {
        let agent = try file("agent.plist", "")
        let installed = try file("installed", "")
        let launchctl = try file("broken-launchctl", "#!/bin/sh\necho 'Permission denied' >&2\nexit 1\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: launchctl.path)
        let installation = Installation(bundledFlock: nil, installedFlock: installed, launchAgent: agent, launchctl: launchctl)
        let result = await installation.stopDaemon()
        #expect(!result.ok)
        #expect(result.output.contains("Permission denied"))
    }
}

private final class Lines: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func add(_ line: String) { lock.withLock { lines.append(line) } }
    var all: [String] { lock.withLock { lines } }
}

@Test func decodesAndGroupsConflicts() throws {
    struct Response: Decodable { var conflicts: [Installation.Conflict] }
    let response = try FlockJSON.decoder().decode(Response.self, from: Data("""
    {"conflicts":[
      {"port":80,"service":"HTTP","holder":"Herd (nginx-arm64, pid 812)","app":"Herd","hint":"quit Herd","message":"port 80 (HTTP) is used by Herd"},
      {"port":2525,"service":"mail","holder":"Homebrew (mailpit, pid 9)","app":"Homebrew's mailpit","hint":"run `brew services stop mailpit`","message":"…"},
      {"port":443,"service":"HTTPS","holder":"Herd (nginx-arm64, pid 812)","app":"Herd","hint":"quit Herd","message":"…"},
      {"file":"/etc/resolver/test","service":"*.test DNS","holder":"Herd (dnsmasq, pid 40)","app":"Herd","hint":"quit Herd","message":"…"},
      {"port":53531,"service":"app API","holder":"another program","app":"the other program","message":"…"}
    ]}
    """.utf8))

    let apps = Installation.group(response.conflicts)
    #expect(apps.map(\.app) == ["Herd", "Homebrew's mailpit", "the other program"])
    #expect(apps[0].title == "Quit Herd")
    #expect(apps[0].detail == "App.uses_and_answers_for Herd (nginx-arm64, pid 812) common.list.and app.conflict.port 80 HTTP app.conflict.port 443 HTTPS *.test (/etc/resolver/test)")
    #expect(apps[1].title == "Run `brew services stop mailpit`")
    #expect(apps[2].title == "app.conflict.quit the other program")
    #expect(apps[2].detail == "App.program_uses_ports another program app.conflict.port 53531 app API")
}
