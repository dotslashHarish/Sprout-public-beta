import Foundation

// Weekly reports, advice, challenges and budget suggestions: plain rules on your own numbers (port of insights.py).

func eur(_ v: Double) -> String {
    let f = NumberFormatter()
    f.locale = Locale(identifier: "en_US"); f.numberStyle = .decimal
    f.minimumFractionDigits = 2; f.maximumFractionDigits = 2
    return (v < 0 ? "−" : "") + "€" + (f.string(from: NSNumber(value: abs(v))) ?? String(format: "%.2f", abs(v)))
}

private func round5(_ v: Double, up: Bool = false) -> Double { up ? (v / 5).rounded(.up) * 5 : (v / 5).rounded() * 5 }
private func mean(_ xs: [Double]) -> Double { xs.isEmpty ? 0 : xs.reduce(0, +) / Double(xs.count) }

/// Bills are paid once a month (rent, phone, insurance, subscriptions, uni fees), so they're judged against
/// their monthly budget, never per week. Everyday spending is everything else you choose day to day.
enum Spending {
    static let bills: Set<String> = ["housing", "phone", "insurance", "health", "subs", "uni"]
    static func isEveryday(_ cat: String) -> Bool {
        ["needs", "wants"].contains(Categorize.group[cat] ?? "") && !bills.contains(cat)
    }
    static func isBill(_ cat: String) -> Bool { bills.contains(cat) }
}

extension LocalEngine {
    /// This month so far: bills paid, everyday spending, and the everyday budget.
    func monthSplit(_ month: String) -> (bills: Double, everyday: Double, billBudget: Double, everydayBudget: Double) {
        let (s, e) = Day.monthBounds(month)
        let by = summarize(s, e).byCat
        let b = budgets()
        return (by.filter { Spending.isBill($0.key) }.values.reduce(0, +),
                by.filter { Spending.isEveryday($0.key) }.values.reduce(0, +),
                b.filter { Spending.isBill($0.key) }.values.reduce(0, +),
                b.filter { Spending.isEveryday($0.key) }.values.reduce(0, +))
    }

    static let weeksBackfill = 26  // weekly reports go back to your first transaction, up to half a year

    func kind(_ t: Tx) -> String {
        let k = Categorize.kindOfStore[t.merchant] ?? ""
        return k.isEmpty ? Categorize.kindOf(t.rawName, t.amount) : k
    }

    struct KindStat { var count = 0; var total = 0.0; var stores = Set<String>() }

    func kindStats(_ rows: [Tx]) -> [String: KindStat] {
        var out: [String: KindStat] = [:]
        for t in rows where t.amount < 0 {
            let k = kind(t)
            if k.isEmpty { continue }
            out[k, default: KindStat()].count += 1
            out[k, default: KindStat()].total += -t.amount
            out[k, default: KindStat()].stores.insert(t.merchant)
        }
        return out
    }

    /// Stores you pay roughly the same amount every month (subscriptions, contracts).
    func recurring(_ today: String = Day.today) -> [J] {
        let rows = listTx(Day.add(today, days: -100), today)
        var byStore: [String: [Tx]] = [:]
        var order: [String] = []
        for t in rows where t.paid < 0 && !t.pending && t.merchant != "Card payment" && (["housing", "phone", "subs", "insurance", "health", "uni", "other"].contains(t.category)
                                             || Categorize.kindOfStore[t.merchant] == "sub") {
            if byStore[t.merchant] == nil { order.append(t.merchant) }
            byStore[t.merchant, default: []].append(t)
        }
        var found: [J] = []
        for store in order {
            let ts = byStore[store]!
            if store.lowercased().contains("fee") { continue }  // bank or ATM fees repeat, but aren't subscriptions
            let months = Set(ts.map(\.month))
            let amts = ts.map { -$0.paid }
            let avg = mean(amts)
            let steady = (amts.max()! - amts.min()!) <= max(1.0, 0.15 * avg)
            let isSub = Categorize.kindOfStore[store] == "sub"
            if (months.count >= 2 && steady && ts.count <= months.count + 1) || (isSub && steady) {
                found.append(["merchant": store, "monthly": r2(avg), "category": ts[0].category, "last": ts.map(\.date).max()!])
            }
        }
        return found.sorted { ($0["monthly"] as! Double) > ($1["monthly"] as! Double) }
    }

    /// Specific, numbers-first tips for one week, plus month-to-date pace.
    func advice(_ start: String, _ end: String, today: String = Day.today) -> [J] {
        let rows = listTx(start, end)
        let b = budgets()
        let kinds = kindStats(rows)
        var tips: [J] = []
        func add(_ level: String, _ title: String, _ detail: String, _ saving: Double = 0) {
            tips.append(["level": level, "title": title, "detail": detail, "saving_month": r2(saving)])
        }

        // Everyday spending against its monthly budget, by pace (bills like rent don't count here).
        let month = String(today.prefix(7))
        let split = monthSplit(month)
        let dimE = Double(Day.day(Day.monthBounds(month).1)), dayE = Double(Day.day(today))
        let everydayPace = dayE > 0 ? split.everyday / dayE * dimE : split.everyday
        if split.everydayBudget > 0 && split.everyday > 0 {
            let leftE = split.everydayBudget - split.everyday
            if everydayPace > split.everydayBudget * 1.1 {
                let perDay = leftE > 0 ? leftE / max(1, dimE - dayE + 1) : 0
                add("warn", "Everyday spending on pace for \(eur(everydayPace))",
                    "\(eur(split.everyday)) on everyday things by day \(Int(dayE)) of \(Int(dimE)), against \(eur(split.everydayBudget)) for the month. "
                    + (leftE > 0 ? "Keeping to about \(eur(perDay)) a day from here lands you on budget." : "It's \(eur(-leftE)) over already; bills like rent aren't part of this."))
            } else {
                add("good", "Everyday spending on track",
                    "\(eur(split.everyday)) of \(eur(split.everydayBudget)) used, with \(Int(dimE - dayE)) days to go. Rent and other bills are counted separately.")
            }
        }
        if let d = kinds["delivery"], d.count >= 2 {
            add("tip", "Delivery \(d.count)× for \(eur(d.total))",
                "From \(d.stores.sorted().joined(separator: ", ")). Cooking even half of those at home would save about \(eur(d.total / 2 * 52 / 12)) a month. Batch-cooking on Sunday makes the weeknight version easy.",
                d.total / 2 * 52 / 12)
        }
        if let c = kinds["coffee"], c.count >= 4 {
            let avg = c.total / Double(c.count)
            add("tip", "Coffee out \(c.count)× (\(eur(c.total)))",
                "Averaging \(eur(avg)) a cup. Bringing a thermos three days a week saves about \(eur(avg * 3 * 52 / 12)) a month, and coffee at the university cafeteria is usually far cheaper.",
                avg * 3 * 52 / 12)
        }
        let fullT = kinds["grocery_full"]?.total ?? 0, discT = kinds["grocery_discount"]?.total ?? 0
        if fullT > 25 && fullT > 0.6 * (fullT + discT), let full = kinds["grocery_full"] {
            let est = fullT * 0.15 * 52 / 12
            add("tip", "\(eur(fullT)) at \(full.stores.sorted().joined(separator: ", "))",
                "Most of your groceries came from full-range supermarkets. Buying staples (pasta, rice, dairy, frozen veg) at Aldi, Lidl, Penny or Netto and keeping REWE/EDEKA for the extras could save roughly \(eur(est)) a month (rough estimate).", est)
        }
        if let k = kinds["kiosk"], k.count >= 3 {
            add("tip", "Late-night shops \(k.count)× (\(eur(k.total)))",
                "Late-night shop prices add up fast. Keeping drinks and snacks at home from the supermarket usually costs half as much.", k.total * 0.5 * 52 / 12)
        }
        if let g = kinds["grocery_delivery"], g.count >= 2 {
            add("tip", "Grocery delivery \(g.count)× (\(eur(g.total)))",
                "Delivery apps charge fees and higher prices. One planned supermarket trip a week avoids both.", g.total * 0.25 * 52 / 12)
        }
        let taxi = (kinds["taxi"]?.total ?? 0) + (kinds["scooter"]?.total ?? 0)
        if taxi > 15 {
            add("tip", "\(eur(taxi)) on Uber, Bolt and e-scooters",
                "Short rides are convenient but pricey. A used bike often pays for itself within a couple of months.", taxi * 0.5 * 52 / 12)
        }
        let k30 = kindStats(listTx(Day.add(today, days: -30), today))
        let singles = k30["single_ticket"]?.total ?? 0
        let price = data.settings.dticketPrice
        if singles > price && k30["dticket"] == nil {
            var msg = "You spent \(eur(singles)) on single tickets in 30 days. A Germany Ticket costs about \(eur(price)) a month for all local transport."
            if !data.settings.hasSemesterticket { msg += " First check whether your semester ticket already covers it, or offers an upgrade." }
            add("tip", "A monthly ticket would be cheaper", msg, singles - price)
        }
        let wallet = cashWallet(start, end)
        let unlogged = wallet["unlogged_30d"] as! Double
        if unlogged >= 20 {
            add("info", "\(eur(unlogged)) of cash not logged yet",
                "You withdrew more cash in the last 30 days than you've logged spending. Add your cash purchases (kebabs, late-night shops, flea markets…) with the quick-add on the Overview so they count toward your budget.")
        }
        // Month-to-date pace for 'wants' categories.
        let (ms, me) = Day.monthBounds(String(today.prefix(7)))
        let mtd = summarize(ms, min(me, today))
        let dim = Double(Day.day(me)), dayN = Double(Day.day(today))
        let frac = dayN / dim
        for (cat, spent) in mtd.byCat.sorted(by: { $0.value > $1.value }) {
            guard Categorize.group[cat] == "wants", let bc = b[cat], bc > 0 else { continue }
            let pace = frac > 0 ? spent / frac : spent
            if spent > bc * 0.5 && pace > bc * 1.15 {
                let left = bc - spent
                let fix = left > 1
                    ? "Keeping it to \(eur(left / max(1, dim - dayN) * 7)) a week from here gets you back on track."
                    : "It's already \(eur(-left)) over. Pausing it until the 1st stops it growing, or raise the budget if it was unrealistic."
                add("warn", "\(Categorize.label[cat] ?? cat) on pace for \(eur(pace))",
                    "\(eur(spent)) spent by day \(Int(dayN)) of \(Int(dim)), against a \(eur(bc)) monthly budget. " + fix)
            }
        }
        let subs = recurring(today).filter { ["subs", "phone"].contains($0["category"] as! String) }
        let subsTotal = subs.map { $0["monthly"] as! Double }.reduce(0, +)
        if subsTotal >= 25 {
            add("info", "\(eur(subsTotal)) a month in subscriptions and contracts",
                "\(subs.map { $0["merchant"] as! String }.joined(separator: ", ")). Cancel anything you haven't used this month, and check for student prices (Spotify, Apple Music, Amazon Prime and many phone plans have them).")
        }
        if let g = data.goals.first(where: { $0.saved < $0.target }), split.everydayBudget > 0,
           everydayPace < split.everydayBudget * 0.9 {
            let spare = split.everydayBudget - everydayPace
            add("good", "About \(eur(spare)) spare this month for “\(g.name)”",
                "At this pace your everyday spending ends the month under budget. Moving it now gets you to \(eur(g.saved + spare)) of \(eur(g.target)).")
        }
        let order = ["warn": 0, "tip": 1, "good": 2, "info": 3]
        return tips.enumerated().sorted { a, b in
            let (la, lb) = (order[a.element["level"] as! String]!, order[b.element["level"] as! String]!)
            if la != lb { return la < lb }
            let (sa, sb) = (a.element["saving_month"] as! Double, b.element["saving_month"] as! Double)
            return sa != sb ? sa > sb : a.offset < b.offset
        }.map(\.element)
    }

    func buildWeek(_ day: String, today: String = Day.today) -> J {
        let (start, end) = Day.week(day)
        let summ = summarize(start, end)
        let prev = summarize(Day.add(start, days: -7), Day.add(start, days: -1))
        let hist = (1...4).map { i in summarize(Day.add(start, days: -7 * i), Day.add(start, days: -7 * i + 6)).spent }.filter { $0 > 0 }
        let b = budgets()
        let allowance = weeklyAllowance(b)
        let rows = listTx(start, end)
        let spendRows = rows.filter { $0.amount < 0 && $0.category != "savings" }
        let biggest = spendRows.min { $0.amount < $1.amount }
        let earlier = Set(listTx(Day.add(start, days: -56), Day.add(start, days: -1)).map(\.merchant))
        let newStores = Array(Set(spendRows.map(\.merchant)).subtracting(earlier)).sorted()
        let cats: [J] = summ.byCat.sorted { $0.value > $1.value }.map { cat, v in
            ["category": cat, "label": Categorize.label[cat] ?? cat, "spent": r2(v), "weekly_budget": r2((b[cat] ?? 0) * 12 / 52)]
        }
        var out: J = [
            "week": Day.isoWeek(start), "start": start, "end": end, "complete": end < today,
            "income": r2(summ.income), "spent": r2(summ.spent), "saved": r2(summ.saved), "allowance": r2(allowance),
            "prev_spent": r2(prev.spent),
            "everyday_spent": r2(summ.byCat.filter { Spending.isEveryday($0.key) }.values.reduce(0, +)),
            "bills_spent": r2(summ.byCat.filter { Spending.isBill($0.key) }.values.reduce(0, +)), "avg4_spent": hist.isEmpty ? NSNull() : r2(mean(hist)) as Any,
            "categories": cats, "stores": Array(summ.stores.prefix(8)), "store_count": summ.stores.count,
            "new_stores": Array(newStores.prefix(8)), "tx_count": summ.count,
            "advice": advice(start, end, today: end < today ? min(today, Day.add(end, days: 1)) : today),
            "challenges": planProgress(start, today: today),
            "coach": NSNull(),
        ]
        out["biggest"] = biggest.map { ["merchant": $0.merchant, "amount": -$0.amount, "date": $0.date] as J } ?? NSNull()
        return out
    }

    /// Finished weeks, newest first (the last 12, or since your first transaction).
    func listReports(_ today: String = Day.today) -> [J] {
        guard let first = data.transactions.map(\.date).min() else { return [] }
        let thisMonday = Day.week(today).0
        var wk = max(Day.week(first).0, Day.add(thisMonday, days: -7 * Self.weeksBackfill))
        let allowance = r2(weeklyAllowance(budgets()))
        var out: [J] = []
        while wk < thisMonday {
            let end = Day.add(wk, days: 6)
            out.append(["week": Day.isoWeek(wk), "start": wk, "end": end, "spent": r2(summarize(wk, end).spent),
                        "allowance": allowance, "has_coach": false])
            wk = Day.add(wk, days: 7)
        }
        return out.reversed()
    }

    func report(_ week: String) -> J? {
        guard let r = listReports().first(where: { ($0["week"] as! String) == week }) else { return nil }
        return buildWeek(r["start"] as! String)
    }

    /// Compare each budget with what you've really spent over the last 12 weeks and propose a better number.
    func budgetSuggestions(_ today: String = Day.today) -> [J] {
        guard let first = data.transactions.map(\.date).min() else { return [] }
        let start = max(first, Day.add(today, days: -84))
        let days = Double(Day.between(start, today) + 1)
        if days < 28 { return [] }
        let summ = summarize(start, today)
        let b = budgets()
        var usual: [String: Double] = [:]
        for t in listTx(start, today) {
            let c = t.category, out = -t.amount
            guard ["needs", "wants"].contains(Categorize.group[c] ?? "") else { continue }
            if out <= max(300, 4 * (b[c] ?? 0)) { usual[c, default: 0] += out }  // one-off big purchases don't count
        }
        var out: [J] = []
        var freed = 0.0
        for (cat, label, group) in Categorize.categories where ["needs", "wants"].contains(group) {
            guard let budget = b[cat] else { continue }
            let avg = max(0, usual[cat] ?? 0) * 30.44 / days
            if budget > 0 && avg > 0 && days >= 56 && avg < budget * 0.75 && budget - avg >= 10 {
                let new = max(5, round5(avg * 1.1, up: true))
                if new < budget {
                    freed += budget - new
                    out.append(["category": cat, "label": label, "current": budget, "suggested": new, "avg": r2(avg),
                                "reason": "You've averaged \(eur(avg)) a month. Trimming the budget to \(eur(new)) frees \(eur(budget - new)) for savings."])
                }
            } else if avg > budget * 1.15 && avg - budget >= 10 {
                let new = round5((avg + budget) / 2, up: true)
                out.append(["category": cat, "label": label, "current": budget, "suggested": new, "avg": r2(avg),
                            "reason": "You've averaged \(eur(avg)) a month, well over \(eur(budget)). \(eur(new)) is a realistic next step; lower it again once you hit it."])
            }
        }
        if freed >= 10 {
            let cur = b["savings"] ?? 0
            out.append(["category": "savings", "label": Categorize.label["savings"]!, "current": cur, "suggested": round5(cur + freed),
                        "avg": r2((summ.byCat["savings"] ?? 0) * 30.44 / days),
                        "reason": "Send the \(eur(freed)) freed up above straight to savings each month."])
        }
        return out
    }

    // MARK: Weekly challenges: three concrete habits, picked from last week

    func metric(_ key: String, _ start: String, _ end: String) -> Double {
        let out = listTx(start, end).filter { $0.amount < 0 }
        switch key {
        case "delivery", "coffee", "kiosk": return Double(out.filter { kind($0) == key }.count)
        case "rides": return r2(out.filter { ["taxi", "scooter"].contains(kind($0)) }.map { -$0.amount }.reduce(0, +))
        case "spent": return summarize(start, end).spent
        case "everyday": return r2(out.filter { Spending.isEveryday($0.category) }.map { -$0.amount }.reduce(0, +))
        case "saved": return r2(out.filter { $0.category == "savings" }.map { -$0.amount }.reduce(0, +))
        case "cashlog": return Double(out.filter { $0.source == "cash" }.count)
        case "nospend":
            // Bills don't break a no-spend day.
            let spendDays = Set(out.filter { ["needs", "wants"].contains(Categorize.group[$0.category] ?? "")
                && !["housing", "phone", "insurance", "health", "subs"].contains($0.category) }.map(\.date))
            let last = min(end, Day.today)
            let n = Day.between(start, last)
            guard n >= 0 else { return 0 }
            return Double((0...n).map { Day.add(start, days: $0) }.filter { !spendDays.contains($0) }.count)
        default:
            if key.hasPrefix("cat:") {
                let c = String(key.dropFirst(4))
                return r2(out.filter { $0.category == c }.map { -$0.amount }.reduce(0, +))
            }
            return 0
        }
    }

    func pickChallenges(_ weekStart: String) -> [ChallengeDef] {
        let ps = Day.add(weekStart, days: -7), pe = Day.add(weekStart, days: -1)
        let b = budgets()
        let allowance = weeklyAllowance(b)
        var c: [ChallengeDef] = []
        func cand(_ key: String, _ type: String, _ target: Double, _ unit: String, _ last: Double, _ title: String, _ detail: String) {
            c.append(ChallengeDef(id: "", key: key, type: type, target: target, unit: unit, last: last, title: title, detail: detail))
        }
        // Everyday spending only: bills like rent never turn a week red.
        let everydayWeek = b.filter { Spending.isEveryday($0.key) }.values.reduce(0, +) * 12 / 52
        let everyday = metric("everyday", ps, pe)
        if everydayWeek > 0 && everyday > everydayWeek * 1.15 {
            cand("everyday", "max", everydayWeek.rounded(), "eur", everyday, "Keep everyday spending under \(eur(everydayWeek.rounded()))",
                 "Last week: \(eur(everyday)) on groceries, eating out, shopping and the like (bills not included).")
        }
        let d = metric("delivery", ps, pe)
        if d >= 2 {
            let t = Double(Int(d / 2))
            cand("delivery", "max", t, "count", d, t > 0 ? "Order delivery at most \(Int(t)) time\(t != 1 ? "s" : "")" : "No delivery orders this week",
                 "Last week: \(Int(d)) orders. Cook a big batch on Sunday so there's always something ready.")
        }
        let diningWb = (b["dining"] ?? 0) * 12 / 52
        let dining = metric("cat:dining", ps, pe)
        if dining > diningWb * 1.2 && diningWb > 0 {
            cand("cat:dining", "max", diningWb.rounded(), "eur", dining, "Spend under \(eur(diningWb.rounded())) eating out",
                 "Last week: \(eur(dining)). Pack lunch two days, or eat at the university cafeteria.")
        }
        let co = metric("coffee", ps, pe)
        if co >= 4 {
            cand("coffee", "max", co - 2, "count", co, "Buy coffee out at most \(Int(co - 2)) times",
                 "Last week: \(Int(co)) coffees. Bring a thermos on your longest uni days.")
        }
        let k = metric("kiosk", ps, pe)
        if k >= 3 {
            cand("kiosk", "max", 1, "count", k, "Late-night shop at most once",
                 "Last week: \(Int(k)) visits. Stock drinks and snacks from the supermarket instead.")
        }
        let r = metric("rides", ps, pe)
        if r > 15 {
            cand("rides", "max", (r / 2).rounded(), "eur", r, "Keep rides and scooters under \(eur((r / 2).rounded()))",
                 "Last week: \(eur(r)). Walk or take the bus for trips under 2 km.")
        }
        if (cashWallet(ps, pe)["unlogged_30d"] as! Double) >= 20 {
            cand("cashlog", "min", 3, "count", metric("cashlog", ps, pe), "Log every cash purchase (at least 3)",
                 "Some of your withdrawn cash isn't tracked yet. Use “Log cash” on the Overview right after paying.")
        }
        let goal = data.goals.filter { $0.saved < $0.target }.sorted { ($0.due ?? "9999") < ($1.due ?? "9999") }.first
        let saveAmt = max(10, round5(allowance * 0.1))
        cand("saved", "min", saveAmt, "eur", metric("saved", ps, pe), "Move \(eur(saveAmt)) to savings" + (goal.map { " for “\($0.name)”" } ?? ""),
             "Transfer it early in the week, before it gets spent. Small, regular amounts add up fastest.")
        cand("nospend", "min", 2, "days", metric("nospend", ps, pe), "Have 2 no-spend days",
             "Days where you buy nothing beyond your bills. Plan them for days you're home or on campus all day.")
        return c.prefix(3).enumerated().map { i, ch in
            var ch = ch
            ch.id = "\(ch.key)-\(i)"
            ch.last = r2(ch.last)
            return ch
        }
    }

    /// The fixed challenges for a week, created on first look so targets don't move during the week.
    func planFor(_ weekStart: String, create: Bool) -> [ChallengeDef]? {
        let wk = Day.isoWeek(weekStart)
        if let p = data.plans[wk] { return p }
        if !create || !data.transactions.contains(where: { $0.date < weekStart }) { return nil }
        let plan = pickChallenges(weekStart)
        data.plans[wk] = plan
        try? commit()
        return plan
    }

    func planProgress(_ weekStart: String, today: String = Day.today) -> J {
        let (start, end) = Day.week(weekStart)
        guard let plan = planFor(start, create: start <= today && today <= end), !plan.isEmpty else {
            return ["week": Day.isoWeek(start), "start": start, "end": end, "challenges": [J]()]
        }
        let done = end < today
        var out: [J] = []
        for ch in plan {
            let v = metric(ch.key, start, end)
            let status: String
            if ch.type == "max" { status = done ? (v > ch.target ? "missed" : "met") : (v > ch.target ? "over" : "on_track") }
            else { status = v >= ch.target ? "met" : (done ? "missed" : "in_progress") }
            out.append(["id": ch.id, "key": ch.key, "type": ch.type, "target": ch.target, "unit": ch.unit, "last": ch.last,
                        "title": ch.title, "detail": ch.detail, "value": r2(v), "status": status])
        }
        return ["week": Day.isoWeek(start), "start": start, "end": end, "complete": done, "challenges": out,
                "met": out.filter { ($0["status"] as! String) == "met" }.count]
    }
}
