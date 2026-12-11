import Foundation

/// Spending alerts and the end-of-month recap, worked out on the phone from your own data.
extension LocalEngine {
    struct Alert { let id: String; let title: String; let body: String }

    /// New purchases since the last sync, and budgets that just passed 80% or 100% this month.
    /// Each alert is handed out once.
    func takeAlerts(newPurchases: Bool, budgetWarnings: Bool) -> [Alert] {
        var out: [Alert] = []
        let ids = Set(data.settings.unalertedTx ?? [])
        data.settings.unalertedTx = nil
        var seen = data.settings.alertedKeys ?? []
        if newPurchases, !ids.isEmpty {
            let recent = Day.add(Day.today, days: -3)
            let fresh = allTx().filter { ids.contains($0.id) && $0.amount < 0 && $0.date >= recent }
                .filter { t in !seen.contains("\(t.date)|\(String(format: "%.2f", t.amount))|\(t.merchant)") }
            for t in fresh { seen.append("\(t.date)|\(String(format: "%.2f", t.amount))|\(t.merchant)") }
            if fresh.count > 3 {
                let total = fresh.reduce(0) { $0 - $1.amount }
                let names = Array(Set(fresh.map(\.merchant))).sorted().prefix(3).joined(separator: ", ")
                out.append(Alert(id: "batch-\(Day.nowStamp())", title: "\(fresh.count) new purchases · \(eur(total))", body: "At \(names) and more."))
            } else {
                for t in fresh {
                    out.append(Alert(id: "tx-\(t.id)", title: "\(eur(-t.amount)) at \(t.merchant)",
                                     body: "\(Categorize.label[t.category] ?? "Other")\(t.pending ? " · pending" : "")"))
                }
            }
        }
        data.settings.alertedKeys = Array(seen.suffix(400))

        if budgetWarnings {
            let month = String(Day.today.prefix(7))
            let (s, e) = Day.monthBounds(month)
            let by = summarize(s, e).byCat
            let b = budgets()
            var sent = Set(data.settings.budgetAlerts ?? [])
            for (cat, label, group) in Categorize.categories where ["needs", "wants"].contains(group) {
                guard let limit = b[cat], limit > 0 else { continue }
                let used = by[cat] ?? 0
                for level in [100, 80] where used >= limit * Double(level) / 100 {
                    let key = "\(month):\(cat):\(level)"
                    if sent.contains(key) { break }
                    sent.insert(key)
                    if level == 80 { sent.insert("\(month):\(cat):80") }
                    out.append(Alert(id: "budget-\(key)",
                                     title: level == 100 ? "\(label) budget used up" : "\(label): 80% of budget used",
                                     body: level == 100
                                        ? "\(eur(used)) of \(eur(limit)) this month, \(eur(used - limit)) over."
                                        : "\(eur(used)) of \(eur(limit)) this month, \(eur(limit - used)) left."))
                    break
                }
            }
            data.settings.budgetAlerts = sent.filter { $0.hasPrefix(month) }.sorted()
        }
        try? commit()
        return out
    }

    /// Everything the end-of-month recap shows for one month.
    func recap(_ month: String) -> J {
        let (s, e) = Day.monthBounds(month)
        let summ = summarize(s, e)
        let prevMonth = String(Day.add(s, days: -1).prefix(7))
        let (ps, pe) = Day.monthBounds(prevMonth)
        let prev = summarize(ps, pe)
        let b = budgets()
        let spendCats = summ.byCat.filter { ["needs", "wants"].contains(Categorize.group[$0.key] ?? "") && $0.value > 0 }
            .sorted { $0.value > $1.value }
        let budgeted = Categorize.categories.filter { ["needs", "wants"].contains($0.group) && (b[$0.id] ?? 0) > 0 }
        let kept = budgeted.filter { (summ.byCat[$0.id] ?? 0) <= (b[$0.id] ?? 0) }
        let over = budgeted.filter { (summ.byCat[$0.id] ?? 0) > (b[$0.id] ?? 0) }
            .map { ["label": $0.label, "over": r2((summ.byCat[$0.id] ?? 0) - (b[$0.id] ?? 0))] as J }
        let rows = listTx(s, e).filter { $0.amount < 0 && ["needs", "wants"].contains(Categorize.group[$0.category] ?? "") }
        let biggest = rows.min { $0.amount < $1.amount }
        let days = Set(rows.map(\.date)).count
        let dim = Day.day(e)
        let split = monthSplit(month)
        let topStore = summ.stores.first
        var out: J = [
            "month": month, "spent": r2(summ.spent), "income": r2(summ.income), "saved": r2(summ.saved),
            "prev_month": prevMonth, "prev_spent": r2(prev.spent),
            "bills": r2(split.bills), "everyday": r2(split.everyday),
            "budget": r2(spendBudgetTotal(b)), "kept": kept.count, "budgeted": budgeted.count, "over": over,
            "categories": spendCats.prefix(5).map { ["id": $0.key, "label": Categorize.label[$0.key] ?? $0.key, "amount": r2($0.value)] as J },
            "purchases": rows.count, "spend_days": days, "no_spend_days": max(0, dim - days), "days": dim,
            "stores": summ.stores.count,
        ]
        out["top_store"] = topStore.map { ["name": $0["merchant"] ?? "", "amount": $0["total"] ?? 0, "count": $0["count"] ?? 0] as J } ?? NSNull()
        out["biggest"] = biggest.map { ["name": $0.merchant, "amount": r2(-$0.amount), "date": $0.date] as J } ?? NSNull()
        return out
    }
}
