import AppKit
import SwiftUI
import WebKit
import Darwin

final class EngineController: ObservableObject {
    static let shared = EngineController()
    @Published private(set) var url: URL?
    @Published private(set) var failure: String?
    var activeSession = false
    @Published private(set) var healthSummary = "Engine starting…"
    @Published private(set) var backupSummary = "Backup status unavailable"
    @Published private(set) var healthWarning: String?
    private var candidateURL: URL?
    private var healthKey = ""
    private var heartbeat: Timer?
    private var lastHealth: Date?
    private var healthRequestInFlight = false
    private var ownedActive = 0
    private let session = URLSession(configuration: .ephemeral)
    var hasActiveOrUnknownSessions: Bool {
        guard process != nil else { return false }
        guard let lastHealth, Date().timeIntervalSince(lastHealth) < 12 else { return true }
        return ownedActive > 0 || activeSession
    }
    private var process: Process?
    private var output: Pipe?
    private var errors: Pipe?
    private var buffer = Data()

    func start() {
        guard process == nil else { return }
        url = nil
        failure = nil
        activeSession = false
        buffer = Data()
        candidateURL = nil; healthWarning = nil; lastHealth = nil; ownedActive = 0
        healthSummary = "Engine starting…"; backupSummary = "Backup status unavailable"
        healthRequestInFlight = false
        healthKey = UUID().uuidString + UUID().uuidString
        guard let exe = Bundle.main.resourceURL?.appendingPathComponent("engine/council-engine"),
              FileManager.default.isExecutableFile(atPath: exe.path) else {
            failure = "The bundled Council engine is missing. Reinstall the complete AI Council app."
            return
        }
        let child = Process()
        child.executableURL = exe
        child.arguments = ["serve", "--port", "0", "--no-open", "--desktop"]
        child.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        var env = ProcessInfo.processInfo.environment
        env["AI_COUNCIL_DESKTOP_PARENT"] = String(ProcessInfo.processInfo.processIdentifier)
        env["AI_COUNCIL_DESKTOP_HEALTH_KEY"] = healthKey
        // Finder/LaunchServices often supplies a much shorter PATH than a terminal.
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let paths = [env["PATH"] ?? "", "\(home)/.local/bin", "\(home)/.claude/local", "\(home)/.npm-global/bin", "\(home)/.cargo/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        env["PATH"] = paths.filter { !$0.isEmpty }.joined(separator: ":")
        child.environment = env
        let stdout = Pipe(), stderr = Pipe()
        output = stdout; errors = stderr
        child.standardOutput = stdout; child.standardError = stderr
        // Drain both pipes; never display arbitrary provider output or credentials in UI logs.
        stderr.fileHandleForReading.readabilityHandler = { handle in
            if handle.availableData.isEmpty { handle.readabilityHandler = nil }
        }
        stdout.fileHandleForReading.readabilityHandler = { [weak self, weak child] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            DispatchQueue.main.async {
                guard let self = self, let child = child, self.process === child else { return }
                self.consume(data)
            }
        }
        child.terminationHandler = { [weak self] stopped in
            DispatchQueue.main.async {
                guard let self = self, self.process === stopped else { return }
                self.releasePipes()
                self.heartbeat?.invalidate(); self.heartbeat = nil
                self.candidateURL = nil; self.lastHealth = nil
                self.healthSummary = "Engine stopped"
                self.process = nil
                self.url = nil
                self.activeSession = false
                self.failure = "The local engine stopped (exit \(stopped.terminationStatus)). Your saved sessions are still on disk. Restart the engine to continue."
            }
        }
        process = child
        do {
            try child.run()
            DispatchQueue.main.asyncAfter(deadline: .now() + 25) { [weak self, weak child] in
                guard let self = self, let child = child, self.process === child, self.url == nil else { return }
                self.stop()
                self.failure = "The local engine did not become ready. Check that the application was fully extracted, then try again."
            }
        } catch {
            stop()
            failure = "The local engine could not start. Reinstall the complete app, then try again."
        }
    }

    private func consume(_ data: Data) {
        guard candidateURL == nil else { return }
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 10) {
            let line = String(decoding: buffer[..<newline], as: UTF8.self)
            buffer.removeSubrange(...newline)
            let prefix = "AI Council: "
            guard line.hasPrefix(prefix),
                  let candidate = URL(string: String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)),
                  candidate.scheme == "http", candidate.host == "127.0.0.1",
                  let port = candidate.port, (1...65535).contains(port),
                  candidate.path == "/", candidate.user == nil, candidate.password == nil,
                  candidate.query == nil, candidate.fragment == nil else { continue }
            candidateURL = candidate
            refreshHealth()
            heartbeat = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.refreshHealth() }
            buffer.removeAll()
            return
        }
        if buffer.count > 8192 { buffer.removeAll() }
    }

    private func refreshHealth() {
        guard !healthRequestInFlight, let base = candidateURL, let child = process else { return }
        healthRequestInFlight = true
        var req = URLRequest(url: base.appendingPathComponent("native").appendingPathComponent("health"), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
        req.setValue(healthKey, forHTTPHeaderField: "X-Council-Health-Key")
        session.dataTask(with: req) { [weak self, weak child] data, response, _ in
            DispatchQueue.main.async {
                guard let self, let child, self.process === child, self.candidateURL == base else { return }
                self.healthRequestInFlight = false
                guard let data, (response as? HTTPURLResponse)?.statusCode == 200,
                      let info = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                      let version = info["version"] as? String,
                      version == (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String),
                      let active = info["active"] as? Int, (info["desktop"] as? Bool) == true else {
                    self.healthWarning = "Engine health check failed. Open Software & recovery to reconnect or restart."
                    self.healthSummary = "Engine health is unverified"
                    return
                }
                self.lastHealth = Date(); self.ownedActive = active; self.healthWarning = nil
                self.backupSummary = info["backup"] as? String ?? "Backup status unavailable"
                self.healthSummary = "Engine v\(version) · Online · \(active) active session(s)"
                if self.url == nil { self.url = base }
            }
        }.resume()
    }

    func prepareUpdate(_ completion: @escaping (Bool) -> Void) {
        guard let base = candidateURL, process != nil else { completion(false); return }
        var req = URLRequest(url: base.appendingPathComponent("native").appendingPathComponent("prepare-update"), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 18)
        req.httpMethod = "POST"
        req.setValue(healthKey, forHTTPHeaderField: "X-Council-Health-Key")
        session.dataTask(with: req) { data, response, _ in
            let result = data.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String:Any] }
            let ok = (response as? HTTPURLResponse)?.statusCode == 200 && (result?["ready"] as? Bool) == true
            DispatchQueue.main.async { completion(ok) }
        }.resume()
    }

    func confirmRestart() {
        let alert = NSAlert()
        alert.messageText = "Restart the local Council engine?"
        alert.informativeText = "Running requests will not automatically retry. Saved replies are retained; requests already sent may still be billed."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Restart")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        let child = process
        stop()
        if let child, child.isRunning {
            DispatchQueue.global().async { [weak self] in
                // Do not launch another owner while the old worker is still stopping.
                for _ in 0..<30 {
                    if !child.isRunning { break }
                    Thread.sleep(forTimeInterval: 0.1)
                }
                DispatchQueue.main.async {
                    guard let self else { return }
                    if child.isRunning {
                        self.failure = "The previous engine is still shutting down. Quit and reopen AI Council."
                    } else { self.start() }
                }
            }
        } else { start() }
    }

    private func releasePipes() {
        output?.fileHandleForReading.readabilityHandler = nil
        errors?.fileHandleForReading.readabilityHandler = nil
        output = nil; errors = nil
    }

    func stop() {
        let child = process
        heartbeat?.invalidate(); heartbeat = nil
        candidateURL = nil; lastHealth = nil; healthRequestInFlight = false
        process = nil
        url = nil
        activeSession = false
        // The Python desktop engine terminates its owned CLI process groups on SIGTERM.
        if let child = child, child.isRunning { child.terminate() }
        releasePipes()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        EngineController.shared.start()
        MacUpdates.shared.start()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let engine = EngineController.shared
        if engine.hasActiveOrUnknownSessions {
            let alert = NSAlert()
            alert.messageText = "A council session is active or engine state is unverified."
            alert.informativeText = MacUpdates.shared.pendingInstallation
                ? "Finish active sessions before applying the software update. If the engine is disconnected, use Software & recovery."
                : "Quitting stops the local engine. Remote requests already sent may still finish and may be billed. Saved replies remain in history."
            alert.addButton(withTitle: "Keep running")
            if MacUpdates.shared.pendingInstallation {
                alert.informativeText += " If you explicitly quit anyway, a request may be interrupted and a pre-update backup cannot be guaranteed."
            }
            alert.addButton(withTitle: "Quit anyway")
            return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
        }
        // When an update is staged, atomically prevent new runs and snapshot the DB
        // before Sparkle replaces the bundle. Never claim backup success on timeout.
        if MacUpdates.shared.pendingInstallation {
            engine.prepareUpdate { ok in
                if ok { sender.reply(toApplicationShouldTerminate: true) }
                else {
                    let alert = NSAlert()
                    alert.messageText = "Update was not prepared"
                    alert.informativeText = "A history backup could not be confirmed. Keep the app running and use Software & recovery, or explicitly quit despite the missing backup."
                    alert.addButton(withTitle: "Keep running")
                    alert.addButton(withTitle: "Quit anyway")
                    sender.reply(toApplicationShouldTerminate: alert.runModal() == .alertSecondButtonReturn)
                }
            }
            return .terminateLater
        }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        EngineController.shared.stop()
    }
}

struct CouncilWebView: NSViewRepresentable {
    let url: URL
    func makeCoordinator() -> Coordinator { Coordinator(url: url) }
    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.userContentController.add(context.coordinator, name: "councilActivity")
        configuration.userContentController.add(context.coordinator, name: "councilUpdateSettings")
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        web.allowsBackForwardNavigationGestures = false
        web.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
        return web
    }
    func updateNSView(_ web: WKWebView, context: Context) {}
    static func dismantleNSView(_ web: WKWebView, coordinator: Coordinator) {
        web.stopLoading()
        web.configuration.userContentController.removeScriptMessageHandler(forName: "councilActivity")
        web.configuration.userContentController.removeScriptMessageHandler(forName: "councilUpdateSettings")
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate, WKScriptMessageHandler {
        let url: URL
        init(url: URL) { self.url = url }

        func local(_ candidate: URL?) -> Bool {
            guard let candidate = candidate else { return false }
            return candidate.scheme == url.scheme && candidate.host == url.host && candidate.port == url.port
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, local(message.frameInfo.request.url) else { return }
            if message.name == "councilActivity", let active = message.body as? Bool {
                EngineController.shared.activeSession = active
            } else if message.name == "councilUpdateSettings", message.body as? String == "open" {
                Task { @MainActor in MacUpdates.shared.showSettings = true }
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let target = action.request.url
            if action.shouldPerformDownload,
               let target = target, target.scheme == "blob",
               target.absoluteString.hasPrefix("blob:\(url.absoluteString)") {
                decisionHandler(.download); return
            }
            guard local(target), action.targetFrame?.isMainFrame == true else {
                decisionHandler(.cancel); return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
            download.delegate = self
        }

        func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
            download.delegate = self
        }

        func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = suggestedFilename
            panel.canCreateDirectories = true
            panel.begin { answer in completionHandler(answer == .OK ? panel.url : nil) }
        }

        func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
            let alert = NSAlert()
            alert.messageText = "Transcript could not be exported."
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }

        func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
            let alert = NSAlert()
            alert.messageText = message
            alert.addButton(withTitle: "OK")
            if let window = webView.window {
                alert.beginSheetModal(for: window) { _ in completionHandler() }
            } else { alert.runModal(); completionHandler() }
        }

        func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
            let alert = NSAlert()
            alert.messageText = message
            alert.addButton(withTitle: "Continue")
            alert.addButton(withTitle: "Cancel")
            if let window = webView.window {
                alert.beginSheetModal(for: window) { result in completionHandler(result == .alertFirstButtonReturn) }
            } else { completionHandler(alert.runModal() == .alertFirstButtonReturn) }
        }

        func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
            let panel = NSOpenPanel()
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = parameters.allowsMultipleSelection
            if let window = webView.window {
                panel.beginSheetModal(for: window) { result in completionHandler(result == .OK ? panel.urls : nil) }
            } else { completionHandler(panel.runModal() == .OK ? panel.urls : nil) }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            guard (error as NSError).code != NSURLErrorCancelled else { return }
            // The engine may have died after its startup message. The controller also
            // reports process termination; allow a user-initiated retry if navigation fails.
            let alert = NSAlert()
            alert.messageText = "The Council dashboard could not be loaded."
            alert.informativeText = "Try reconnecting to the local engine."
            alert.addButton(withTitle: "Reconnect")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() == .alertFirstButtonReturn {
                webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
            }
        }
    }
}

struct CouncilRoot: View {
    @ObservedObject var engine: EngineController
    @ObservedObject var updates: MacUpdates
    var body: some View {
        VStack(spacing: 0) {
            if let warning = updates.installationWarning ?? engine.healthWarning {
                HStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
                    Text(warning).font(.caption).frame(maxWidth: .infinity, alignment: .leading)
                    Button("Software & recovery") { updates.showSettings = true }
                }.padding(10).background(Color(nsColor: .windowBackgroundColor))
            }
        Group {
            if let url = engine.url {
                CouncilWebView(url: url).id(url)
            } else {
                VStack(spacing: 18) {
                    Image(systemName: "circle.hexagongrid.fill")
                        .font(.system(size: 42, weight: .light))
                        .foregroundColor(.secondary)
                    Text("AI Council").font(.system(size: 30, weight: .regular, design: .serif))
                    if let failure = engine.failure {
                        Text(failure).multilineTextAlignment(.center).foregroundColor(.secondary).frame(maxWidth: 440)
                        Button("Restart engine") { engine.start() }.keyboardShortcut(.defaultAction)
                    } else {
                        ProgressView().controlSize(.small)
                        Text("Starting the local engine…").foregroundColor(.secondary)
                    }
                }.padding(40).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.frame(minWidth: 780, minHeight: 590)
        .sheet(isPresented: $updates.showSettings) { MacUpdateSettings(updates: updates, engine: engine) }
    }
}

@MainActor
struct AICouncilApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var engine = EngineController.shared
    @StateObject private var updates = MacUpdates.shared
    var body: some Scene {
        Window("AI Council", id: "main") {
            CouncilRoot(engine: engine, updates: updates)
        }
        .defaultSize(width: 1270, height: 820)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { updates.check() }.disabled(!updates.canCheck)
                Button("Software & Recovery…") { updates.showSettings = true }
            }
        }
    }
}

// The release runner can exercise the real native-to-bundled-engine handshake
// without opening a window or touching any normal user's database.
@main
struct CouncilEntry {
    @MainActor static func main() {
        guard CommandLine.arguments.contains("--native-smoke-test") else {
            AICouncilApp.main()
            return
        }
        guard ProcessInfo.processInfo.environment["AI_COUNCIL_HOME"] != nil else {
            fputs("Native smoke test requires an isolated AI_COUNCIL_HOME.\n", stderr)
            exit(1)
        }
        let engine = EngineController.shared
        engine.start()
        let deadline = Date().addingTimeInterval(30)
        while engine.url == nil && engine.failure == nil && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        guard engine.url != nil else {
            fputs("Native engine handshake failed: \(engine.failure ?? engine.healthSummary)\n", stderr)
            engine.stop()
            exit(1)
        }
        var prepared: Bool?
        engine.prepareUpdate { prepared = $0 }
        let backupDeadline = Date().addingTimeInterval(20)
        while prepared == nil && Date() < backupDeadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        engine.stop()
        guard prepared == true else {
            fputs("Native update preparation failed.\n", stderr)
            exit(1)
        }
        print("Native application handshake and authenticated backup preparation passed.")
    }
}
