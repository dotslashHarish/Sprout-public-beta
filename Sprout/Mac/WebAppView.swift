#if os(macOS)
import AppKit
import SwiftUI
import WebKit

/// The Mac window shows the same Sprout interface as the website, served by the engine on this Mac.
/// Native pieces sit around it: the bank login opens in its own window and finishes by itself,
/// file uploads use the Mac file picker, and links to other sites open in your browser.
struct MacWebRoot: View {
    @EnvironmentObject var backend: Backend
    @EnvironmentObject var model: AppModel
    @StateObject private var web = WebController()

    var body: some View {
        ZStack {
            WebAppView(controller: web)
                .opacity(isRunning ? 1 : 0)
            switch backend.status {
            case .starting:
                VStack(spacing: 14) {
                    SproutLogo().frame(width: 56, height: 56)
                    ProgressView("Starting Sprout…")
                }
            case .failed(let msg):
                VStack(spacing: 14) {
                    SproutLogo().frame(width: 56, height: 56)
                    Text(msg).multilineTextAlignment(.center).frame(maxWidth: 420)
                    HStack {
                        Button("Try again") { Task { await backend.restart() } }
                        SettingsLink { Text("Open Settings") }
                    }
                }
                .padding()
            case .running:
                EmptyView()
            }
        }
        .onChange(of: isRunning) { _, running in if running { web.loadHome() } }
        .onAppear { if isRunning { web.loadHome() } }
        .sheet(item: $web.bankPopup) { popup in
            BankPopupSheet(popup: popup) { callback in
                web.bankPopup = nil
                if let callback { Task { await web.finishBankLogin(callback, model: model) } }
            }
        }
    }

    var isRunning: Bool { if case .running = backend.status { return true } else { return false } }
}

/// A bank login window opened by the page (window.open). Kept in a sheet so it stays with Sprout.
final class BankPopup: Identifiable {
    let id = UUID()
    let webView: WKWebView
    init(webView: WKWebView) { self.webView = webView }
}

@MainActor
final class WebController: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    @Published var bankPopup: BankPopup?
    let webView: WKWebView
    static let home = URL(string: "http://127.0.0.1:5173/")!

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.setValue(false, forKey: "drawsBackground")  // no white flash in dark mode
        webView.allowsBackForwardNavigationGestures = false
    }

    func loadHome() {
        if webView.url == nil || webView.url?.host != Self.home.host {
            webView.load(URLRequest(url: Self.home))
        } else {
            webView.reload()
        }
    }

    private func isCallback(_ u: URL) -> Bool {
        (u.host == "localhost" || u.host == "127.0.0.1") && u.path.hasSuffix("/api/enablebanking/callback")
    }

    private func isSprout(_ u: URL) -> Bool {
        (u.host == "127.0.0.1" || u.host == "localhost") && u.port == 5173
    }

    // Main page: keep Sprout's own pages here; open other sites in the default browser.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard let u = action.request.url else { decisionHandler(.allow); return }
        if webView === self.webView {
            if isSprout(u) || u.scheme == "about" || u.scheme == "blob" || u.scheme == "data" {
                decisionHandler(.allow)
            } else {
                decisionHandler(.cancel)
                NSWorkspace.shared.open(u)
            }
            return
        }
        // Bank popup: catch the return to Sprout's callback address.
        if isCallback(u) {
            decisionHandler(.cancel)
            NotificationCenter.default.post(name: .sproutBankCallback, object: u)
            return
        }
        decisionHandler(.allow)
    }

    // window.open from the page (the bank login): show it in a Sprout sheet.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        let popup = WKWebView(frame: .zero, configuration: configuration)
        popup.navigationDelegate = self
        popup.uiDelegate = self
        bankPopup = BankPopup(webView: popup)
        return popup
    }

    func webViewDidClose(_ webView: WKWebView) {
        if bankPopup?.webView === webView { bankPopup = nil }
    }

    // <input type="file"> for CSV import.
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.commaSeparatedText, .plainText]
        panel.message = "Choose a CSV export of your bank transactions"
        completionHandler(panel.runModal() == .OK ? panel.urls : nil)
    }

    func finishBankLogin(_ callback: URL, model: AppModel) async {
        do {
            let r: FinishResult = try await model.api.send("POST", "api/eb/finish", body: ["url": callback.absoluteString])
            model.message = "Connected \(r.bank): \(r.sync.added) transactions imported"
        } catch {
            model.message = error.localizedDescription
        }
        webView.reload()
        await model.refresh()
    }
}

extension Notification.Name { static let sproutBankCallback = Notification.Name("sproutBankCallback") }

struct WebAppView: NSViewRepresentable {
    let controller: WebController
    func makeNSView(context: Context) -> WKWebView { controller.webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

struct BankPopupSheet: View {
    let popup: BankPopup
    let done: (URL?) -> Void
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Log in at your bank").font(.headline)
                Spacer()
                Button("Cancel") { done(nil) }
            }
            .padding(12)
            Divider()
            PopupHost(webView: popup.webView)
        }
        .frame(minWidth: 520, idealWidth: 620, minHeight: 640, idealHeight: 760)
        .onReceive(NotificationCenter.default.publisher(for: .sproutBankCallback)) { note in
            done(note.object as? URL)
        }
    }
}

struct PopupHost: NSViewRepresentable {
    let webView: WKWebView
    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
#endif
