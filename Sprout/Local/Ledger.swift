import Foundation

typealias J = [String: Any]

func r2(_ v: Double) -> Double { (v * 100).rounded() / 100 }

/// A transaction with its effective category: your choice for it, then your rule for the store, then the guess.
struct Tx {
    let id: String
    let date: String
    let amount: Double              // your part, when the bill is split
    let rawName: String
    let merchant: String
    let source: String
    let pending: Bool
    let category: String
    let createdAt: String
    var paid: Double                // what actually left your account or wallet
    var people: Int? = nil          // split between this many
    var month: String { String(date.prefix(7)) }

    var json: J {
        ["id": id, "date": date, "amount": amount, "raw_name": rawName, "merchant": merchant, "source": source,
         "pending": pending ? 1 : 0, "category": category, "full_amount": paid, "split_people": people ?? NSNull()]
    }
}

/// Sprout's engine, running on the phone. Port of ledger.py, insights.py, csv_import.py and enablebanking.py.
/// One actor owns the data, so a background sync and the screens never write at the same time.
actor LocalEngine {
    let store: LocalStore
    var data: LocalData
    private var effective: [Tx]?
    var syncInFlight = false             // one bank sync at a time
    var tokenCacheValue: (String, Date)?   // Enable Banking token, reused for its hour

    init(store: LocalStore = LocalStore()) {
        self.store = store
        self.data = store.load()
        Categorize.custom = data.customCategories ?? []
    }

    // MARK: Saving

    func commit() throws {
        effective = nil
        Categorize.custom = data.customCategories ?? []
        try store.save(data)
    }

    func replaceAll(_ d: LocalData) throws {
        data = d
        try commit()
    }

    func snapshot() -> LocalData { data }

    // MARK: Transactions

    private func dedupeKey(_ d: String, _ amount: Double, _ raw: String) -> String {
        let clean = String(raw.lowercased().filter { ($0.isASCII && ($0.isLetter || $0.isNumber)) }.prefix(32))
        return "\(d)|\(String(format: "%.2f", amount))|\(clean)"
    }

    /// Insert or update one transaction. Returns false when it already existed (or is a file duplicate).
    @discardableResult
    func add(_ d: String, _ amount: Double, _ raw: String, _ source: String, hint: String? = nil, txId: String? = nil,
             currency: String = "EUR", accountId: String? = nil, pending: Bool = false,
             category: String? = nil, fallback: String? = nil) -> Bool {
        let amount = r2(amount)
        let d = Day.purchase(raw, booked: d)
        var (merchant, auto) = Categorize.identify(raw, amount, hint: hint)
        if let f = fallback, Categorize.ids.contains(f), auto == "other" || auto == "income",
           !(auto == "income" && f != "income" && amount > 0) {
            auto = f  // the bank's own category, when Sprout doesn't know the store
        }
        let key = dedupeKey(d, amount, raw)
        // Bank feeds carry their own IDs and update in place; files and hand entries are matched by content.
        if source == "csv" || source == "demo", data.transactions.contains(where: { $0.dedupeKey == key }) { return false }
        effective = nil
        if let txId, let i = data.transactions.firstIndex(where: { $0.id == txId }) {
            var t = data.transactions[i]
            t.date = d; t.amount = amount; t.rawName = raw; t.merchant = merchant; t.autoCategory = auto; t.pending = pending
            data.transactions[i] = t
            return false
        }
        data.transactions.append(StoredTx(
            id: txId ?? UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased(), date: d, amount: amount,
            currency: currency, rawName: raw, merchant: merchant, autoCategory: auto,
            categoryOverride: category.flatMap { Categorize.ids.contains($0) ? $0 : nil },
            source: source, accountId: accountId, pending: pending, dedupeKey: key, createdAt: Day.nowStamp()))
        return true
    }

    func allTx() -> [Tx] {
        if let e = effective { return e }
        let rules = data.merchantRules
        let splits = Dictionary((data.splits ?? []).map { ($0.txId, $0) }, uniquingKeysWith: { a, _ in a })
        // Newest first; same day and same time keep the order they were stored in.
        var rows: [(Int, Tx)] = []
        rows.reserveCapacity(data.transactions.count)
        let notes = matchNotes(), picks = data.storePicks ?? [:], catPicks = data.categoryPicks ?? [:]
        let noteFor = Dictionary(notes.claimed.map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        for (i, t) in (data.transactions + notes.waiting).enumerated() {
            var merchant = t.merchant, auto = t.autoCategory
            if let name = picks[t.id] ?? notes.names[t.id] {       // the store you chose, or the one your iPhone reported
                merchant = name
                let known = Categorize.identify(name, t.amount).1
                if known != "other" && known != "income" { auto = known }
            }
            var cat = t.categoryOverride ?? rules[merchant] ?? auto
            // Money you've spent that the bank hasn't booked yet waits in Pending, then takes its real category.
            // Income, savings and cash withdrawals keep theirs, so they never count as spending.
            // Unless you've already chosen one: then it shows in that category straight away.
            if let p = catPicks[t.id] ?? noteFor[t.id].flatMap({ catPicks[$0] }), Categorize.group[p.category] != nil { cat = p.category }
            else if t.pending && t.amount < 0 && ["needs", "wants"].contains(Categorize.group[cat] ?? "") { cat = "pending" }
            let sp = splits[t.id]
            rows.append((i, Tx(id: t.id, date: t.date, amount: sp.map { min(0, r2(t.amount + $0.owed)) } ?? t.amount, rawName: t.rawName, merchant: merchant,
                               source: t.source, pending: t.pending, category: cat, createdAt: t.createdAt,
                               paid: t.amount, people: sp?.people)))
        }
        rows.sort { a, b in
            if a.1.date != b.1.date { return a.1.date > b.1.date }
            if a.1.createdAt != b.1.createdAt { return a.1.createdAt > b.1.createdAt }
            return a.0 < b.0
        }
        let e = rows.map { $0.1 }
        effective = e
        return e
    }

    func listTx(_ start: String, _ end: String, q: String = "", cat: String = "", merchant: String = "") -> [Tx] {
        allTx().filter { t in
            t.date >= start && t.date <= end
                && (q.isEmpty || t.rawName.localizedCaseInsensitiveContains(q) || t.merchant.localizedCaseInsensitiveContains(q))
                && (merchant.isEmpty || t.merchant == merchant)
                && (cat.isEmpty || t.category == cat)
        }
    }

    struct Summary {
        var income = 0.0, spent = 0.0, saved = 0.0, withdrawn = 0.0
        var byCat: [String: Double] = [:]
        var stores: [J] = []
        var count = 0
        var json: J {
            ["income": r2(income), "spent": r2(spent), "saved": r2(saved), "withdrawn": r2(withdrawn),
             "by_cat": byCat.mapValues(r2), "stores": stores, "count": count]
        }
    }

    func summarize(_ start: String, _ end: String) -> Summary {
        let rows = listTx(start, end)
        var s = Summary()
        var stores: [String: (merchant: String, category: String, total: Double, count: Int, largest: Double, order: Int)] = [:]
        for t in rows {
            let c = t.category
            if c == "income" { s.income += t.amount; continue }
            let out = -t.amount
            if Categorize.group[c] == "transfer" {      // money moving, not spending
                if c == "cashout" { s.withdrawn += out }
                continue
            }
            s.byCat[c, default: 0] += out
            if c == "savings" { s.saved += out; continue }
            s.spent += out
            var st = stores[t.merchant] ?? (t.merchant, c, 0, 0, 0, stores.count)
            st.total += out
            st.count += out > 0 ? 1 : 0
            st.largest = max(st.largest, out)
            stores[t.merchant] = st
        }
        let spent = s.spent
        s.stores = stores.values.sorted { $0.total != $1.total ? $0.total > $1.total : $0.order < $1.order }.map { st in
            let total = r2(st.total)
            return ["merchant": st.merchant, "category": st.category, "total": total, "count": st.count, "largest": r2(st.largest),
                    "avg": st.count > 0 ? r2(total / Double(st.count)) : 0, "share": spent > 0 ? (total / spent * 10000).rounded() / 10000 : 0]
        }
        s.count = rows.count
        return s
    }

    // MARK: Cash wallet

    func cashTotals(_ start: String = "0000-01-01", _ end: String = "9999-12-31") -> (Double, Double, Double) {
        var w = 0.0, s = 0.0, r = 0.0
        for t in listTx(start, end) {
            if t.category == "cashout" { w += -t.paid }
            else if t.source == "cash" { if t.paid < 0 { s += -t.paid } else { r += t.paid } }
        }
        // Friends who paid you back in cash.
        for p in (data.splits ?? []).flatMap(\.payments) where p.cash && p.date >= start && p.date <= end { r += p.amount }
        // Cash you lent.
        for l in data.splits ?? [] where l.lentCash == true && l.date >= start && l.date <= end { s += l.total }
        // Friends you paid back in cash.
        for p in (data.borrows ?? []).flatMap(\.payments) where p.cash && p.date >= start && p.date <= end { s += p.amount }
        return (w, s, r)
    }

    /// Cash in your pocket = your starting point + ATM withdrawals + cash received − cash you logged spending.
    func cashWallet(_ start: String, _ end: String) -> J {
        let baseline = data.settings.cashBaseline ?? 0
        let (w, s, r) = cashTotals()
        let (pw, ps, _) = cashTotals(start, end)
        let today = Day.today
        let (w30, s30, _) = cashTotals(Day.add(today, days: -30), today)
        return ["balance": r2(baseline + w + r - s), "withdrawn": r2(pw), "spent": r2(ps),
                "unlogged_30d": r2(max(0, w30 - s30)), "set": data.settings.cashBaseline != nil]
    }

    func walletBalance() -> Double {
        let (w, s, r) = cashTotals()
        return (data.settings.cashBaseline ?? 0) + w + r - s
    }

    /// You counted your cash: store the baseline so the wallet matches it from now on.
    func setCashOnHand(_ amount: Double) {
        let (w, s, r) = cashTotals()
        data.settings.cashBaseline = r2(amount - (w + r - s))
    }

    // MARK: Budgets

    func budgets() -> [String: Double] {
        var b = Categorize.defaultBudgets
        for (k, v) in data.budgets { b[k] = v }
        return b
    }

    func spendBudgetTotal(_ b: [String: Double]) -> Double {
        b.filter { ["needs", "wants"].contains(Categorize.group[$0.key] ?? "") }.values.reduce(0, +)
    }

    /// A month's budget spread evenly over weeks (52 weeks / 12 months).
    func weeklyAllowance(_ b: [String: Double]) -> Double { spendBudgetTotal(b) * 12 / 52 }
}
