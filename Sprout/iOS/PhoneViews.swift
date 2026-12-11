#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers
import WebKit

// Sprout on iPhone runs on its own: your data, bank sync and insights all live on this phone.

/// First launch: bring your history over from the Mac once, or start with an empty Sprout.
struct WelcomeView: View {
    @EnvironmentObject var model: AppModel
    @State private var picking = false
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 10) {
                        SproutLogo().frame(width: 64, height: 64)
                        Text("Sprout lives on this iPhone").font(.title3.weight(.semibold))
                        Text("Your transactions, bank connection and insights stay on this phone. Nothing is stored on a Mac or in the cloud.")
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
                Section {
                    NavigationLink("Set up bank access") { BankAccessView() }
                } header: { Text("Connect your bank") } footer: {
                    Text("Sprout reads your bank through Enable Banking, using your own free account. Make an application at enablebanking.com, then enter its application ID and private key here. Your key stays in this iPhone's Keychain.")
                }
                Section {
                    Button("Start fresh") { Task { await model.startFresh() } }
                    Button(busy ? "Moving…" : "Import a transfer file") { picking = true }.disabled(busy)
                } header: { Text("Or") } footer: {
                    Text("Start with no history and connect a bank or import a CSV later in Settings. Or bring in a transfer file made with export_for_phone.py on your Mac.")
                }
                if let m = model.message { Section { Text(m).font(.footnote).foregroundStyle(.secondary) } }
            }
            .navigationTitle("Welcome")
            .fileImporter(isPresented: $picking, allowedContentTypes: [.json]) { result in
                guard case .success(let url) = result else { return }
                busy = true
                Task { _ = await model.importTransfer(from: url); busy = false }
            }
        }
    }
}

struct PhoneSettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var cash = ""
    @State private var importingCSV = false
    @State private var importingTransfer = false
    @State private var backupURL: URL?
    @State private var confirmErase = false

    var body: some View {
        Form {
            AppearancePicker()
            Section {
                NavigationLink { CategoriesView() } label: { Label("Categories", systemImage: "square.grid.2x2.fill") }
            } footer: { Text("Make your own categories, with your own name, icon and colour.") }
            Section("Cash") {
                HStack {
                    TextField("Cash in my wallet right now (€)", text: $cash).keyboardType(.decimalPad)
                    Button("Set") {
                        if let v = Double(cash.replacingOccurrences(of: ",", with: ".")) { cash = ""; Task { await model.setCashOnHand(v) } }
                    }
                }
            }
            SecurityAlertsSettings()
            Section {
                ForEach(model.state?.ebAccounts ?? []) { a in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(a.bank ?? "Bank") · \(a.name ?? "Account") ··\(a.ibanEnd ?? "")")
                        Group {
                            if a.expired == true { Text("Access expired. Connect again below.").foregroundStyle(Theme.bad) }
                            else if let e = a.lastError { Text(e).foregroundStyle(Theme.bad) }
                            else {
                                Text("Last synced \(a.lastSync?.replacingOccurrences(of: "T", with: " ") ?? "never")\(a.validUntil.map { " · access until \(Dates.short(String($0.prefix(10))))" } ?? "")")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .font(.caption)
                    }
                    .swipeActions {
                        Button("Disconnect", role: .destructive) {
                            Task { await model.perform("Disconnected") { let _: OK = try await model.api.send("DELETE", "api/eb/accounts/\(a.uid)") } }
                        }
                    }
                }
                if !(model.state?.ebAccounts ?? []).isEmpty {
                    Button("Sync bank now") { Task { await model.syncBank() } }
                }
                if model.state?.ebConfigured == true {
                    NavigationLink("Connect a bank") { PhoneBanksView() }
                } else {
                    NavigationLink("Set up bank access") { BankAccessView() }
                }
            } header: { Text("Bank") } footer: {
                Text("Sprout syncs when you open it and when iOS gives it background time, at most every 6 hours. Banks allow only a few automatic updates a day.")
            }
            Section("Import") {
                Button("Import a bank or Wise CSV") { importingCSV = true }
                Button("Move data from my Mac again") { importingTransfer = true }
            }
            GoogleAccountSection()
            CloudBackupSection()
            Section {
                Button("Export a backup") { Task { backupURL = await model.backupFile() } }
                Button("Erase everything on this iPhone", role: .destructive) { confirmErase = true }
            } header: { Text("Your data") } footer: {
                Text("Your data lives on this iPhone. Back it up to iCloud Drive above, or export a copy yourself.")
            }
        }
        .navigationTitle("Settings")
        .keyboardDone()
        .screenBackground()
        .fileImporter(isPresented: $importingCSV, allowedContentTypes: [.commaSeparatedText, .plainText, .data]) { r in
            if case .success(let url) = r { Task { await model.importCSV(from: url) } }
        }
        .fileImporter(isPresented: $importingTransfer, allowedContentTypes: [.json]) { r in
            if case .success(let url) = r { Task { _ = await model.importTransfer(from: url) } }
        }
        .sheet(item: $backupURL) { url in ShareSheet(items: [url]) }
        .confirmationDialog("Erase all of Sprout's data on this iPhone?", isPresented: $confirmErase, titleVisibility: .visible) {
            Button("Erase everything", role: .destructive) { Task { await model.eraseEverything() } }
        } message: {
            Text("Transactions, rules, goals and the bank connection are deleted. This can't be undone.")
        }
    }
}

/// Your Enable Banking application ID and key file, entered on the phone. The key goes into the Keychain.
struct BankAccessView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var appId = ""
    @State private var picking = false
    @State private var busy = false

    var body: some View {
        Form {
            Section {
                TextField("Application ID", text: $appId).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .font(.body.monospaced())
            } header: { Text("Your Enable Banking application") } footer: {
                Text("1. Sign up at enablebanking.com and open the Control Panel.\n2. Create an application (Production, to see your real bank). Set its redirect URL to \(EB.redirect)\n3. Download the private key (.pem) it gives you, and copy the application ID.\n4. Activate it by linking your own accounts in the Control Panel, then come back here.")
            }
            Section {
                Button(busy ? "Checking…" : "Choose the key file (.pem)") { picking = true }
                    .disabled(busy || appId.trimmingCharacters(in: .whitespaces).isEmpty)
            } footer: {
                Text("The private key you downloaded when you created the application. Save it to Files, choose it here, then delete it from Files. Sprout keeps it in this iPhone's Keychain only.")
            }
            if let m = model.message { Section { Text(m).font(.footnote).foregroundStyle(.secondary) } }
        }
        .navigationTitle("Bank access")
        .keyboardDone()
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data, .plainText, .item]) { r in
            guard case .success(let url) = r else { return }
            busy = true
            Task {
                if await model.setBankAccess(appId: appId, keyFile: url) { dismiss() }
                busy = false
            }
        }
    }
}

struct AppearancePicker: View {
    @AppStorage(Appearance.key) private var appearance = Appearance.dark.rawValue
    var body: some View {
        Section {
            Picker("Appearance", selection: $appearance.animation(Motion.spring)) {
                ForEach(Appearance.allCases) { Text($0.title).tag($0.rawValue) }
            }
            .pickerStyle(.segmented)
        } header: { Text("Appearance") }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

extension URL: @retroactive Identifiable { public var id: String { absoluteString } }

/// Connect a bank from the phone. The bank's login runs inside Sprout; when the bank sends the page
/// back to Sprout's address it's caught here, so there's nothing to copy and paste.
struct PhoneBanksView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var banks: [BankOption] = []
    @State private var filter = ""
    @State private var loginURL: URL?
    @State private var status = ""
    @State private var busy = false

    var body: some View {
        List {
            if !status.isEmpty { Text(status).font(.footnote).foregroundStyle(.secondary) }
            ForEach(banks.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) }) { b in
                Button { Task { await start(b) } } label: { Text(b.name).foregroundStyle(.primary) }.disabled(busy)
            }
        }
        .searchable(text: $filter, prompt: "Sparkasse, ING, N26…")
        .navigationTitle("Connect a bank")
        .task { await load() }
        .sheet(item: $loginURL) { url in
            NavigationStack {
                PhoneBankWebView(url: url) { callback in
                    loginURL = nil
                    Task { await finish(callback) }
                }
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("Log in at your bank").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { loginURL = nil; status = "Login cancelled." } } }
            }
        }
    }

    func load() async {
        guard model.state?.ebConfigured == true else {
            status = "Set up bank access first: Settings → Set up bank access."
            return
        }
        status = "Loading banks…"
        do { banks = try await model.api.get("api/eb/banks", query: ["country": "DE"]); status = "" }
        catch { status = error.localizedDescription }
    }

    func start(_ bank: BankOption) async {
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
            model.message = "Connected \(r.bank): \(r.accounts) account(s), \(r.sync.added) transactions imported"
            await model.refresh()
            dismiss()
        } catch { status = error.localizedDescription }
    }
}

struct PhoneBankWebView: UIViewRepresentable {
    let url: URL
    let onCallback: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCallback: onCallback) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()  // no bank cookies kept on the phone
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        web.load(URLRequest(url: url))
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        let onCallback: (URL) -> Void
        private var fired = false
        init(onCallback: @escaping (URL) -> Void) { self.onCallback = onCallback }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if let u = action.request.url, EB.isCallback(u) {
                decisionHandler(.cancel)
                if !fired { fired = true; onCallback(u) }
                return
            }
            // Some banks hand off to their own app for approval (e.g. pushTAN): let iOS open it.
            if let u = action.request.url, let s = u.scheme, !["http", "https", "about", "data", "blob"].contains(s) {
                decisionHandler(.cancel)
                UIApplication.shared.open(u)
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
#endif
