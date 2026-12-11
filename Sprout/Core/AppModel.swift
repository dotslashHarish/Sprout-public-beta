import Foundation
import Security
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Device token storage. The token is the only secret the iPhone holds, so it lives in the Keychain.
enum Keychain {
    private static let service = "Sprout"

    static func set(_ value: String?, for key: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service, kSecAttrAccount as String: key]
        SecItemDelete(base as CFDictionary)
        guard let value, let data = value.data(using: .utf8) else { return }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    static func get(_ key: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: key, kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
}

#if os(iOS)
/// Ends a UIKit background task exactly once.
@MainActor final class BackgroundTaskBox {
    var id: UIBackgroundTaskIdentifier = .invalid
    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
#endif

@MainActor
final class AppModel: ObservableObject {
    // Connection
    @Published var serverAddress: String { didSet { UserDefaults.standard.set(serverAddress, forKey: "serverAddress") } }
    @Published private(set) var isPaired: Bool

    // Data
    @Published var state: AppState?
    @Published var plan: Plan?
    @Published var currentReport: Report?
    @Published var month: String = AppModel.monthString(Date())
    @Published var lastUpdated: Date?
    @Published var isOffline = false
    @Published var isLoading = false
    @Published var message: String?

    let api: SproutAPI
    /// iPhone: the engine and data live on the phone. Nil on the Mac, which talks to the Python engine.
    let engine: LocalEngine?

    init() {
        #if os(macOS)
        let address = "127.0.0.1:5173"
        api = SproutAPI(baseURL: URL(string: "http://\(address)")!)
        serverAddress = address
        isPaired = true
        engine = nil
        loadCache()
        #else
        // Phone only: no Mac, no server. "Paired" here means Sprout has been set up on this phone.
        // One shared engine, so Siri / Action Button cash logging writes to the same data the app shows.
        let eng = SharedEngine.engine
        let store = eng.store
        api = SproutAPI(baseURL: URL(string: "http://localhost")!)
        api.local = eng
        engine = eng
        serverAddress = ""
        // First launch shows Welcome, where you add your own Enable Banking details or start fresh.
        isPaired = store.exists
        // Cash logged from Siri or the Action Button while the app is open: redraw.
        NotificationCenter.default.addObserver(forName: .sproutDataChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
        #endif
    }

    static func monthString(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month], from: d)
        return String(format: "%04d-%02d", c.year!, c.month!)
    }

    // MARK: Pairing (iPhone)

    func pair(address: String, code: String) async -> Bool {
        let clean = address.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "http://", with: "")
        let host = clean.contains(":") ? clean : "\(clean):5173"
        guard let url = URL(string: "http://\(host)") else { message = "That address doesn't look right."; return false }
        let probe = SproutAPI(baseURL: url)
        do {
            #if os(iOS)
            let name = UIDevice.current.name
            #else
            let name = Host.current().localizedName ?? "Mac"
            #endif
            let res: TokenResponse = try await probe.send("POST", "api/pair", body: ["code": code, "name": name])
            Keychain.set(res.token, for: "deviceToken")
            serverAddress = host
            api.baseURL = url
            api.token = res.token
            isPaired = true
            await refresh()
            return true
        } catch {
            message = error.localizedDescription
            return false
        }
    }

    func unpair() {
        Keychain.set(nil, for: "deviceToken")
        api.token = nil
        isPaired = false
        state = nil; plan = nil
    }

    // MARK: Setting up on iPhone

    #if os(iOS)
    func startFresh() async {
        guard let engine else { return }
        do { try await engine.replaceAll(LocalData()); isPaired = true; await refresh() }
        catch { message = "Couldn't create Sprout's data on this iPhone." }
    }

    /// Bring in the transfer file made on the Mac (your history, rules, goals and bank connection).
    func importTransfer(from url: URL) async -> Bool {
        guard let engine else { return false }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let r = try await engine.importTransfer(try Data(contentsOf: url))
            isPaired = true
            let n = r["transactions"] as? Int ?? 0
            message = "Moved \(n) transactions\((r["bank"] as? Bool) == true ? " and your bank connection" : "") to this iPhone"
            await refresh()
            return true
        } catch {
            message = error.localizedDescription
            return false
        }
    }

    func importCSV(from url: URL) async {
        guard let engine else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let r = try await engine.importCSV(try Data(contentsOf: url))
            message = "Imported \(r["added"] as? Int ?? 0) new transactions (\(r["skipped"] as? Int ?? 0) already there)"
            await refresh()
        } catch { message = error.localizedDescription }
    }

    /// A copy of everything, written to a temporary file for the share sheet. Nothing is uploaded.
    func backupFile() async -> URL? {
        guard let engine, let d = try? await engine.exportBackup() else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Sprout backup \(Self.dayString(Date())).json")
        do { try d.write(to: url, options: [.atomic, .completeFileProtection]); return url } catch { return nil }
    }

    /// Puts a backup in place of what's on this iPhone. The bank's access key stays as it is.
    func restore(_ d: LocalData) async {
        guard let engine else { return }
        do {
            try await engine.replaceAll(d)
            isPaired = true
            message = "Restored \(d.transactions.count) transactions"
            await refresh()
        } catch { message = "Couldn't restore that backup: \(error.localizedDescription)" }
    }

    func setBankAccess(appId: String, keyFile: URL) async -> Bool {
        guard let engine else { return false }
        let scoped = keyFile.startAccessingSecurityScopedResource()
        defer { if scoped { keyFile.stopAccessingSecurityScopedResource() } }
        do {
            let pem = String(decoding: try Data(contentsOf: keyFile), as: UTF8.self)
            _ = try await engine.setBankAccess(appId: appId, pem: pem)
            message = "Bank access is set up on this iPhone"
            isPaired = true
            await refresh()
            return true
        } catch {
            message = error.localizedDescription
            return false
        }
    }

    func eraseEverything() async {
        guard let engine else { return }
        try? FileManager.default.removeItem(at: engine.store.url)
        Keychain.set(nil, for: EB.keyItem)
        try? await engine.replaceAll(LocalData())
        try? FileManager.default.removeItem(at: engine.store.url)
        state = nil; plan = nil; currentReport = nil
        isPaired = false
    }

    /// First thing on launch: set up from the built-in data if needed, show your numbers, then sync.
    func launch() async {
        guard let engine else { await refresh(); return }
        do {
            _ = try await engine.applyBundledSetupIfNeeded()
        } catch { message = "Couldn't update your data: \(error.localizedDescription)" }
        await refresh()
        await openedSync()
        checkRecap()
    }

    /// After a sync: notify about new purchases and budgets passing 80% / 100% (as set in Settings).
    func postAlerts() async {
        guard let engine else { return }
        let d = UserDefaults.standard
        let alerts = await engine.takeAlerts(newPurchases: d.object(forKey: Prefs.purchaseAlerts) as? Bool ?? true,
                                             budgetWarnings: d.object(forKey: Prefs.budgetAlerts) as? Bool ?? true)
        for a in alerts { Notifications.post(id: a.id, title: a.title, body: a.body) }
    }

    /// On the 1st (or the first time you open Sprout in a new month), show last month's recap once.
    func checkRecap() {
        let last = Self.monthString(Calendar.current.date(byAdding: .month, value: -1, to: Date())!)
        guard UserDefaults.standard.string(forKey: Prefs.recapShown) != last, state?.hasData == true else { return }
        UserDefaults.standard.set(last, forKey: Prefs.recapShown)
        AppRouter.shared.recapMonth = last
    }

    /// You opened the app: pull new transactions if the last sync was 30+ minutes ago. You're using the
    /// app, so the bank is told you're here and its daily limit for automatic updates doesn't apply.
    /// Bumped when you come back after a while: every tab starts over on today's numbers.
    @Published var freshStart = 0
    private var awaySince: Date?
    func wentAway() { awaySince = Date() }
    func cameBack() {
        defer { awaySince = nil }
        let current = AppModel.monthString(Date())
        guard let t = awaySince, Date().timeIntervalSince(t) > 15 || month != current else { return }
        month = current
        freshStart += 1
    }

    func openedSync() async {
        guard let engine, isPaired else { return }
        let synced = (try? await shielded { await engine.syncIfDue(minAge: 30 * 60, userPresent: true) }) ?? false
        if synced { await postAlerts(); await refresh(); await CloudBackup.shared.backUp(engine: engine); await GoogleSync.shared.save(engine: engine) }
    }

    /// Background time from iOS (no one is looking): at most every 6 hours, within the bank's limit.
    func syncIfDue() async {
        guard let engine, isPaired else { return }
        let synced = (try? await shielded { await engine.syncIfDue() }) ?? false
        if synced { await postAlerts(); await refresh() }
    }

    /// Runs bank work in its own task, so it isn't cut off when the screen that started it redraws
    /// (pull to refresh cancels its work when the view updates) and keeps going for a bit if you leave the app.
    func shielded<T>(_ work: @escaping @MainActor () async throws -> T) async throws -> T {
        let box = BackgroundTaskBox()
        box.id = UIApplication.shared.beginBackgroundTask(withName: "Bank sync") { box.end() }
        defer { box.end() }
        let task = Task { @MainActor in try await work() }
        return try await task.value
    }
    #endif

    /// When your bank last synced (newest across accounts).
    var lastBankSync: Date? {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return (state?.ebAccounts ?? []).compactMap { $0.lastSync.flatMap { f.date(from: String($0.prefix(19))) } }.max()
    }

    /// Pull down on the Overview: on iPhone, first pull new transactions from your bank, then redraw.
    func pullToRefresh() async {
        #if os(iOS)
        if let accounts = state?.ebAccounts, !accounts.isEmpty, state?.ebConfigured == true {
            isLoading = true   // the sync icon spins while Sprout talks to your bank
            defer { isLoading = false }
            do {
                let r: SyncResult = try await shielded { try await self.api.send("POST", "api/sync") }
                message = r.errors.first ?? (r.added > 0 ? "\(r.added) new transaction\(r.added == 1 ? "" : "s") from your bank" : "Up to date with your bank")
            } catch { message = error.localizedDescription }
            await postAlerts()
        }
        #endif
        await refresh()
    }

    // MARK: Loading

    func refresh() async {
        guard isPaired else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let stateData = try await api.raw("GET", "api/state", query: ["month": month])
            let planData = try await api.raw("GET", "api/plan")
            state = try SproutAPI.decode(stateData)
            plan = try SproutAPI.decode(planData)
            currentReport = try? await api.get("api/reports/current")
            lastUpdated = Date()
            isOffline = false
            if month == Self.monthString(Date()) { saveCache(state: stateData, plan: planData) }
        } catch {
            isOffline = true
            if state == nil { loadCache() }
            message = error.localizedDescription
        }
    }

    func shiftMonth(_ delta: Int) async {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM"
        guard let d = f.date(from: month), let n = Calendar.current.date(byAdding: .month, value: delta, to: d) else { return }
        month = f.string(from: n)
        await refresh()
    }

    // MARK: Actions

    func perform(_ success: String? = nil, _ work: () async throws -> Void) async {
        do {
            try await work()
            if let success { message = success }
            await refresh()
        } catch {
            message = error.localizedDescription
        }
    }

    func logCash(amount: Double, description: String) async {
        await perform("Logged \(Money.format(amount)) cash") {
            let _: OK = try await api.send("POST", "api/transactions", body: [
                "description": description.isEmpty ? "Cash" : description, "amount": amount,
                "type": "out", "paid": "cash", "date": Self.dayString(Date())])
        }
    }

    func addTransaction(description: String, amount: Double, date: Date, moneyIn: Bool, cash: Bool, category: String?) async {
        await perform("Added \(description)") {
            var body: [String: Any] = ["description": description, "amount": amount, "date": Self.dayString(date),
                                       "type": moneyIn ? "in" : "out", "paid": cash ? "cash" : "card"]
            if let category { body["category"] = category }
            let _: OK = try await api.send("POST", "api/transactions", body: body)
        }
    }

    func setCategory(_ tx: Transaction, to category: String) async {
        await perform { let _: OK = try await api.send("PATCH", "api/transactions/\(tx.id)", body: ["category": category]) }
    }

    func setStore(_ tx: Transaction, to store: String) async {
        await perform("Store changed to \(store)") { let _: OK = try await api.send("PATCH", "api/transactions/\(tx.id)", body: ["store": store]) }
    }

    func setStoreCategory(_ merchant: String, to category: String) async {
        await perform("Every purchase at \(merchant) now counts as \(state?.label(for: category) ?? category)") {
            let _: OK = try await api.send("POST", "api/stores/rule", body: ["merchant": merchant, "category": category])
        }
    }

    /// Your own monthly budget per category. "Left this month" is the total of needs + wants minus spending.
    func saveBudgets(_ budgets: [String: Double]) async {
        await perform("Budget saved") {
            let _: OK = try await api.send("PUT", "api/budgets", body: budgets.mapValues { $0 as Any })
        }
    }

    func setCashOnHand(_ amount: Double) async {
        await perform("Wallet set to \(Money.format(amount))") {
            let _: OK = try await api.send("POST", "api/cash/on_hand", body: ["amount": amount])
        }
    }

    func syncBank() async {
        await perform {
            let r: SyncResult = try await api.send("POST", "api/sync")
            message = r.errors.first ?? "Synced: \(r.added) new transactions"
        }
    }

    static func dayString(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: d)
    }

    // MARK: Offline cache (so the iPhone shows your last numbers away from home)

    private var cacheDir: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Sprout", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func saveCache(state: Data, plan: Data) {
        try? state.write(to: cacheDir.appendingPathComponent("state.json"), options: [.atomic, .completeFileProtection])
        try? plan.write(to: cacheDir.appendingPathComponent("plan.json"), options: [.atomic, .completeFileProtection])
        UserDefaults.standard.set(Date(), forKey: "cacheDate")
    }

    private func loadCache() {
        if let d = try? Data(contentsOf: cacheDir.appendingPathComponent("state.json")) { state = try? SproutAPI.decode(d) }
        if let d = try? Data(contentsOf: cacheDir.appendingPathComponent("plan.json")) { plan = try? SproutAPI.decode(d) }
        lastUpdated = UserDefaults.standard.object(forKey: "cacheDate") as? Date
    }
}
