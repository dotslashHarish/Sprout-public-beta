#if os(macOS)
import AppKit
import SwiftUI
import WebKit

// MARK: Banks (connect once on the Mac; the bank login runs inside the app)

struct BanksView: View {
    @EnvironmentObject var model: AppModel
    @State private var banks: [BankOption] = []
    @State private var filter = ""
    @State private var selected: BankOption?
    @State private var loginURL: URL?
    @State private var status = ""
    @State private var busy = false

    var body: some View {
        Form {
            Section("Connected accounts") {
                let accounts = model.state?.ebAccounts ?? []
                if accounts.isEmpty { Text("No bank connected yet.").foregroundStyle(.secondary) }
                ForEach(accounts) { a in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(a.bank ?? "Bank") · \(a.name ?? "Account") ··\(a.ibanEnd ?? "")").font(.body.weight(.medium))
                            if a.expired == true {
                                Text("Access expired. Log in again below to keep syncing.").font(.caption).foregroundStyle(Theme.bad)
                            } else if let e = a.lastError {
                                Text(e).font(.caption).foregroundStyle(Theme.bad)
                            } else {
                                Text("Last synced \(a.lastSync?.replacingOccurrences(of: "T", with: " ") ?? "never")\(a.validUntil.map { " · access until \(Dates.short($0))" } ?? "")")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button("Disconnect", role: .destructive) {
                            Task { await model.perform("Disconnected") { let _: OK = try await model.api.send("DELETE", "api/eb/accounts/\(a.uid)") } }
                        }
                    }
                }
                if !accounts.isEmpty {
                    Button("Sync now") { Task { await model.syncBank() } }
                }
            }
            Section {
                TextField("Search your bank, e.g. Sparkasse, ING, N26", text: $filter)
                List(banks.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) }, selection: $selected) { b in
                    Text(b.name).tag(b)
                }
                .frame(minHeight: 180)
                HStack {
                    Button(busy ? "Opening…" : "Log in at \(selected?.name ?? "my bank")") { Task { await startLogin() } }
                        .buttonStyle(.ink)
                        .disabled(selected == nil || busy)
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
            } header: { Text("Connect a bank") } footer: {
                Text("You log in once. Access lasts up to 180 days, and Sprout syncs every 6 hours while your Mac is on.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Banks")
        .task { await loadBanks() }
        .sheet(item: $loginURL) { url in
            BankLoginSheet(url: url) { callback in
                loginURL = nil
                guard let callback else { status = "Login cancelled."; return }
                Task { await finish(callback) }
            }
        }
    }

    func loadBanks() async {
        guard model.state?.ebConfigured == true else { status = "Enable Banking isn't set up. Add ENABLEBANKING_APP_ID to campus-cash/.env and put enablebanking.pem next to app.py."; return }
        do { banks = try await model.api.get("api/eb/banks", query: ["country": "DE"]) }
        catch { status = error.localizedDescription }
    }

    func startLogin() async {
        guard let bank = selected else { return }
        busy = true; defer { busy = false }
        do {
            let r: URLResponseBody = try await model.api.send("POST", "api/eb/start", body: ["bank": bank.name])
            loginURL = URL(string: r.url)
        } catch { status = error.localizedDescription }
    }

    func finish(_ callback: URL) async {
        status = "Connecting and importing…"
        do {
            let r: FinishResult = try await model.api.send("POST", "api/eb/finish", body: ["url": callback.absoluteString])
            status = "Connected \(r.bank): \(r.accounts) account(s), \(r.sync.added) transactions imported."
            await model.refresh()
        } catch { status = error.localizedDescription }
    }
}

extension URL: @retroactive Identifiable { public var id: String { absoluteString } }

/// The bank's login page inside Sprout. When the bank sends the browser back to Sprout's
/// callback address we catch it here, so there's nothing to copy and paste.
struct BankLoginSheet: View {
    let url: URL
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
            BankWebView(url: url, onCallback: { done($0) })
        }
        .frame(minWidth: 520, idealWidth: 620, minHeight: 640, idealHeight: 760)
    }
}

struct BankWebView: NSViewRepresentable {
    let url: URL
    let onCallback: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCallback: onCallback) }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()  // no bank cookies kept on disk
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        web.load(URLRequest(url: url))
        return web
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        let onCallback: (URL) -> Void
        private var fired = false
        init(onCallback: @escaping (URL) -> Void) { self.onCallback = onCallback }

        private func isCallback(_ u: URL) -> Bool {
            (u.host == "localhost" || u.host == "127.0.0.1") && u.path.hasSuffix("/api/enablebanking/callback")
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if let u = action.request.url, isCallback(u) {
                decisionHandler(.cancel)
                if !fired { fired = true; onCallback(u) }
                return
            }
            decisionHandler(.allow)
        }

        // Some banks open their login in a new window; keep it in this one.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let u = action.request.url { webView.load(URLRequest(url: u)) }
            return nil
        }
    }
}

// MARK: Pair iPhone

struct PairingView: View {
    @EnvironmentObject var backend: Backend
    @State private var status: PairStatus?
    @State private var code: String?
    @State private var timer: Timer?
    private let api = SproutAPI(baseURL: URL(string: "http://127.0.0.1:5173")!)

    var body: some View {
        Form {
            Section {
                if let code, status?.open == true {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("On your iPhone, open Sprout and enter:").foregroundStyle(.secondary)
                        Text(code.map { String($0) }.joined(separator: " "))
                            .font(.system(size: 44, weight: .bold, design: .monospaced))
                            .textSelection(.enabled)
                        if let s = status?.expiresIn { Text("Valid for \(s / 60):\(String(format: "%02d", s % 60))").font(.caption).foregroundStyle(.secondary) }
                    }
                    .padding(.vertical, 6)
                } else {
                    Button("Show pairing code") { Task { await open() } }
                        .buttonStyle(.ink)
                }
                if case .running(network: false) = backend.status {
                    Text("Sprout's engine is running without network access, so iPhones can't reach it. Quit any other copy of Sprout, then Restart engine in Settings.")
                        .font(.caption).foregroundStyle(Theme.bad)
                }
            } header: { Text("Pair your iPhone") } footer: {
                Text("Your iPhone finds this Mac automatically on the same Wi-Fi. If it doesn't, type one of these addresses: \(Backend.localAddresses().joined(separator: ", ")). Away from home, a free VPN like Tailscale on both devices works too.")
            }
            Section("Paired devices") {
                if (status?.devices ?? []).isEmpty { Text("None yet.").foregroundStyle(.secondary) }
                ForEach(status?.devices ?? []) { d in
                    HStack {
                        VStack(alignment: .leading) { Text(d.name); Text("Paired \(Dates.short(d.paired))").font(.caption).foregroundStyle(.secondary) }
                        Spacer()
                        Button("Remove", role: .destructive) { Task { await remove(d) } }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("iPhone")
        .task { await refresh() }
        // Refresh only while this screen is open (to see the phone appear), loosely, so macOS can batch wake-ups.
        .onAppear {
            let t = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in Task { await refresh() } }
            t.tolerance = 1.5
            timer = t
        }
        .onDisappear { timer?.invalidate(); timer = nil }
    }

    func refresh() async {
        status = try? await api.get("api/pair/status")
        if status?.open != true { code = nil } else { code = status?.code }
    }
    func open() async {
        struct Opened: Codable { let code: String }
        if let r: Opened = try? await api.send("POST", "api/pair/open") { code = r.code }
        await refresh()
    }
    func remove(_ d: PairedDevice) async {
        let _: OK? = try? await api.send("DELETE", "api/devices/\(d.id)")
        await refresh()
    }
}

// MARK: Settings

struct MacSettingsView: View {
    @EnvironmentObject var backend: Backend
    @EnvironmentObject var model: AppModel
    @State private var cash = ""

    var body: some View {
        Form {
            Section("Sprout's engine") {
                LabeledContent("Status") {
                    switch backend.status {
                    case .starting: Text("Starting…")
                    case .running(let net): Text(net ? "Running · iPhones can connect" : "Running · this Mac only")
                    case .failed(let msg): Text(msg).foregroundStyle(Theme.bad)
                    }
                }
                LabeledContent("Folder") { Text(backend.folder).font(.caption).textSelection(.enabled).lineLimit(2) }
                HStack {
                    Button("Choose folder…") { chooseFolder() }
                    Button("Restart engine") { Task { await backend.restart(); await model.refresh() } }
                    Button("Show log") { NSWorkspace.shared.open(URL(fileURLWithPath: backend.logPath)) }
                }
                Toggle("Open Sprout when I log in", isOn: Binding(get: { backend.launchAtLogin }, set: { backend.setLaunchAtLogin($0) }))
            }
            Section("Cash") {
                HStack {
                    TextField("Cash in my wallet right now (€)", text: $cash)
                    Button("Set") {
                        if let v = Double(cash.replacingOccurrences(of: ",", with: ".")) { cash = ""; Task { await model.setCashOnHand(v) } }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.message = "Choose the Sprout folder (the one with app.py and .venv)"
        if panel.runModal() == .OK, let url = panel.url {
            backend.folder = url.path
            Task { await backend.restart(); await model.refresh() }
        }
    }
}

// MARK: Menu bar

struct MenuBarContent: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @State private var amount = ""
    @State private var what = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                SproutLogo().frame(width: 18, height: 18)
                Text("Sprout").font(.headline)
            }
            if let s = model.state {
                row("Bank balance", s.balance?.total.map { Money.format($0) } ?? "–")
                row("Cash", Money.format(s.cash.balance))
                row("Left this week", Money.format(s.week.allowance - s.week.spent, whole: true))
                if let c = model.plan?.current.challenges, !c.isEmpty {
                    Divider()
                    Text("This week").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(c) { ch in
                        HStack { Text(ch.title).font(.caption).lineLimit(1); Spacer(); Text(ch.status == "met" ? "✓" : (ch.status == "over" ? "!" : "")).font(.caption) }
                    }
                }
            }
            Divider()
            HStack {
                TextField("€", text: $amount).frame(width: 60)
                TextField("Cash for…", text: $what)
                Button("Log") {
                    guard let v = Double(amount.replacingOccurrences(of: ",", with: ".")), v > 0 else { return }
                    let d = what; amount = ""; what = ""
                    Task { await model.logCash(amount: v, description: d) }
                }
            }
            .textFieldStyle(.roundedBorder)
            Divider()
            Button("Open Sprout") { openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) }
            Button("Sync bank now") { Task { await model.syncBank() } }
            SettingsLink { Text("Settings & iPhone pairing…") }
            Button("Quit Sprout") { NSApp.terminate(nil) }
        }
        .padding(14)
        .frame(width: 300)
        .task { await model.refresh() }
    }

    func row(_ l: String, _ v: String) -> some View {
        HStack { Text(l).foregroundStyle(.secondary); Spacer(); Text(v).monospacedDigit() }.font(.callout)
    }
}
#endif
