import Foundation

/// Something a friend paid for you. The purchase itself is a transaction (source "friend"), so it counts in its store
/// and category like any other; this keeps track of what you still owe for it.
struct Borrow: Codable, Hashable {
    var txId: String
    var with: String?
    var total: Double           // what the friend paid
    var people: Int             // shared between this many, you included
    var payments: [SplitPayment] = []
    var createdAt: String
}

/// A card payment your iPhone told Sprout about the moment you paid. The bank only sends the store days later.
struct CardNote: Codable, Hashable {
    var id: String
    var date: String
    var amount: Double          // positive
    var store: String
    var createdAt: String
}

extension LocalEngine {
    private func bad(_ m: String) -> APIError { APIError(message: m) }

    // MARK: Stores, right away

    func addCardNote(store: String, amount: Double) throws {
        let name = store.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, amount > 0, amount <= 20000 else { throw bad("Sprout needs the store and the amount.") }
        let old = Day.add(Day.today, days: -21)
        data.cardNotes = (data.cardNotes ?? []).filter { $0.date >= old }
        data.cardNotes!.append(CardNote(id: "note:" + UUID().uuidString.lowercased(), date: Day.today, amount: r2(amount), store: name, createdAt: Day.nowStamp()))
        try commit()
    }

    /// Matches each note to the bank's version of the same payment. Until the bank lists it, the note itself stands in as
    /// a pending payment; a payment the bank hasn't named yet takes the note's store.
    func matchNotes() -> (names: [String: String], waiting: [StoredTx], claimed: [String: String]) {
        var names: [String: String] = [:], waiting: [StoredTx] = [], taken = Set<String>(), claimed: [String: String] = [:]
        let recent = Day.add(Day.today, days: -10)
        for n in (data.cardNotes ?? []).sorted(by: { $0.createdAt < $1.createdAt }) {
            let from = Day.add(n.date, days: -1), to = Day.add(n.date, days: 7)
            let hits = data.transactions.filter {
                $0.source == "enablebanking" && $0.amount < 0 && !taken.contains($0.id) && $0.date >= from && $0.date <= to
                    && -$0.amount >= n.amount - 0.011 && -$0.amount <= n.amount * 1.03 + 0.02      // card fees add a little
            }
            // Best: the same store, then one without a name, then the closest amount.
            let store = Categorize.identify(n.store, -n.amount).0
            func rank(_ t: StoredTx) -> Double { (t.merchant == store ? 0 : t.rawName == "Card payment" ? 100 : 200) + abs(-t.amount - n.amount) }
            // A payment the bank already named as another store isn't this one.
            if let t = hits.filter({ $0.merchant == store || $0.rawName == "Card payment" || !$0.pending }).min(by: { rank($0) < rank($1) }) {
                taken.insert(t.id)
                claimed[n.id] = t.id
                if t.rawName == "Card payment" { names[t.id] = store }
            } else if n.date >= recent {
                let (m, cat) = Categorize.identify(n.store, -n.amount)
                waiting.append(StoredTx(id: n.id, date: n.date, amount: -n.amount, currency: "EUR", rawName: n.store, merchant: m, autoCategory: cat,
                                        categoryOverride: nil, source: "wallet", accountId: nil, pending: true, dedupeKey: n.id, createdAt: n.createdAt))
            }
        }
        return (names, waiting, claimed)
    }

    /// You chose the store yourself. An empty name goes back to what the bank says.
    func pickStore(_ txId: String, _ store: String) throws {
        let name = store.trimmingCharacters(in: .whitespacesAndNewlines)
        guard allTx().contains(where: { $0.id == txId }) else { throw bad("That transaction is gone. Pull down to refresh.") }
        var picks = data.storePicks ?? [:]
        picks[txId] = name.isEmpty ? nil : name
        data.storePicks = picks
        try commit()
    }

    /// Stores to choose from: yours first (most visited on top), then every store Sprout knows.
    func storeNames() -> [J] {
        var count: [String: (Int, String)] = [:]
        for t in allTx() where ["needs", "wants"].contains(Categorize.group[t.category] ?? "") && !["Card payment", "Cash", "Unknown"].contains(t.merchant) {
            count[t.merchant] = ((count[t.merchant]?.0 ?? 0) + 1, count[t.merchant]?.1 ?? t.category)
        }
        var out = count.sorted { $0.value.0 != $1.value.0 ? $0.value.0 > $1.value.0 : $0.key < $1.key }
            .map { ["name": $0.key, "category": data.merchantRules[$0.key] ?? Categorize.catOfKnown[$0.key] ?? $0.value.1, "yours": true] as J }
        let lower = Set(count.keys.map { $0.lowercased() })
        out += Categorize.merchants.filter { ["needs", "wants"].contains(Categorize.group[$0.2] ?? "") && !lower.contains($0.0.lowercased()) }
            .map { ["name": $0.0, "category": data.merchantRules[$0.0] ?? $0.2, "yours": false] as J }
            .sorted { ($0["name"] as! String) < ($1["name"] as! String) }
        return out
    }

    // MARK: What friends buy for you

    func leftToPay(_ b: Borrow) -> Double {
        guard let t = data.transactions.first(where: { $0.id == b.txId }) else { return 0 }
        return max(0, r2(-t.amount - b.payments.reduce(0) { $0 + $1.amount }))
    }

    func youOwe() -> Double { r2((data.borrows ?? []).reduce(0) { $0 + leftToPay($1) }) }

    func borrowsJSON() -> [J] {
        let txs = Dictionary(allTx().map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return (data.borrows ?? []).compactMap { b -> J? in
            guard let t = txs[b.txId] else { return nil }
            let left = leftToPay(b)
            return ["id": b.txId, "merchant": t.merchant, "category": t.category, "date": t.date, "total": b.total, "people": b.people,
                    "share": r2(-t.amount), "left": left, "with": b.with ?? NSNull()]
        }.sorted { ($0["date"] as! String) > ($1["date"] as! String) }
    }

    /// A friend paid. Your part counts as your spending; it comes off what they owe you (`splitId`), and you owe the rest.
    /// `restore`: you'd already taken this amount off that bill by hand, so put it back first and don't count it twice.
    func addBorrow(store: String, category: String, total: Double, people: Int, date: String, with: String?, splitId: String?, restore: Bool) throws {
        let name = store.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw bad("Choose the store.") }
        guard ["needs", "wants"].contains(Categorize.group[category] ?? ""), category != "pending" else { throw bad("Choose a category.") }
        guard total > 0, total <= 20000, (1...50).contains(people) else { throw bad("Enter what they paid.") }
        guard Day.date(date) != nil, date <= Day.today else { throw bad("Choose a date that isn't in the future.") }
        let share = r2(total / Double(people))
        guard share > 0 else { throw bad("Your part is less than a cent.") }
        let i = splitId.flatMap { id in data.splits?.firstIndex { $0.id == id } }
        if splitId != nil && i == nil { throw bad("That split bill is gone.") }
        let id = "friend:" + UUID().uuidString.lowercased()
        add(date, -share, name, "friend", hint: name, txId: id, category: category)
        if data.transactions.last?.merchant != name { data.storePicks = (data.storePicks ?? [:]).merging([id: name]) { _, b in b } }
        var b = Borrow(txId: id, with: with, total: r2(total), people: people, createdAt: Day.nowStamp())
        if let i {
            if restore { data.splits![i].owed = min(data.splits![i].total, r2(data.splits![i].owed + share)) }
            let off = min(share, data.splits![i].left)
            if off > 0 {
                data.splits![i].payments.append(SplitPayment(date: Day.today, amount: off, cash: false, offset: id))
                b.payments.append(SplitPayment(date: Day.today, amount: off, cash: false, offset: data.splits![i].id))
            }
        }
        data.borrows = (data.borrows ?? []) + [b]
        try commit()
    }

    /// Change anything about something a friend paid for: who, the store, the category, the price, how it was shared, the date.
    func editBorrow(_ id: String, with: String?, store: String?, category: String?, total: Double?, people: Int?, date: String?) throws {
        guard let i = data.borrows?.firstIndex(where: { $0.txId == id }), let t = data.transactions.firstIndex(where: { $0.id == id }) else { throw bad("That's already gone.") }
        var b = data.borrows![i]
        if let with { let n = with.trimmingCharacters(in: .whitespacesAndNewlines); b.with = n.isEmpty ? nil : n }
        if let total { guard total > 0, total <= 20000 else { throw bad("Enter what they paid.") }; b.total = r2(total) }
        if let people { guard (1...50).contains(people) else { throw bad("Share it between 1 and 50 people.") }; b.people = people }
        let share = r2(b.total / Double(b.people)), paid = r2(b.payments.reduce(0) { $0 + $1.amount })
        guard share > 0 else { throw bad("Your part is less than a cent.") }
        guard share >= paid else { throw bad("You've already settled \(String(format: "€%.2f", paid)) of it.") }
        if let category {
            guard ["needs", "wants"].contains(Categorize.group[category] ?? ""), category != "pending" else { throw bad("Choose a category.") }
            data.transactions[t].categoryOverride = category
        }
        if let store {
            let name = store.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { throw bad("Choose the store.") }
            data.storePicks = (data.storePicks ?? [:]).merging([id: name]) { _, n in n }
        }
        if let date { guard Day.date(date) != nil, date <= Day.today else { throw bad("Choose a date that isn't in the future.") }; data.transactions[t].date = date }
        data.transactions[t].amount = -share
        data.borrows![i] = b
        try commit()
    }

    /// You paid your friend back. Cash comes out of your wallet.
    func payBack(_ id: String, amount: Double?, cash: Bool) throws {
        guard let i = data.borrows?.firstIndex(where: { $0.txId == id }) else { throw bad("That's already gone.") }
        let left = leftToPay(data.borrows![i]), v = r2(amount ?? left)
        guard v > 0, v <= left else { throw bad("Enter an amount up to \(String(format: "€%.2f", left)).") }
        data.borrows![i].payments.append(SplitPayment(date: Day.today, amount: v, cash: cash))
        try commit()
    }

    /// Removes a friend's purchase; anything it took off a split bill is owed to you again.
    func dropBorrow(_ id: String) {
        guard data.borrows?.contains(where: { $0.txId == id }) == true else { return }
        data.borrows?.removeAll { $0.txId == id }
        data.transactions.removeAll { $0.id == id }
        data.storePicks?[id] = nil
        for i in (data.splits ?? []).indices { data.splits![i].payments.removeAll { $0.offset == id } }
    }

    /// Removes a split; whatever a friend's purchase took off it is owed to that friend again.
    func dropSplit(_ id: String) {
        data.splits?.removeAll { $0.id == id }
        for i in (data.borrows ?? []).indices { data.borrows![i].payments.removeAll { $0.offset == id } }
    }
}
