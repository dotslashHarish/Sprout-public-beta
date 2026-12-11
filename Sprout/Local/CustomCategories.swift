import Foundation

/// A category you made yourself: your own name, icon and colour, counted as a need or a want.
struct CustomCategory: Codable, Hashable {
    var id: String
    var label: String
    var group: String           // "needs" or "wants"
    var icon: String            // SF Symbol
    var color: String           // "RRGGBB"
}

/// The category you chose for a payment the bank hasn't booked yet. The bank gives the booked payment a new ID,
/// so this remembers enough to find it again.
struct CategoryPick: Codable, Hashable {
    var category: String
    var date: String
    var amount: Double          // positive
    var createdAt: String
}

extension Categorize {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var customStore: [CustomCategory] = []
    nonisolated(unsafe) private static var cache: (all: [(id: String, label: String, group: String)], label: [String: String], group: [String: String])?

    /// Your own categories, set by the engine whenever its data loads or changes.
    static var custom: [CustomCategory] {
        get { lock.lock(); defer { lock.unlock() }; return customStore }
        set { lock.lock(); customStore = newValue; cache = nil; lock.unlock() }
    }

    private static var tables: (all: [(id: String, label: String, group: String)], label: [String: String], group: [String: String]) {
        lock.lock(); defer { lock.unlock() }
        if let c = cache { return c }
        // Yours go after "Other", before the ones Sprout sets itself.
        let cut = (base.firstIndex { $0.id == "other" } ?? base.count - 1) + 1
        let all = Array(base[..<cut]) + customStore.map { ($0.id, $0.label, $0.group) } + Array(base[cut...])
        let c = (all, Dictionary(all.map { ($0.id, $0.label) }, uniquingKeysWith: { a, _ in a }),
                 Dictionary(all.map { ($0.id, $0.group) }, uniquingKeysWith: { a, _ in a }))
        cache = c
        return c
    }

    static var categories: [(id: String, label: String, group: String)] { tables.all }
    /// Categories you can choose or budget for.
    static var ids: [String] { tables.all.map(\.id).filter { $0 != "pending" } }
    static var label: [String: String] { tables.label }
    static var group: [String: String] { tables.group }
    static func customInfo(_ id: String) -> CustomCategory? { custom.first { $0.id == id } }
}

extension LocalEngine {
    private func bad(_ m: String) -> APIError { APIError(message: m) }

    private func checked(_ label: String, _ group: String, _ icon: String, _ color: String, except: String? = nil) throws -> (String, String, String, String) {
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 30 else { throw bad("Give the category a name (up to 30 letters).") }
        guard ["needs", "wants"].contains(group) else { throw bad("Choose Needs or Wants.") }
        if Categorize.categories.contains(where: { $0.id != except && $0.label.lowercased() == name.lowercased() }) {
            throw bad("There's already a category called \(name).")
        }
        let hex = color.trimmingCharacters(in: CharacterSet(charactersIn: "# ")).uppercased()
        guard hex.count == 6, UInt32(hex, radix: 16) != nil else { throw bad("Choose a colour.") }
        return (name, group, icon.isEmpty ? "tag.fill" : icon, hex)
    }

    func addCategory(label: String, group: String, icon: String, color: String) throws -> String {
        let (n, g, i, c) = try checked(label, group, icon, color)
        let id = "c_" + UUID().uuidString.prefix(8).lowercased()
        data.customCategories = (data.customCategories ?? []) + [CustomCategory(id: id, label: n, group: g, icon: i, color: c)]
        try commit()
        return id
    }

    func editCategory(_ id: String, label: String, group: String, icon: String, color: String) throws {
        guard let i = data.customCategories?.firstIndex(where: { $0.id == id }) else { throw bad("Only your own categories can be changed.") }
        let (n, g, ic, c) = try checked(label, group, icon, color, except: id)
        data.customCategories![i] = CustomCategory(id: id, label: n, group: g, icon: ic, color: c)
        try commit()
    }

    /// Payments in it go back to the category Sprout would give them.
    func removeCategory(_ id: String) throws {
        guard data.customCategories?.contains(where: { $0.id == id }) == true else { throw bad("Only your own categories can be removed.") }
        data.customCategories?.removeAll { $0.id == id }
        for i in data.transactions.indices where data.transactions[i].categoryOverride == id || data.transactions[i].autoCategory == id {
            if data.transactions[i].categoryOverride == id { data.transactions[i].categoryOverride = nil }
            if data.transactions[i].autoCategory == id { data.transactions[i].autoCategory = "other" }
        }
        data.merchantRules = data.merchantRules.filter { $0.value != id }
        data.budgets[id] = nil
        data.categoryPicks = data.categoryPicks?.filter { $0.value.category != id }
        for i in (data.splits ?? []).indices where data.splits![i].category == id { data.splits![i].category = "other" }
        try commit()
    }

    // MARK: Categories for payments that aren't booked yet

    func pickCategory(_ txId: String, _ category: String) throws {
        guard let t = allTx().first(where: { $0.id == txId }) else { throw bad("That transaction is gone. Pull down to refresh.") }
        var picks = data.categoryPicks ?? [:]
        picks[txId] = CategoryPick(category: category, date: t.date, amount: r2(abs(t.paid)), createdAt: Day.nowStamp())
        data.categoryPicks = picks
        try commit()
    }

    /// After a sync: your choice for a pending payment moves to the booked one, and stays there.
    func relinkPicks() {
        guard var picks = data.categoryPicks, !picks.isEmpty else { return }
        let claimed = matchNotes().claimed        // note id -> the bank's payment it matched
        var taken = Set<String>()
        for (id, p) in picks.sorted(by: { $0.value.createdAt < $1.value.createdAt }) {
            var target: Int?
            if let i = data.transactions.firstIndex(where: { $0.id == (claimed[id] ?? id) }) {
                guard !data.transactions[i].pending else { continue }       // still waiting: nothing to do yet
                target = i
            } else if !id.hasPrefix("note:") {
                // The pending one is gone: find the booked one. Card fees can add a little.
                let from = Day.add(p.date, days: -3), to = Day.add(p.date, days: 10)
                target = data.transactions.indices.filter { i in
                    let t = data.transactions[i]
                    return t.source == "enablebanking" && !t.pending && t.amount < 0 && t.categoryOverride == nil && !taken.contains(t.id)
                        && t.date >= from && t.date <= to && t.createdAt >= String(p.createdAt.prefix(10))
                        && -t.amount >= p.amount - 0.011 && -t.amount <= p.amount * 1.03 + 0.02
                }.min { abs(-data.transactions[$0].amount - p.amount) < abs(-data.transactions[$1].amount - p.amount) }
            }
            if let i = target {
                if data.transactions[i].categoryOverride == nil, Categorize.ids.contains(p.category) { data.transactions[i].categoryOverride = p.category }
                taken.insert(data.transactions[i].id)
                picks[id] = nil
            } else if p.date < Day.add(Day.today, days: -21) {
                picks[id] = nil     // never booked: it was cancelled
            }
        }
        data.categoryPicks = picks
    }
}
