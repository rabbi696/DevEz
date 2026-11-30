import FlockKit
import SwiftUI

/// The panes of the Settings window, in sidebar order.
enum SettingsPane: String, CaseIterable, Identifiable {
    case home, sites, php, node, services, mail, dumps, debugger, ai, general, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: "Home"
        case .sites: "Sites"
        case .php: "PHP"
        case .node: "Node"
        case .services: "Services"
        case .mail: "Mail"
        case .dumps: "Dumps"
        case .debugger: "Debugger"
        case .ai: "AI"
        case .general: "General"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .home: "house.fill"
        case .sites: "globe"
        case .php: "chevron.left.forwardslash.chevron.right"
        case .node: "hexagon.fill"
        case .services: "server.rack"
        case .mail: "envelope.fill"
        case .dumps: "ladybug.fill"
        case .debugger: "ant.fill"
        case .ai: "sparkles"
        case .general: "gearshape.fill"
        case .about: "info"
        }
    }

    var color: Color {
        switch self {
        case .home: DevEzTheme.violet
        case .sites: Color.flockMark
        case .php: .indigo
        case .node: .green
        case .services: .orange
        case .mail: .cyan
        case .dumps: .pink
        case .debugger: .red
        case .ai: .purple
        case .general: .gray
        case .about: .secondary
        }
    }
}

/// Settings: a sidebar of panes and the selected pane on the right.
/// Modern macOS styling with brand header, categorized groups, and bottom privacy card.
struct SettingsWindow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    private var pane: SettingsPane {
        get { model.settingsPane }
        nonmutating set { model.settingsPane = newValue }
    }

    var body: some View {
        let store = model.settings

        HStack(spacing: 0) {
            VStack(spacing: 0) {
                SidebarBrandHeader()
                    .padding(.top, 50) // clear native traffic lights
                    .padding(.horizontal, 20)
                    .padding(.bottom, 24)

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        sidebarGroup("Workspace", items: [.home, .sites])
                        sidebarGroup("Tools", items: [.php, .node, .services, .mail, .dumps, .debugger, .ai])
                        sidebarGroup("Settings", items: [.general, .about])
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 4)
                }
                .frame(maxHeight: .infinity)
                .layoutPriority(-1)

                // Bottom privacy & tunnel status card
                SidebarStatusCard()
                    .padding(12)
                    .layoutPriority(1)
            }
            .frame(width: 244)
            .background {
                DevEzTheme.sidebar
                    .overlay(alignment: .bottomLeading) {
                        Circle()
                            .fill(DevEzTheme.violet.opacity(0.22))
                            .frame(width: 300, height: 300)
                            .blur(radius: 90)
                            .offset(x: -130, y: 115)
                    }
                    .clipped()
            }

            VStack(spacing: 0) {
                topbar
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                // The daemon's buttons here (Start, Restart) report through the model; "not running"
                // is already what the pane shows.
                SettingsError(message: (store.error == model.error ? nil : store.error) ?? model.actionError) {
                    store.error = nil
                    model.actionError = nil
                }
            }
            .background(DevEzTheme.canvas)
        }
        .tint(Color.flockMark)
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 940, minHeight: 620)
        .task {
            store.isVisible = true
            await store.refresh()
        }
        .onDisappear { store.isVisible = false }
    }

    private func sidebarGroup(_ title: String, items: [SettingsPane]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(.white.opacity(0.45))
                .padding(.horizontal, 12)
                .padding(.bottom, 5)
            ForEach(items) { item in
                sidebarRow(item, badge: item == .sites
                    ? (model.status?.sites.topLevel.count ?? 0) + (model.status?.proxies.count ?? 0)
                    : 0)
            }
        }
    }

    private var topbar: some View {
        HStack {
            Text("WORKSPACE")
                .foregroundStyle(.secondary)
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.tertiary)
            Text(pane.title)
                .foregroundStyle(.primary)
            Spacer()
            Pill(text: model.isRunning ? (model.isDegraded ? "Needs attention" : "Services running") : "Services stopped",
                 dot: model.isRunning ? (model.isDegraded ? Color.pending : Color.live) : Color.secondary)
        }
        .font(.system(size: 10.5, weight: .semibold))
        .tracking(0.45)
        .padding(.leading, 26)
        .padding(.trailing, 24)
        .padding(.top, 38)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity)
    }

    private func sidebarRow(_ item: SettingsPane, badge: Int = 0) -> some View {
        Button { pane = item } label: {
            HStack(spacing: 10) {
                Image(systemName: item.symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(pane == item ? Color.white : Color.white.opacity(0.72))
                    .frame(width: 20)
                Text(item.title)
                    .font(.system(size: 13.5, weight: pane == item ? .semibold : .medium))
                    .foregroundStyle(.white.opacity(pane == item ? 1 : 0.84))
                Spacer(minLength: 0)
                if badge > 0 {
                    Text("\(badge)")
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.17), in: Capsule())
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if pane == item {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(LinearGradient(colors: [DevEzTheme.indigo, DevEzTheme.violet],
                                             startPoint: .leading, endPoint: .trailing))
                }
            }
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityAddTraits(pane == item ? .isSelected : [])
    }

    @ViewBuilder
    private var content: some View {
        if model.status == nil, pane != .about, pane != .home {
            if model.needsSetup {
                ContentUnavailableView {
                    Label { Text("DevEz isn't set up yet") } icon: { LogoMark(size: 44) }
                } description: {
                    Text("Set DevEz up to run your sites and change its settings.")
                } actions: {
                    Button("Set Up DevEz…") { openWindow.activating(WindowID.setup) }
                }
            } else {
                ContentUnavailableView {
                    Label { Text("DevEz is not running") } icon: { LogoMark(size: 44) }
                } description: {
                    Text(model.error ?? "Start the daemon to change its settings.")
                } actions: {
                    Button("Start DevEz") { Task { await model.start() } }
                        .disabled(model.isRestarting)
                }
            }
        } else {
            switch pane {
            case .home: HomePane()
            case .general: GeneralPane()
            case .sites: SitesPane()
            case .php: PHPPane()
            case .node: NodePane()
            case .services: ServicesPane()
            case .mail: MailPane()
            case .dumps: DumpsPane()
            case .debugger: DebuggerPane()
            case .ai: AIPane()
            case .about: AboutPane()
            }
        }
    }
}
