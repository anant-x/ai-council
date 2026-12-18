import AppKit
import SwiftUI
import WebKit
import Darwin

final class EngineController: ObservableObject {
    static let shared = EngineController()
    @Published private(set) var url: URL?
    @Published private(set) var failure: String?
    var activeSession = false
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
        guard url == nil else { return }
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
            url = candidate
            buffer.removeAll()
            return
        }
        if buffer.count > 8192 { buffer.removeAll() }
    }

    private func releasePipes() {
        output?.fileHandleForReading.readabilityHandler = nil
        errors?.fileHandleForReading.readabilityHandler = nil
        output = nil; errors = nil
    }

    func stop() {
        let child = process
        process = nil
        url = nil
        activeSession = false
        // The Python desktop engine terminates its owned CLI process groups on SIGTERM.
        if let child = child, child.isRunning { child.terminate() }
        releasePipes()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        EngineController.shared.start()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard EngineController.shared.activeSession else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "A council session is still running."
        alert.informativeText = "Quitting stops the local engine. Remote requests already sent may still finish and may be billed. Saved replies will remain in history."
        alert.addButton(withTitle: "Keep running")
        alert.addButton(withTitle: "Quit AI Council")
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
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
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate, WKScriptMessageHandler {
        let url: URL
        init(url: URL) { self.url = url }

        func local(_ candidate: URL?) -> Bool {
            guard let candidate = candidate else { return false }
            return candidate.scheme == url.scheme && candidate.host == url.host && candidate.port == url.port
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "councilActivity", message.frameInfo.isMainFrame,
                  local(message.frameInfo.request.url), let active = message.body as? Bool else { return }
            EngineController.shared.activeSession = active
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
    var body: some View {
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
        }.frame(minWidth: 780, minHeight: 590)
    }
}

@main
struct AICouncilApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var engine = EngineController.shared
    var body: some Scene {
        Window("AI Council", id: "main") {
            CouncilRoot(engine: engine)
        }
        .defaultSize(width: 1270, height: 820)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}
