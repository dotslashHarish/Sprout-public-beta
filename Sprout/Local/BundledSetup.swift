import Foundation

/// Data upgrades for saved data. Nothing personal is built into the app.
extension LocalEngine {

    /// Store names an older version of Sprout used for two companies at once ("ChatGPT / Claude"): name
    /// each payment again from the bank's text, so a Claude payment says Claude.
    func renameOldStores() {
        let old: Set<String> = ["ChatGPT / Claude"]
        var changed = false
        for i in data.transactions.indices where old.contains(data.transactions[i].merchant) {
            let t = data.transactions[i]
            let (m, cat) = Categorize.identify(t.rawName, t.amount)
            data.transactions[i].merchant = m
            data.transactions[i].autoCategory = cat
            changed = true
        }
        for o in old { if let c = data.merchantRules.removeValue(forKey: o) { data.merchantRules["Claude"] = data.merchantRules["Claude"] ?? c; changed = true } }
        if changed { try? commit() }
    }

    /// Brings data saved by an earlier version up to date.
    func upgradeData() {
        renameOldStores()
        guard data.settings.insuranceMoved != true, !data.transactions.isEmpty else { return }
        // Health insurance used to share a category with pharmacies and gyms.
        let name = "Health insurance"
        for i in data.transactions.indices where data.transactions[i].merchant == name {
            data.transactions[i].autoCategory = "insurance"
            if data.transactions[i].categoryOverride == "health" { data.transactions[i].categoryOverride = nil }
        }
        if data.merchantRules[name] == "health" { data.merchantRules[name] = nil }
        // A health budget you'd already raised to cover insurance moves with it, so your total stays the same.
        if let h = data.budgets["health"], h >= 100, data.budgets["insurance"] == nil {
            data.budgets["insurance"] = min(h, 150)
            data.budgets["health"] = r2(h - min(h, 150))
        }
        data.settings.insuranceMoved = true
        try? commit()
    }

    enum SetupResult { case alreadyReady }

    /// This version of Sprout ships with no data or bank keys built in: each person enters their own
    /// Enable Banking application ID and key in Settings (or on the Welcome screen).
    func applyBundledSetupIfNeeded() throws -> SetupResult {
        upgradeData()
        return .alreadyReady
    }
}
