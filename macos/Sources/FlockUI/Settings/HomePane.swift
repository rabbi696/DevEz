import AppKit
import FlockKit
import SwiftUI

/// A landing page for the existing local environment. Actions lead to the same panes and
/// commands used elsewhere in the app; the dashboard does not keep separate project state.
struct HomePane: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    private var sites: [Status.Site] { model.status?.sites.topLevel ?? [] }
    private var proxies: [Status.Proxy] { model.status?.proxies ?? [] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                pageHeader
                hero
                metrics
                HStack(alignment: .top, spacing: 18) {
                    sitesCard
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    VStack(spacing: 18) {
                        quickActions
                        environmentCard
                    }
                    .frame(width: 270)
                }
            }
            .padding(.horizontal, 26)
            .padding(.top, 12)
            .padding(.bottom, 28)
        }
    }

    private var pageHeader: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Home")
                    .font(.system(size: 31, weight: .bold, design: .rounded))
                Text("Everything running on your Mac, at a glance.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button {
                for url in SettingsStore.chooseDirectories(prompt: "Add", multiple: false) {
                    Task { await model.settings.perform { _ = try await $0.linkSite(path: url.path) } }
                }
            } label: {
                Label("Add Site", systemImage: "plus")
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 5)
            }
            .buttonStyle(.borderedProminent)
            .tint(DevEzTheme.violet)
            .controlSize(.large)
            .disabled(!model.isRunning)
        }
    }

    private var hero: some View {
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 11) {
                Label(model.isRunning ? "LOCAL WORKSPACE ONLINE" : "LOCAL WORKSPACE STOPPED",
                      systemImage: model.isRunning ? "circle.fill" : "pause.circle.fill")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.1)
                    .foregroundStyle(model.isRunning ? Color(red: 0.49, green: 0.96, blue: 0.68) : .white.opacity(0.72))
                Text(model.isRunning ? "Build locally. Move quickly." : "Ready when you are.")
                    .font(.system(size: 25, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text(model.isRunning
                     ? "Your sites, PHP runtimes, and services are available on this Mac."
                     : "Open DevEz to start your local sites and services.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button {
                        if model.isRunning {
                            model.showSettings(.sites)
                        } else {
                            Task { await model.start() }
                        }
                    } label: {
                        Text(model.isRunning ? "Browse Sites" : "Start DevEz")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(DevEzTheme.indigo)
                            .padding(.horizontal, 15)
                            .padding(.vertical, 9)
                            .background(.white, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .disabled(model.isRestarting || model.isUpdating)
                    if model.isRunning {
                        Button { openWindow.activating(WindowID.logs) } label: {
                            Text("View Logs")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 15)
                                .padding(.vertical, 9)
                                .background(.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.25)))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.left.forwardslash.chevron.right")
                .font(.system(size: 73, weight: .ultraLight))
                .foregroundStyle(.white.opacity(0.22))
                .frame(width: 120)
                .accessibilityHidden(true)
        }
        .padding(22)
        .frame(maxWidth: .infinity, minHeight: 152, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.10, green: 0.13, blue: 0.29),
                                              DevEzTheme.indigo, DevEzTheme.violet],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(alignment: .topTrailing) {
                    Circle()
                        .strokeBorder(.white.opacity(0.12), lineWidth: 1)
                        .frame(width: 230, height: 230)
                        .offset(x: 45, y: -125)
                        .clipped()
                }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var metrics: some View {
        HStack(spacing: 14) {
            metric(title: "Sites & proxies", value: sites.count + proxies.count,
                   detail: "Configured projects", symbol: "globe", color: DevEzTheme.violet)
            metric(title: "Processes", value: model.status?.processes.filter(\.up).count ?? 0,
                   detail: "Running locally", symbol: "server.rack", color: Color(red: 0.17, green: 0.51, blue: 0.94))
            metric(title: "Live tunnels", value: model.liveShareCount,
                   detail: model.liveShareCount == 0 ? "Private by default" : "Shared with Cloudflare",
                   symbol: "network", color: Color.live)
        }
    }

    private func metric(title: String, value: Int, detail: String, symbol: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 38, height: 38)
                .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 11.5, weight: .semibold))
                Text("\(value)")
                    .font(.system(size: 25, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text(detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(15)
        .frame(maxWidth: .infinity, minHeight: 98, alignment: .topLeading)
        .surface(radius: 15)
    }

    private var sitesCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label("Your sites", systemImage: "globe")
                    .font(.system(size: 15, weight: .bold))
                Spacer()
                Button("View all", systemImage: "arrow.right") { model.showSettings(.sites) }
                    .labelStyle(.titleAndIcon)
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DevEzTheme.violet)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 15)

            Divider().padding(.horizontal, 16)
            if sites.isEmpty && proxies.isEmpty {
                ContentUnavailableView("No sites yet", systemImage: "folder.badge.plus",
                                       description: Text("Add a project folder to start serving it locally."))
                    .frame(maxWidth: .infinity, minHeight: 210)
            } else {
                ForEach(Array(sites.prefix(5))) { site in
                    siteRow(site)
                    Divider().padding(.leading, 58)
                }
                ForEach(Array(proxies.prefix(max(0, 5 - sites.count)))) { proxy in
                    proxyRow(proxy)
                    Divider().padding(.leading, 58)
                }
            }
        }
        .surface(radius: 16)
    }

    private func siteRow(_ site: Status.Site) -> some View {
        HStack(spacing: 11) {
            Image(systemName: site.problem == nil ? (site.secured ? "lock.shield.fill" : "globe") : "exclamationmark.triangle.fill")
                .font(.system(size: 15))
                .foregroundStyle(site.problem == nil ? Color.live : Color.pending)
                .frame(width: 31, height: 31)
                .background((site.problem == nil ? Color.live : Color.pending).opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 9))
            Button {
                model.pendingSite = site.name
                model.showSettings(.sites)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(site.name).font(.system(size: 12.5, weight: .semibold))
                    Text(site.domain).font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            Text(site.isNode ? "Node" : "PHP \(site.php)")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
            Button { model.open(site) } label: {
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(.borderless)
            .disabled(site.url == nil)
            .help("Open \(site.domain) in your browser")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func proxyRow(_ proxy: Status.Proxy) -> some View {
        HStack(spacing: 11) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 15))
                .foregroundStyle(DevEzTheme.violet)
                .frame(width: 31, height: 31)
                .background(DevEzTheme.violet.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
            Button {
                model.pendingSite = proxy.name
                model.showSettings(.sites)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(proxy.name).font(.system(size: 12.5, weight: .semibold))
                    Text(proxy.domain).font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            Text("Proxy").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
            Button {
                if let value = proxy.url, let url = URL(string: value) { NSWorkspace.shared.open(url) }
            } label: {
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(.borderless)
            .disabled(proxy.url == nil)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var quickActions: some View {
        VStack(alignment: .leading, spacing: 3) {
            Label("Quick actions", systemImage: "bolt.fill")
                .font(.system(size: 15, weight: .bold))
                .padding(.bottom, 8)
            action("Manage sites", symbol: "globe", color: DevEzTheme.violet) { model.showSettings(.sites) }
            action("PHP versions", symbol: "chevron.left.forwardslash.chevron.right", color: .indigo) { model.showSettings(.php) }
            action("Service catalog", symbol: "server.rack", color: .orange) { model.showSettings(.services) }
            action("Open logs", symbol: "text.alignleft", color: .cyan) { openWindow.activating(WindowID.logs) }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(radius: 16)
    }

    private func action(_ title: String, symbol: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(color)
                    .frame(width: 26, height: 26)
                    .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                Text(title).font(.system(size: 11.5, weight: .semibold))
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(color.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
    }

    private var environmentCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            Label("Environment", systemImage: "waveform.path.ecg")
                .font(.system(size: 15, weight: .bold))
            statusLine("DNS", value: model.status?.dns.wildcard == true ? "*.\(model.status?.dns.tld ?? "test") ready" : "Stopped",
                       ok: model.status?.dns.wildcard == true)
            statusLine("HTTPS", value: model.status.map { ":\($0.httpsPort)" } ?? "Stopped", ok: model.isRunning)
            statusLine("Mail", value: model.status?.mail.isEmpty == false ? "Listening" : "Stopped",
                       ok: model.status?.mail.isEmpty == false)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(radius: 16)
    }

    private func statusLine(_ title: String, value: String, ok: Bool) -> some View {
        HStack(spacing: 6) {
            Circle().fill(ok ? Color.live : Color.secondary.opacity(0.5)).frame(width: 6, height: 6)
            Text(title).font(.system(size: 11.5, weight: .medium))
            Spacer(minLength: 4)
            Text(value).font(.system(size: 10.5)).foregroundStyle(.secondary)
        }
    }
}
