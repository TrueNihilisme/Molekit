import SwiftUI

@main
struct MolekitApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var app = AppModel()

    init() { Fonts.register() }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .frame(minWidth: 1180, minHeight: 760)
                .preferredColorScheme(.dark)
                .onAppear {
                    delegate.app = app
                    if DemoShots.isActive { DemoShots.run(app) }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1240, height: 800)
    }
}

/// Closing the window quits Molekit. When it kept running without a window, opening it again
/// did not bring the window back (macOS 27.3).
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var app: AppModel?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Cleaning is stopped first and a purge may finish, so Mole's whitelist is put back before the app is gone.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let app, app.isRemoving else { return .terminateNow }
        app.clean.stop()
        Task {
            while app.isRemoving { try? await Task.sleep(for: .milliseconds(100)) }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

struct RootView: View {
    @EnvironmentObject var app: AppModel

    var body: some View {
        // GeometryReader pins the layout to the window: a screen taller than the window
        // can never grow the root and shift the sidebar.
        GeometryReader { geo in
            layout.frame(width: geo.size.width, height: geo.size.height, alignment: .top)
        }
        .ignoresSafeArea(.container, edges: .top)
    }

    private var layout: some View {
        HStack(alignment: .top, spacing: 0) {
            SidebarView()
            ZStack {
                if app.cli == nil && !DemoShots.isActive {
                    MissingMoleView()
                } else {
                    content
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .clipped()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(Theme.text)
        .background {
            ZStack {
                Theme.backdrop
                LinearGradient(colors: [Color(hex: 0x16202F).opacity(0.55), Color(hex: 0x0B111D).opacity(0.7)], startPoint: .top, endPoint: .bottom)
            }
            .ignoresSafeArea()
        }
        .ignoresSafeArea(.container, edges: .top)
    }

    @ViewBuilder private var content: some View {
        switch app.tab {
        case .clean: CleanView(model: app.clean)
        case .overview: OverviewView(status: app.status, clean: app.clean, purge: app.purge, history: app.history)
        case .tools:
            switch app.toolScreen {
            case .purge?: PurgeView(model: app.purge)
            case .uninstall?: UninstallView(tools: app.tools)
            case .optimize?: OptimizeView(tools: app.tools)
            case .slim?: SlimView(tools: app.tools)
            case .installer?: InstallerView(tools: app.tools)
            case nil: ToolsView(tools: app.tools, purge: app.purge)
            }
        case .disk: DiskView(model: app.disk)
        case .status: StatusView(model: app.status)
        case .history: HistoryView(model: app.history)
        }
    }
}
