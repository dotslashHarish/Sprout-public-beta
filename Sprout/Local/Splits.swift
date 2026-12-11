import Foundation

/// Money a friend gave you back for a split bill.
struct SplitPayment: Codable, Hashable {
    var date: String
    var amount: Double
    var cash: Bool      // cash goes into your wallet; bank repayments arrive on their own
    var offset: String? // no money moved: set off against this friend purchase (or split bill)
}

/// A payment you covered for several people. Only your share counts as your spending; the rest is owed to you.
struct BillSplit: Codable, Hashable {
    var id: String
    var txId: String
    var merchant: String
    var category: String
    var date: String
    var total: Double            // what you paid, positive
    var people: Int              // including you
    var owed: Double             // what the others owe in total, before anything was paid back
    var with: String?
    var payments: [SplitPayment] = []
    var createdAt: String
    var note: String?            // added by hand: what it's for
    var lentCash: Bool?          // added by hand: the money came out of your wallet

    /// Money someone owes you that isn't part of a payment.
    var manual: Bool { txId.hasPrefix("owed:") }
    var paidBack: Double { r2(payments.reduce(0) { $0 + $1.amount }) }
    var left: Double { max(0, r2(owed - paidBack)) }
    static func othersShare(_ total: Double, _ people: Int) -> Double { r2(total - r2(total / Double(max(people, 1)))) }
}

extension LocalEngine {
    private func bad(_ m: String) -> APIError { APIError(message: m) }

    func splitsJSON() -> J {
        let all = (data.splits ?? []).sorted { $0.date != $1.date ? $0.date > $1.date : $0.createdAt > $1.createdAt }
        return ["total": owedToYou(), "borrows": borrowsJSON(), "splits": all.map { s -> J in
            ["id": s.id, "tx_id": s.txId, "merchant": s.merchant, "category": s.category, "date": s.date, "total": r2(s.total),
             "people": s.people, "owed": s.owed, "paid_back": s.paidBack, "left": s.left, "with": s.with ?? NSNull(),
             "manual": s.manual, "note": s.note ?? NSNull(), "lent_cash": s.lentCash ?? false]
        }]
    }

    /// What friends owe you, minus what you owe them. Below zero means you owe more.
    func owedToYou() -> Double { r2((data.splits ?? []).reduce(0) { $0 + $1.left } - youOwe()) }

    /// Split a payment, or change how it's split. `owed` is what the others owe in total; without it the bill is split evenly.
    func saveSplit(txId: String, people: Int, owed: Double?, with: String?) throws {
        guard let t = allTx().first(where: { $0.id == txId }) else { throw bad("That transaction is gone. Pull down to refresh.") }
        let total = r2(-t.paid)
        guard total > 0, ["needs", "wants"].contains(Categorize.group[t.category] ?? "") else { throw bad("Only money you spent can be split.") }
        guard t.source != "friend" else { throw bad("A friend already paid for this one.") }
        guard (2...50).contains(people) else { throw bad("Split between 2 and 50 people.") }
        let o = r2(owed ?? BillSplit.othersShare(total, people))
        guard o > 0, o <= total else { throw bad("The others can owe at most \(String(format: "€%.2f", total)).") }
        var list = data.splits ?? []
        if let i = list.firstIndex(where: { $0.txId == txId }) {
            list[i].people = people; list[i].owed = o; list[i].with = with; list[i].total = total
        } else {
            list.append(BillSplit(id: UUID().uuidString.lowercased(), txId: txId, merchant: t.merchant, category: t.category, date: t.date,
                                  total: total, people: people, owed: o, with: with, createdAt: Day.nowStamp()))
        }
        data.splits = list
        try commit()
    }

    /// Someone owes you money: you lent it to them, or they still have to pay you for something.
    func addOwed(who: String, amount: Double, note: String?, date: String, cash: Bool) throws {
        let name = who.trimmingCharacters(in: .whitespacesAndNewlines), v = r2(amount)
        guard !name.isEmpty else { throw bad("Enter who owes you.") }
        guard v > 0, v <= 20000 else { throw bad("Enter how much they owe you.") }
        guard Day.date(date) != nil, date <= Day.today else { throw bad("Choose a date that isn't in the future.") }
        data.splits = (data.splits ?? []) + [BillSplit(id: UUID().uuidString.lowercased(), txId: "owed:" + UUID().uuidString.lowercased(),
                                                       merchant: name, category: "friends", date: date, total: v, people: 1, owed: v, with: name,
                                                       createdAt: Day.nowStamp(), note: note, lentCash: cash)]
        try commit()
    }

    /// Change anything about money owed: who, what for, when and how much. For a split bill, who it's with.
    func editOwed(_ id: String, who: String?, note: String?, amount: Double?, date: String?, cash: Bool?) throws {
        guard let i = data.splits?.firstIndex(where: { $0.id == id }) else { throw bad("That's already gone.") }
        var s = data.splits![i]
        if let who {
            let name = who.trimmingCharacters(in: .whitespacesAndNewlines)
            if s.manual { guard !name.isEmpty else { throw bad("Enter who owes you.") }; s.merchant = name }
            s.with = name.isEmpty ? nil : name
        }
        if s.manual {
            if let note { let n = note.trimmingCharacters(in: .whitespacesAndNewlines); s.note = n.isEmpty ? nil : n }
            if let amount {
                let v = r2(amount)
                guard v > 0, v <= 20000 else { throw bad("Enter how much they owe you.") }
                guard v >= s.paidBack else { throw bad("They've already paid back \(String(format: "€%.2f", s.paidBack)).") }
                s.total = v; s.owed = v
            }
            if let date { guard Day.date(date) != nil, date <= Day.today else { throw bad("Choose a date that isn't in the future.") }; s.date = date }
            if let cash { s.lentCash = cash }
        }
        data.splits![i] = s
        try commit()
    }

    /// Someone paid you back, all of it or part of it.
    func settleSplit(_ id: String, amount: Double?, cash: Bool) throws {
        guard let i = data.splits?.firstIndex(where: { $0.id == id }) else { throw bad("That split is gone.") }
        let left = data.splits![i].left
        let v = r2(amount ?? left)
        guard v > 0, v <= left else { throw bad("Enter an amount up to \(String(format: "€%.2f", left)).") }
        data.splits![i].payments.append(SplitPayment(date: Day.today, amount: v, cash: cash))
        try commit()
    }

    /// Change what's still owed. What you let go becomes part of your own share.
    func setOwed(_ id: String, left: Double) throws {
        guard let i = data.splits?.firstIndex(where: { $0.id == id }) else { throw bad("That split is gone.") }
        let s = data.splits![i], owed = r2(left + s.paidBack)
        if s.manual && left >= 0 && owed <= 20000 { data.splits![i].owed = owed; data.splits![i].total = max(s.total, owed); try commit(); return }
        guard left >= 0, owed <= s.total else { throw bad("They can owe at most \(String(format: "€%.2f", r2(s.total - s.paidBack))).") }
        data.splits![i].owed = owed
        try commit()
    }

    func undoSettle(_ id: String) throws {
        guard let i = data.splits?.firstIndex(where: { $0.id == id }), !data.splits![i].payments.isEmpty else { return }
        let last = data.splits![i].payments.removeLast()
        if let b = last.offset, let j = data.borrows?.firstIndex(where: { $0.txId == b }) {
            data.borrows![j].payments.removeAll { $0.offset == id }
        }
        try commit()
    }

    func removeSplit(_ id: String) throws {
        dropSplit(id)
        try commit()
    }

    /// The bank gives a payment a new ID once it's booked: move its split over to the booked one. Booked amounts can
    /// differ by a small card fee, and an even split follows the new total.
    func relinkSplits() {
        guard var list = data.splits, !list.isEmpty else { return }
        let ids = Set(data.transactions.map(\.id))
        var taken = Set(list.map(\.txId))
        for i in list.indices where !list[i].manual && !ids.contains(list[i].txId) {
            let s = list[i]
            let from = Day.add(s.date, days: -7), to = Day.add(s.date, days: 10)
            let match = data.transactions.filter {
                $0.source == "enablebanking" && $0.amount < 0 && !taken.contains($0.id) && $0.createdAt >= s.createdAt
                    && $0.date >= from && $0.date <= to && abs(-$0.amount - s.total) <= max(0.02, s.total * 0.03)
            }.min { abs(-$0.amount - s.total) < abs(-$1.amount - s.total) }
            guard let t = match else { continue }
            let even = abs(s.owed - BillSplit.othersShare(s.total, s.people)) < 0.011
            list[i].txId = t.id; list[i].merchant = t.merchant; list[i].date = t.date
            list[i].category = t.categoryOverride ?? data.merchantRules[t.merchant] ?? t.autoCategory
            list[i].total = r2(-t.amount)
            // Nothing changes for friends who already paid their part.
            if even && s.payments.isEmpty { list[i].owed = BillSplit.othersShare(list[i].total, s.people) }
            list[i].owed = min(list[i].owed, list[i].total)
            taken.insert(t.id)
        }
        data.splits = list
    }
}
