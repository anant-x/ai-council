import AppKit
import Foundation
import SwiftUI
import Sparkle

@MainActor
final class MacUpdates: NSObject, ObservableObject, SPUUpdaterDelegate {
    static let shared = MacUpdates()
    static let feed = "https://raw.githubusercontent.com/anant-x/ai-council/mac-updates/appcast.xml"
    @Published var showSettings = false
    @Published private(set) var status = "Not initialized"
    @Published private(set) var installationWarning: String?
    @Published private(set) var configured = false
    @Published private(set) var canCheck = false
    @Published private(set) var automaticChecks = false
    @Published private(set) var automaticDownloads = false
    @Published private(set) var pendingInstallation = false
    @Published private(set) var lastCheck: Date?
    private var controller: SPUStandardUpdaterController?
    private var checkObservation: NSKeyValueObservation?

    var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown" }
    var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "Unknown" }
    var bundlePath: String { Bundle.main.bundleURL.resolvingSymlinksInPath().path }

    func start() {
        let path = bundlePath
        let userApps = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path
        if path.contains("/AppTranslocation/") {
            installationWarning = "macOS is running a temporary, translocated copy. Quit AI Council, move the original app to Applications, and reopen it there. Updates are disabled for this copy."
        } else if !(path.hasPrefix("/Applications/") || path.hasPrefix(userApps + "/")) {
            installationWarning = "Move AI Council to Applications and reopen it there to receive updates. The current copy remains usable."
        } else {
            installationWarning = nil
        }
        let publicKey = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
        let feed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String ?? ""
        configured = Data(base64Encoded: publicKey)?.count == 32 && feed == Self.feed
        if let _ = installationWarning {
            status = "Installation location needs attention"
            return
        }
        guard configured else {
            status = "Release signing not configured in this build"
            return
        }
        guard controller == nil else { refresh(); return }
        let c = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
        controller = c
        checkObservation = c.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor in self?.refresh() }
        }
        c.startUpdater()
        status = "Signed update service initialized"
        refresh()
        // Sparkle owns the daily schedule, including updates staged for next quit.
    }

    func refresh() {
        guard let updater = controller?.updater else { return }
        canCheck = installationWarning == nil && updater.canCheckForUpdates
        automaticChecks = updater.automaticallyChecksForUpdates
        automaticDownloads = updater.automaticallyDownloadsUpdates
        lastCheck = updater.lastUpdateCheckDate
    }

    func check() {
        refresh()
        guard canCheck, let controller else { return }
        status = "Checking the signed stable feed…"
        controller.checkForUpdates(nil)
        refresh()
    }

    func setChecks(_ enabled: Bool) {
        controller?.updater.automaticallyChecksForUpdates = enabled
        refresh()
    }

    func setDownloads(_ enabled: Bool) {
        controller?.updater.automaticallyDownloadsUpdates = enabled
        refresh()
    }

    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        pendingInstallation = true
        status = "Verified update ready. Installs when the app quits."
        refresh()
        // Let Sparkle manage its lifecycle; the app delegate protects active sessions and backs up data.
        return false
    }
    func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
        pendingInstallation = true
        status = "Installing verified update"
    }
    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        if let error {
            status = error.localizedDescription
        } else if !pendingInstallation {
            status = "Update check finished"
        }
        refresh()
    }

    func openApplications() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications", isDirectory: true))
    }
    func revealCurrentCopy() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }
    func previousReleases() {
        if let url = URL(string: "https://github.com/anant-x/ai-council/releases") { NSWorkspace.shared.open(url) }
    }
    func openBackups() {
        let home = ProcessInfo.processInfo.environment["AI_COUNCIL_HOME"] ?? "~/.ai-council"
        let folder = URL(fileURLWithPath: (home as NSString).expandingTildeInPath).appendingPathComponent("backups", isDirectory: true)
        if FileManager.default.fileExists(atPath: folder.path) {
            NSWorkspace.shared.open(folder)
        } else {
            let alert = NSAlert()
            alert.messageText = "No history backups yet"
            alert.informativeText = "A private snapshot is made when a newer version starts with existing history, and before a prepared update."
            alert.runModal()
        }
    }
}

struct MacUpdateSettings: View {
    @ObservedObject var updates: MacUpdates
    @ObservedObject var engine: EngineController
    private let heartbeat = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Software & recovery").font(.title2.weight(.semibold))
                    Text("AI Council \(updates.version) · Build \(updates.build)").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { updates.showSettings = false }.keyboardShortcut(.cancelAction)
            }
            if let warning = updates.installationWarning {
                Label(warning, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                HStack { Button("Open Applications") { updates.openApplications() }; Button("Reveal running copy") { updates.revealCurrentCopy() } }
            }
            GroupBox("Installed application") {
                VStack(alignment: .leading, spacing: 8) {
                    Text(updates.bundlePath).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    HStack { Text(updates.status).foregroundStyle(.secondary); Spacer(); Button("Check for Updates…") { updates.check() }.disabled(!updates.canCheck) }
                    if let date = updates.lastCheck { Text("Last checked: \(date.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(.secondary) }
                    if !updates.configured {
                        Text("This build cannot authenticate updates. Install a release built with the project's signing key; unsigned updates are never installed.").font(.caption)
                    }
                    Toggle("Automatically check for updates", isOn: Binding(get: { updates.automaticChecks }, set: { updates.setChecks($0) })).disabled(!updates.configured || updates.installationWarning != nil)
                    Toggle("Automatically download and install verified updates on quit", isOn: Binding(get: { updates.automaticDownloads }, set: { updates.setDownloads($0) })).disabled(!updates.configured || updates.installationWarning != nil)
                    if updates.pendingInstallation {
                        Text("An update is staged. Finish active sessions before quitting.").font(.caption).foregroundStyle(.green)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(5)
            }
            GroupBox("Engine health") {
                VStack(alignment: .leading, spacing: 8) {
                    Text(engine.healthSummary).textSelection(.enabled)
                    Text(engine.backupSummary).font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button("Restart engine…") { engine.confirmRestart() }
                        Button("Open history backups") { updates.openBackups() }
                        Button("Previous releases") { updates.previousReleases() }
                    }
                    Text("Restarting never retries paid requests automatically. Previous app versions can be manually restored; backups remain separate.").font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(5)
            }
        }.padding(24).frame(width: 620).onAppear { updates.refresh() }.onReceive(heartbeat) { _ in updates.refresh() }
    }
}
