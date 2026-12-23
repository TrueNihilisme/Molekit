import SwiftUI
import AppKit

/// Full Disk Access. macOS (TCC) hides folders such as ~/Library/Safari, Mail and other apps'
/// containers from apps without it; Mole runs inside Molekit, so it silently skips them.
/// There is no public API to ask for the status, so we try to read a folder macOS protects.
@MainActor
final class PermissionModel: ObservableObject {
    @Published var hasFullDiskAccess = true
    /// The instructions stay open next to System Settings until access is there or they are closed.
    @Published var showSteps = false
    private var observer: NSObjectProtocol?

    init() {
        check()
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.check() }
        }
    }

    func check() {
        if DemoShots.isActive { hasFullDiskAccess = true; return }   // screenshots show the normal state
        let home = NSHomeDirectory()
        let probes = ["/Library/Safari", "/Library/Mail"].map { home + $0 }
            .filter { FileManager.default.fileExists(atPath: $0) }
        // No protected folder to test: assume access rather than nag.
        guard !probes.isEmpty else { hasFullDiskAccess = true; return }
        hasFullDiskAccess = probes.contains { (try? FileManager.default.contentsOfDirectory(atPath: $0)) != nil }
        if hasFullDiskAccess { showSteps = false }
    }

    /// Since macOS 27.3 the link opens only the top of Privacy & Security, and granting access
    /// takes several confirmations, so the banner has to spell the way out.
    static let opensTopLevelOnly = ProcessInfo.processInfo.isOperatingSystemAtLeast(
        OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0))

    /// Button names as System Settings shows them: in the language of macOS, not of Molekit.
    enum SystemLabel: Int {
        case fullDiskAccess, bypass, turnOn, quitNow
        var text: String {
            let ukrainian = Locale.preferredLanguages.first?.hasPrefix("uk") == true
            let names = ukrainian
                ? ["Повний доступ до диска", "Обхід системних захистів", "Увімкнути повний доступ до диска", "Завершити зараз"]
                : ["Full Disk Access", "Bypass System Protections", "Turn On Full Disk Access", "Quit Now"]
            return names[rawValue]
        }
    }

    /// System Settings → Privacy & Security → Full Disk Access
    /// (pane and anchor IDs checked in /System/Library/ExtensionKit/Extensions/SecurityPrivacyExtension.appex).
    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }
}

struct FullDiskAccessBanner: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var model: PermissionModel
    private let amber = Color(hex: 0xF2C46B)

    var body: some View {
        if !model.hasFullDiskAccess {
            HStack(spacing: 12) {
                Image(systemName: "lock.shield").font(.ui(18, .semibold)).foregroundStyle(amber)
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.t("fda.title")).font(.ui(13, .bold)).foregroundStyle(amber)
                    Text(app.t("fda.body")).font(.ui(12)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button(app.t("fda.open")) {
                    model.showSteps = true
                    PermissionModel.openSettings()
                }
                .buttonStyle(GhostButtonStyle())
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .glassCard(radius: 14, highlighted: amber)
            // Floats over the screen below, so the layout does not jump.
            .overlay {
                GeometryReader { geo in
                    if model.showSteps {
                        steps.frame(width: geo.size.width).fixedSize(horizontal: false, vertical: true)
                            .offset(y: geo.size.height + 8)
                    }
                }
            }
            .zIndex(10)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    private var stepTexts: [String] {
        let access = PermissionModel.SystemLabel.fullDiskAccess.text
        guard PermissionModel.opensTopLevelOnly else {
            return [app.t("fda.old.1", access), app.t("fda.step.remove"), app.t("fda.step.add"), app.t("fda.old.4")]
        }
        return [app.t("fda.step.find", access), app.t("fda.step.remove"), app.t("fda.step.add"),
                app.t("fda.step.bypass", PermissionModel.SystemLabel.bypass.text),
                app.t("fda.step.turnOn", PermissionModel.SystemLabel.turnOn.text),
                app.t("fda.step.quit", PermissionModel.SystemLabel.quitNow.text)]
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(app.t("fda.steps.title")).font(.ui(14, .bold))
                Spacer()
                Button { model.showSteps = false } label: { Image(systemName: "xmark").font(.ui(12, .bold)) }
                    .buttonStyle(.plain).foregroundStyle(Theme.secondary)
                    .accessibilityLabel(app.t("term.close"))
            }
            ForEach(Array(stepTexts.enumerated()), id: \.offset) { index, text in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(index + 1)").font(.ui(13, .heavy)).foregroundStyle(Theme.accent).frame(width: 14)
                    Text(text).font(.ui(13)).foregroundStyle(Theme.text.opacity(0.9)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(hex: 0x131D2E)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(amber.opacity(0.5), lineWidth: 1))
        .shadow(color: .black.opacity(0.5), radius: 24, y: 10)
    }
}
