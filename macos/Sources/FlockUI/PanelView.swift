import AppKit
import FlockKit
import SwiftUI

/// The menu bar panel: status, services, sites, toggles and window shortcuts.
struct PanelView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.flare.opacity(0.08))

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let version = model.updater.availableVersion {
                        updateRow(version)
                    }

                    if let message = model.actionError {
                        errorBanner(message)
                    }

                    // Before setup completes, a daemon that answers may still be incomplete.
                    if let status = model.status, !model.needsSetup {
                        if !status.warnings.isEmpty {
                            warnings(status.warnings)
                        }
                        overview(status)
                        services(status)
                            .panelCard()
                        sites(status.sites, proxies: status.proxies)
                            .panelCard()
                        toggles(status)
                            .panelCard()
                        shortcuts(status)
                    } else {
                        notRunning
                            .panelCard()
                    }
                }
                .padding(14)
            }
            .frame(maxHeight: 620)

            Divider()
            footer
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
        }
        .frame(width: 380)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { model.refreshSetup() }
    }

    /// Opens a window and closes the panel, which otherwise stays on top of it.
    private func open(_ id: String) {
        closePanel()
        openWindow.activating(id)
    }

    /// MenuBarExtra has no API to close its panel; while it is used, it is the key window.
    private func closePanel() {
        if let panel = NSApp.keyWindow as? NSPanel {
            panel.close()
        }
    }

    // MARK: Sections

    private var header: some View {
        HStack(spacing: 11) {
            DevEzBrandMark(size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text("DevEz").font(.system(size: 16, weight: .bold))
                Text(model.headline).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if model.isRestarting || model.isUpdating {
                ProgressView().controlSize(.small)
            } else {
                Pill(text: model.isRunning ? (model.isDegraded ? "Needs attention" : "Running") : "Stopped",
                     dot: model.isRunning ? (model.isDegraded ? Color.pending : Color.live) : Color.secondary)
            }
        }
    }

    private func overview(_ status: Status) -> some View {
        HStack(spacing: 0) {
            metric("Projects", value: status.sites.count + status.proxies.count, symbol: "globe")
            Divider().frame(height: 30)
            metric("Services", value: 1
                   + (status.dns.wildcard ? 1 : 0)
                   + (status.mail.isEmpty ? 0 : 1)
                   + (status.postgres != nil && status.processes.contains { $0.name == "postgres" && $0.up } ? 1 : 0)
                   + status.extras.filter(\.up).count
                   + status.processes.filter { $0.name.hasPrefix("php") && $0.up }.count,
                   symbol: "server.rack")
            Divider().frame(height: 30)
            metric("Tunnels", value: model.liveShareCount, symbol: "network")
        }
        .padding(.vertical, 12)
        .surface(radius: 12, highlighted: true)
    }

    private func metric(_ title: String, value: Int, symbol: String) -> some View {
        VStack(spacing: 3) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                Text(title)
            }
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(.secondary)
            Text("\(value)")
                .font(.system(size: 20, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity)
    }

    /// A newer version of DevEz; Update opens Sparkle's window to install it.
    private func updateRow(_ version: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.down.circle.fill").foregroundStyle(Color.accentColor)
            Text("DevEz \(version) is available").font(.callout)
            Spacer(minLength: 0)
            Button("Update") {
                closePanel()
                model.updater.checkForUpdates()
            }
            .controlSize(.small)
        }
        .padding(8)
        .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
    }

    /// The last failed action (restart, a toggle) until it is dismissed or an action succeeds.
    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.octagon.fill").foregroundStyle(.red)
            Text(message)
                .font(.caption)
                .textSelection(.enabled)
                .lineLimit(8)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button {
                model.actionError = nil
            } label: {
                Image(systemName: "xmark").font(.caption2.weight(.bold))
            }
            .buttonStyle(.borderless)
            .help("Dismiss")
        }
        .padding(8)
        .background(.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
    }

    private func warnings(_ warnings: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(warnings, id: \.self) { warning in
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func services(_ status: Status) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            SectionTitle("Services")
            ServiceRow(name: "Web", detail: "http :\(status.httpPort) · https :\(status.httpsPort)", up: true)
            if status.dns.wildcard {
                ServiceRow(name: "DNS", detail: "*.\(status.dns.tld)", up: true)
            } else if !status.dns.tld.isEmpty {
                ServiceRow(name: "DNS", detail: status.dns.wildcardProblem.isEmpty ? "*.\(status.dns.tld) doesn't resolve" : status.dns.wildcardProblem, up: false)
                    .help(status.dns.wildcardProblem)
            }
            ServiceRow(name: "Mail", detail: status.mail.isEmpty ? "stopped" : "smtp \(status.mail)", up: !status.mail.isEmpty)
            if let postgres = status.postgres {
                ServiceRow(name: "PostgreSQL", detail: postgres, up: status.processes.first { $0.name == "postgres" }?.up ?? false)
            }
            ForEach(status.extras) { extra in
                ServiceRow(name: extra.name, detail: extra.enabled ? "\(extra.version) on 127.0.0.1:\(extra.port)" : "stopped", up: extra.up)
            }
            notInstalled(status)
            ForEach(status.processes.filter { $0.name.hasPrefix("php") }) { process in
                ServiceRow(name: process.name, detail: processDetail(process), up: process.up)
            }
            ForEach(status.processes.filter { !$0.up && !$0.name.hasPrefix("php") }) { process in
                Text("\(process.name): \(process.lastError ?? "down")")
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .lineLimit(3)
            }
        }
    }

    /// Databases and caches are installed on request, from Settings → Services.
    @ViewBuilder
    private func notInstalled(_ status: Status) -> some View {
        if status.postgres == nil, status.extras.isEmpty {
            HStack(spacing: 6) {
                Circle().fill(Color.secondary.opacity(0.4)).frame(width: 7, height: 7)
                Text("No database or cache installed")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Install…") {
                    model.showSettings(.services, service: "postgres")
                    open(WindowID.settings)
                }
                .buttonStyle(.link)
                .font(.caption)
                .help("Opens Settings → Services")
            }
        }
    }

    private func processDetail(_ process: Status.Process) -> String {
        if !process.up {
            return process.lastError ?? "down"
        }
        return process.restarts > 0 ? "up (restarted \(process.restarts)×)" : "up"
    }

    private func sites(_ sites: [Status.Site], proxies: [Status.Proxy]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle("Sites")
            if sites.isEmpty && proxies.isEmpty {
                Text("No sites yet — run `devez link` or `devez park`.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                SiteList(sites: sites, proxies: proxies) { model.open($0) } openProxy: { proxy in
                    if let text = proxy.url, let url = URL(string: text) { NSWorkspace.shared.open(url) }
                }
            }
        }
    }

    private func toggles(_ status: Status) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(get: { status.xdebug }, set: { on in Task { await model.setXdebug(on) } })) {
                Label("Xdebug", systemImage: "ladybug")
            }
            Toggle(isOn: Binding(get: { status.dumps }, set: { on in Task { await model.setDumps(on) } })) {
                Label("Capture dumps & queries", systemImage: "tray.and.arrow.down")
            }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
    }

    private func shortcuts(_ status: Status) -> some View {
        HStack(spacing: 8) {
            ShortcutButton(title: "Mail", symbol: "envelope", count: status.mailCount) {
                open(WindowID.mail)
            }
            ShortcutButton(title: "Dumps", symbol: "ladybug.fill", count: status.dumpCount) {
                open(WindowID.dumps)
            }
            ShortcutButton(title: "Logs", symbol: "doc.text.magnifyingglass", count: nil) {
                open(WindowID.logs)
            }
        }
    }

    @ViewBuilder
    private var notRunning: some View {
        if model.needsSetup {
            VStack(alignment: .leading, spacing: 8) {
                Text("DevEz isn't set up on this Mac yet. Setup installs the daemon, puts php, composer and node on your PATH, and makes *.test sites work with trusted HTTPS.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Set Up DevEz…") {
                    open(WindowID.setup)
                }
                .buttonStyle(.borderedProminent)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text(model.isUpdating ? "Updating DevEz…" : model.error ?? "DevEz is not running")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Start DevEz") {
                    Task { await model.start() }
                }
                .disabled(model.isRestarting || model.isUpdating)
            }
        }
    }

    private var footer: some View {
        HStack {
            // Restart and Settings need the daemon; before setup, the setup window starts it.
            if !model.needsSetup {
                Button("Restart") {
                    Task { await model.restart() }
                }
                .disabled(model.isRestarting || model.isUpdating || !model.isRunning)
                Button("Settings…") {
                    model.showSettings(.general)
                    open(WindowID.settings)
                }
                .keyboardShortcut(",")
            }
            Spacer()
            Button("Quit DevEz") {
                NSApp.terminate(nil)
            }
            .help("Quit DevEz and stop its sites and services.")
        }
        .buttonStyle(.borderless)
        .font(.callout)
    }
}

private struct SectionTitle: View {
    let title: String

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        Text(title.uppercased())
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
    }
}

private extension View {
    func panelCard() -> some View {
        self
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .surface(radius: 12)
    }
}

private struct ServiceRow: View {
    let name: String
    let detail: String
    let up: Bool

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(up ? Color.green : Color.red)
                .frame(width: 7, height: 7)
            Text(name).font(.callout)
            Spacer()
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}

/// The panel sizes itself to its content's ideal size, and a ScrollView has none of its own, so
/// the list is as tall as its rows and scrolls past 240pt. A site's git worktrees are listed under
/// it once it's expanded.
private struct SiteList: View {
    let sites: [Status.Site]
    /// Proxies (`flock proxy`) follow the sites.
    var proxies: [Status.Proxy] = []
    let open: (Status.Site) -> Void
    var openProxy: (Status.Proxy) -> Void = { _ in }

    private let contentHeightState = State<CGFloat>(initialValue: 0)
    private var contentHeight: CGFloat {
        get { contentHeightState.wrappedValue }
        nonmutating set { contentHeightState.wrappedValue = newValue }
    }

    /// The sites whose worktrees are shown, by name, separated by newlines.
    @AppStorage("panel.expandedSites") private var expandedNames = ""

    private var expanded: Set<String> { Set(expandedNames.split(separator: "\n").map(String.init)) }

    private func toggle(_ name: String) {
        var names = expanded
        if names.remove(name) == nil { names.insert(name) }
        expandedNames = names.sorted().joined(separator: "\n")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(sites.topLevel) { site in
                    let worktrees = sites.worktrees(of: site.name)
                    let isExpanded = expanded.contains(site.name)
                    SiteRow(site: site, worktrees: worktrees.count, expanded: isExpanded, toggle: { toggle(site.name) }) { open(site) }
                    if isExpanded {
                        ForEach(worktrees) { worktree in
                            WorktreeRow(worktree: worktree) { open(worktree) }
                        }
                    }
                }
                ForEach(proxies) { proxy in
                    ProxyRow(proxy: proxy) { openProxy(proxy) }
                }
            }
        }
        .onScrollGeometryChange(for: CGFloat.self, of: \.contentSize.height) { _, height in
            contentHeight = height
        }
        .frame(height: min(contentHeight, 240))
    }
}

private struct SiteRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    let site: Status.Site
    /// How many git worktrees the site has, and whether they're shown under it.
    var worktrees = 0
    var expanded = false
    var toggle: () -> Void = {}
    let open: () -> Void

    private let isHoveredState = State<Bool>(initialValue: false)
    private var isHovered: Bool {
        get { isHoveredState.wrappedValue }
        nonmutating set { isHoveredState.wrappedValue = newValue }
    }

    var body: some View {
        HStack(spacing: 2) {
            siteButton
            tunnelControls

            if worktrees > 0 {
                // A button of its own: the row still opens the site.
                Button(action: toggle) {
                    HStack(spacing: 2) {
                        Text("\(worktrees)").font(.caption2.monospacedDigit())
                        Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 24, minHeight: 20)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(expanded ? "Hide its worktrees" : worktrees == 1 ? "Show its worktree" : "Show its \(worktrees) worktrees")
            }
        }
        .background(isHovered ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 5))
        .onHover { isHovered = $0 }
    }

    @ViewBuilder
    private var tunnelControls: some View {
        if let share = site.share {
            switch share.state {
            case .running:
                HStack(spacing: 2) {
                    Button {
                        if let urlStr = share.url, !urlStr.isEmpty {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(urlStr, forType: .string)
                        }
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .frame(width: 18, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Copy tunnel URL: \(share.url ?? "")")

                    Button {
                        Task {
                            await model.settings.perform { try await $0.stopShare(site: site.name) }
                            await model.refresh()
                        }
                    } label: {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                            .font(.caption2)
                            .foregroundStyle(Color.green)
                            .frame(width: 18, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Tunnel active: \(share.url ?? ""). Click to stop.")
                }
            case .building, .starting, .unknown:
                HStack(spacing: 4) {
                    ProgressView().controlSize(.mini)
                    Button {
                        Task {
                            await model.settings.perform { try await $0.stopShare(site: site.name) }
                            await model.refresh()
                        }
                    } label: {
                        Image(systemName: "xmark.circle")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .frame(width: 16, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(share.state == .building ? "Building assets… Click to cancel." : "Starting tunnel… Click to cancel.")
                }
            case .failed:
                Button {
                    Task {
                        await model.settings.perform { _ = try await $0.startShare(site: site.name, allow: [], debug: false) }
                        await model.refresh()
                    }
                } label: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(Color.orange)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Tunnel failed: \(share.error ?? "error"). Click to retry.")
            }
        } else {
            Button {
                Task {
                    await model.settings.perform { _ = try await $0.startShare(site: site.name, allow: [], debug: false) }
                    await model.refresh()
                }
            } label: {
                Image(systemName: "network")
                    .font(.caption2)
                    .foregroundStyle(isHovered ? Color.secondary : Color.clear)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Start Cloudflare tunnel for \(site.name)")
        }
    }

    private var siteButton: some View {
        Button(action: open) {
            HStack(spacing: 6) {
                Image(systemName: site.secured ? "lock.fill" : "globe")
                    .font(.caption)
                    .foregroundStyle(site.secured ? Color.green : Color.secondary)
                    .frame(width: 14)
                Text(site.domain).font(.callout)
                Spacer()
                if let problem = site.rowProblem {
                    ProblemIcon(text: problem)
                }
                if let dot = site.stateDot {
                    StateDot(color: dot.color).help(dot.help)
                }
                if site.debugging {
                    Label("Debugging", systemImage: "ladybug.fill")
                        .labelStyle(.iconOnly)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
                if site.shared {
                    Badge(text: "Shared", color: .green)
                        .help(site.share?.url ?? "")
                }
                if !site.isNode, site.server == .frankenphp {
                    Badge(text: site.worker == .octane ? "Octane" : "FrankenPHP", color: .secondary)
                }
                Text(site.isNode ? "Node.js \(site.node ?? "")" : "PHP \(site.php)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 3)
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(site.url == nil)
        .help(help)
        .contextMenu {
            Button("Open in Browser") {
                open()
            }
            Divider()
            if let share = site.share, share.state == .running {
                if let urlStr = share.url, !urlStr.isEmpty {
                    Button("Copy Tunnel URL") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(urlStr, forType: .string)
                    }
                    Button("Open Tunnel URL") {
                        if let url = URL(string: urlStr) {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
                Button("Stop Cloudflare Tunnel") {
                    Task {
                        await model.settings.perform { try await $0.stopShare(site: site.name) }
                        await model.refresh()
                    }
                }
            } else if let share = site.share, share.state == .starting || share.state == .building {
                Button("Starting Tunnel…") {}
                    .disabled(true)
                Button("Cancel Starting Tunnel") {
                    Task {
                        await model.settings.perform { try await $0.stopShare(site: site.name) }
                        await model.refresh()
                    }
                }
            } else {
                Button("Start Cloudflare Tunnel") {
                    Task {
                        await model.settings.perform { _ = try await $0.startShare(site: site.name, allow: [], debug: false) }
                        await model.refresh()
                    }
                }
            }
            Button("Manage Tunnel & QR Code…") {
                model.pendingSite = site.name
                model.showSettings(.sites)
                openWindow.activating(WindowID.settings)
            }
            Divider()
            Button("Open in TablePlus / DB") {
                let dbName = site.name.replacingOccurrences(of: "-", with: "_")
                if let dbURL = URL(string: "mysql://root:@127.0.0.1:3306/\(dbName)") {
                    NSWorkspace.shared.open(dbURL)
                }
            }
            Button("Reveal in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: site.path)])
            }
        }
    }

    /// The row's tooltip: where a site without a document root is fixed, else its address.
    private var help: String {
        if site.rootState == .notFound {
            return "No public/, www/, web/ or webroot/ with an index.php in \(site.path). Choose the document root in Settings → Sites."
        }
        return site.url ?? site.problem ?? site.path
    }
}

/// A proxy among the sites: its domain, and what answers at its upstream (the Node.js version when
/// it is one of Flock's) or that nothing does yet.
private struct ProxyRow: View {
    let proxy: Status.Proxy
    let open: () -> Void

    private let isHoveredState = State<Bool>(initialValue: false)
    private var isHovered: Bool {
        get { isHoveredState.wrappedValue }
        nonmutating set { isHoveredState.wrappedValue = newValue }
    }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 6) {
                Image(systemName: proxy.secured ? "lock.fill" : "globe")
                    .font(.caption)
                    .foregroundStyle(proxy.secured ? Color.green : Color.secondary)
                    .frame(width: 14)
                Text(proxy.domain).font(.callout)
                Spacer()
                if let problem = proxy.problem {
                    ProblemIcon(text: problem)
                }
                StateDot(color: proxy.stateDot.color).help(proxy.stateDot.help)
                Text(proxy.running ? proxy.server ?? "Running" : "Not running")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 3)
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(proxy.url == nil)
        .help(proxy.running ? "\(proxy.url ?? proxy.domain) → \(proxy.upstream)" : "Nothing answers at \(proxy.upstream). Start the server there.")
        .background(isHovered ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 5))
        .onHover { isHovered = $0 }
    }
}

/// A git worktree under its site: its branch, and how its setup goes.
private struct WorktreeRow: View {
    let worktree: Status.Site
    let open: () -> Void

    private let isHoveredState = State<Bool>(initialValue: false)
    private var isHovered: Bool {
        get { isHoveredState.wrappedValue }
        nonmutating set { isHoveredState.wrappedValue = newValue }
    }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 6) {
                Image(systemName: worktree.secured ? "lock.fill" : "globe")
                    .font(.caption2)
                    .foregroundStyle(worktree.secured ? Color.green : Color.secondary)
                    .frame(width: 14)
                VStack(alignment: .leading, spacing: 1) {
                    Text(worktree.worktreeLabel).font(.callout)
                    if let setup = worktree.worktree, setup.busy {
                        HStack(spacing: 4) {
                            ProgressView().controlSize(.mini)
                            Text(setup.step.isEmpty ? "Setting up…" : "\(setup.step.prefix(1).uppercased())\(setup.step.dropFirst())…")
                        }
                        .font(.caption2).foregroundStyle(.secondary)
                    } else if let setup = worktree.worktree, setup.state == .failed {
                        Text("Setup failed: \(setup.error ?? "see its log")").font(.caption2).foregroundStyle(.red)
                    } else if let problem = worktree.problem {
                        Text(problem).font(.caption2).foregroundStyle(.red)
                    }
                }
                Spacer()
                if let setup = worktree.worktree, !setup.database.isEmpty {
                    Badge(text: setup.dbMode == .fresh ? "Fresh DB" : "Own DB", color: .secondary)
                        .help("Its own database: \(setup.database)")
                }
            }
            .padding(.vertical, 2)
            .padding(.leading, 22)
            .padding(.trailing, 6)
            .background(isHovered ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(worktree.url == nil)
        .onHover { isHovered = $0 }
        .help(worktree.url ?? worktree.path)
        .contextMenu {
            Button("Open in Browser") {
                open()
            }
            Divider()
            Button("Open in TablePlus / DB") {
                let dbName = worktree.name.replacingOccurrences(of: "-", with: "_")
                if let dbURL = URL(string: "mysql://root:@127.0.0.1:3306/\(dbName)") {
                    NSWorkspace.shared.open(dbURL)
                }
            }
            Button("Reveal in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: worktree.path)])
            }
        }
    }
}

private struct ShortcutButton: View {
    let title: String
    let symbol: String
    let count: Int?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.title3)
                HStack(spacing: 3) {
                    Text(title)
                    if let count, count > 0 {
                        Text("\(count)")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 5)
                            .background(Color.accentColor.opacity(0.25), in: Capsule())
                    }
                }
                .font(.caption)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .buttonStyle(.bordered)
    }
}
