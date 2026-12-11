import Foundation

/// Answers the same requests Sprout's Mac engine used to, so the screens work unchanged.
extension LocalEngine {
    private func ok() -> J { ["ok": true] }
    private func fail(_ m: String) -> APIError { APIError(message: m) }

    func handle(_ method: String, _ path: String, query: [String: String], body: J?) async throws -> Data {
        let p = path.hasPrefix("/") ? String(path.dropFirst()) : path
        let joined = p.split(separator: "/").joined(separator: "/")
        // "api/transactions/abc" -> route "api/transactions/:id", id "abc"
        var route = joined, id = ""
        if joined.hasPrefix("api/reports/") && joined.hasSuffix("/coach") {
            route = "api/reports/:id/coach"
        } else if joined != "api/reports/current" {
            for pre in ["api/transactions/", "api/goals/", "api/eb/accounts/", "api/reports/", "api/splits/", "api/borrows/", "api/categories/"] where joined.hasPrefix(pre) && joined.count > pre.count {
                route = pre + ":id"; id = String(joined.dropFirst(pre.count)); break
            }
        }
        let b = body ?? [:]
        let result: Any
        switch (method, route) {
        case ("GET", "api/state"): result = state(month: query["month"])
        case ("GET", "api/plan"):
            let monday = Day.week(Day.today).0
            result = ["current": planProgress(monday), "last": planProgress(Day.add(monday, days: -7))]
        case ("GET", "api/transactions"):
            let (s, e) = query["month"] == "all" ? ("0000-01-01", "9999-12-31") : Day.monthBounds(query["month"] ?? String(Day.today.prefix(7)))
            result = listTx(s, e, q: query["q"] ?? "", cat: query["cat"] ?? "", merchant: query["merchant"] ?? "").map(\.json)
        case ("POST", "api/transactions"):
            guard let amtAny = b["amount"], let amt = Double("\(amtAny)") else { throw fail("Enter an amount and a valid date.") }
            let d = (b["date"] as? String).flatMap { Day.date($0) != nil ? $0 : nil } ?? Day.today
            let paid = (b["paid"] as? String) ?? "cash"
            var desc = ((b["description"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
            if desc.isEmpty { desc = paid == "cash" ? "Cash" : "Transaction" }
            let amount = abs(amt) * ((b["type"] as? String) == "in" ? 1 : -1)
            add(d, amount, desc, paid == "cash" ? "cash" : "manual", hint: desc, txId: UUID().uuidString.lowercased(),
                category: (b["category"] as? String).flatMap { $0.isEmpty ? nil : $0 })
            try commit(); result = ok()
        case ("PATCH", "api/transactions/:id"):
            if let store = b["store"] as? String { try pickStore(id, store); if b["category"] == nil { result = ok(); break } }
            guard let cat = b["category"] as? String, Categorize.ids.contains(cat) else { throw fail("Unknown category.") }
            // Not booked yet: the bank replaces it once it is, so remember the choice for the booked one.
            if id.hasPrefix("note:") || data.transactions.first(where: { $0.id == id })?.pending == true {
                try pickCategory(id, cat); result = ok(); break
            }
            guard let i = data.transactions.firstIndex(where: { $0.id == id }) else { throw fail("That transaction is gone.") }
            data.transactions[i].categoryOverride = cat
            try commit(); result = ok()
        case ("DELETE", "api/transactions/:id"):
            dropBorrow(id)
            data.transactions.removeAll { $0.id == id }
            for s in (data.splits ?? []).filter({ $0.txId == id }) { dropSplit(s.id) }
            try commit(); result = ok()
        case ("POST", "api/categories"):
            result = ["id": try addCategory(label: (b["label"] as? String) ?? "", group: (b["group"] as? String) ?? "", icon: (b["icon"] as? String) ?? "", color: (b["color"] as? String) ?? "")]
        case ("PATCH", "api/categories/:id"):
            try editCategory(id, label: (b["label"] as? String) ?? "", group: (b["group"] as? String) ?? "", icon: (b["icon"] as? String) ?? "", color: (b["color"] as? String) ?? ""); result = ok()
        case ("DELETE", "api/categories/:id"): try removeCategory(id); result = ok()
        case ("GET", "api/store_names"): result = storeNames()
        case ("POST", "api/borrows"):
            let who = ((b["with"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
            try addBorrow(store: (b["store"] as? String) ?? "", category: (b["category"] as? String) ?? "", total: (b["total"] as? Double) ?? 0,
                          people: (b["people"] as? Int) ?? 1, date: (b["date"] as? String) ?? Day.today, with: who.isEmpty ? nil : who,
                          splitId: b["split_id"] as? String, restore: (b["restore"] as? Bool) ?? false)
            result = ok()
        case ("PATCH", "api/borrows/:id") where b["action"] as? String == "edit":
            try editBorrow(id, with: b["with"] as? String, store: b["store"] as? String, category: b["category"] as? String,
                           total: b["total"] as? Double, people: b["people"] as? Int, date: b["date"] as? String)
            result = ok()
        case ("PATCH", "api/borrows/:id"):
            try payBack(id, amount: b["amount"] as? Double, cash: (b["cash"] as? Bool) ?? false); result = ok()
        case ("DELETE", "api/borrows/:id"): dropBorrow(id); try commit(); result = ok()
        case ("POST", "api/owed"):
            let what = ((b["note"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
            try addOwed(who: (b["who"] as? String) ?? "", amount: (b["amount"] as? Double) ?? 0, note: what.isEmpty ? nil : what,
                        date: (b["date"] as? String) ?? Day.today, cash: (b["cash"] as? Bool) ?? false)
            result = ok()
        case ("GET", "api/splits"): result = splitsJSON()
        case ("POST", "api/splits"):
            let who = ((b["with"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
            try saveSplit(txId: (b["tx_id"] as? String) ?? "", people: (b["people"] as? Int) ?? 2, owed: b["owed"] as? Double, with: who.isEmpty ? nil : who)
            result = ok()
        case ("PATCH", "api/splits/:id"):
            switch b["action"] as? String {
            case "edit":
                try editOwed(id, who: b["who"] as? String, note: b["note"] as? String, amount: b["amount"] as? Double,
                             date: b["date"] as? String, cash: b["cash"] as? Bool)
            case "settle": try settleSplit(id, amount: b["amount"] as? Double, cash: (b["cash"] as? Bool) ?? false)
            case "undo": try undoSettle(id)
            default:
                guard let v = b["left"] as? Double else { throw fail("Enter how much is still owed.") }
                try setOwed(id, left: v)
            }
            result = ok()
        case ("DELETE", "api/splits/:id"): try removeSplit(id); result = ok()
        case ("GET", "api/stores"):
            let days = Int(query["days"] ?? "30") ?? 30
            let end = Day.today, start = Day.add(end, days: -days + 1)
            let s = summarize(start, end)
            result = ["start": start, "end": end, "spent": r2(s.spent),
                      "stores": s.stores.map { st -> J in var st = st; st["has_rule"] = data.merchantRules[st["merchant"] as! String] != nil; return st }]
        case ("POST", "api/stores/rule"):
            let merchant = ((b["merchant"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
            guard !merchant.isEmpty, let cat = b["category"] as? String, Categorize.ids.contains(cat) else { throw fail("Pick a store and a category.") }
            data.merchantRules[merchant] = cat
            if (b["apply_to_past"] as? Bool) ?? true {
                for i in data.transactions.indices where data.transactions[i].merchant == merchant { data.transactions[i].categoryOverride = nil }
            }
            try commit(); result = ok()
        case ("GET", "api/recurring"): result = recurring()
        case ("GET", "api/months"): result = monthTotals()
        case ("GET", "api/recap"):
            let last = String(Day.add(Day.monthBounds(String(Day.today.prefix(7))).0, days: -1).prefix(7))
            result = recap(query["month"] ?? last)
        case ("GET", "api/reports"): result = listReports()
        case ("GET", "api/reports/current"): result = buildWeek(Day.today)
        case ("GET", "api/reports/:id"):
            guard let r = report(id) else { throw fail("No report for that week.") }
            result = r
        case ("POST", "api/reports/:id/coach"):
            throw fail("Written summaries need Claude, which Sprout on iPhone doesn't use.")
        case ("GET", "api/budget_suggestions"): result = budgetSuggestions()
        case ("PUT", "api/budgets"):
            for (cat, v) in b where Categorize.ids.contains(cat) && Categorize.group[cat] != "income" {
                data.budgets[cat] = max(0, Double("\(v)") ?? 0)
            }
            try commit(); result = ok()
        case ("POST", "api/goals"):
            let name = ((b["name"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
            let target = Double("\(b["target"] ?? 0)") ?? 0
            guard !name.isEmpty, target > 0 else { throw fail("Give the goal a name and a target.") }
            data.goals.append(StoredGoal(id: UUID().uuidString.lowercased(), name: name, target: target,
                                         saved: max(0, Double("\(b["saved"] ?? 0)") ?? 0), due: (b["due"] as? String).flatMap { $0.isEmpty ? nil : $0 }))
            try commit(); result = ok()
        case ("PATCH", "api/goals/:id"):
            let add = Double("\(b["add"] ?? 0)") ?? 0
            if let i = data.goals.firstIndex(where: { $0.id == id }) { data.goals[i].saved = max(0, data.goals[i].saved + add) }
            try commit(); result = ok()
        case ("DELETE", "api/goals/:id"):
            data.goals.removeAll { $0.id == id }
            try commit(); result = ok()
        case ("POST", "api/cash/on_hand"):
            guard let v = Double("\(b["amount"] ?? "")") else { throw fail("Enter how much cash you have, in euros.") }
            setCashOnHand(max(0, v))
            try commit(); result = ok()
        case ("POST", "api/sync"):
            guard ebConfigured else { throw fail("No bank is connected yet. Connect one in Settings.") }
            result = await syncAll(userPresent: true)  // you asked for it: pull to refresh or Sync now
        case ("GET", "api/eb/banks"): result = try await banks(query["country"] ?? "DE")
        case ("POST", "api/eb/start"): result = ["url": try await startLogin((b["bank"] as? String) ?? "", (b["country"] as? String) ?? "DE")]
        case ("POST", "api/eb/finish"): result = try await finishLogin((b["url"] as? String) ?? "")
        case ("DELETE", "api/eb/accounts/:id"):
            try removeAccount(id); result = ok()
        default:
            throw fail("This isn't available in Sprout on iPhone.")
        }
        return try JSONSerialization.data(withJSONObject: result, options: [.fragmentsAllowed])
    }

    func state(month: String?) -> J {
        let today = Day.today
        let curMonth = String(today.prefix(7))
        let month = month ?? curMonth
        let (start, end) = Day.monthBounds(month)
        let s = summarize(start, end)
        let b = budgets()
        let dim = Day.day(end)
        let daysLeft = month == curMonth ? dim - Day.day(today) + 1 : (month > curMonth ? dim : 0)
        let spendBudget = spendBudgetTotal(b)
        let remaining = spendBudget - s.spent
        let (ws, we) = Day.week(today)
        let split = monthSplit(month)
        let goals: [J] = data.goals.sorted { ($0.due ?? "9999") < ($1.due ?? "9999") }.map {
            ["id": $0.id, "name": $0.name, "target": $0.target, "saved": $0.saved, "due": $0.due ?? NSNull()]
        }
        return [
            "demo": false, "month": month, "today": today,
            "categories": Categorize.categories.map { c -> J in
                var j: J = ["id": c.id, "label": c.label, "group": c.group]
                if let mine = Categorize.customInfo(c.id) { j["icon"] = mine.icon; j["color"] = mine.color; j["custom"] = true }
                return j
            },
            "summary": s.json, "budgets": b, "spend_budget": spendBudget,
            "days_left": daysLeft, "safe_per_day": daysLeft > 0 ? r2(max(0, remaining) / Double(daysLeft)) : NSNull() as Any,
            "remaining": r2(remaining),
            "week": ["start": ws, "end": we, "spent": r2(summarize(ws, we).spent), "allowance": r2(weeklyAllowance(b))],
            "goals": goals, "eb_configured": ebConfigured, "eb_accounts": ebAccountsJSON(),
            // Money from the last 10 days of a month is for the next one, so it's never counted twice.
            "income_for_month": r2(summarize(Day.add(start, days: -10), Day.add(end, days: -10)).income),
            "owed_to_you": owedToYou(), "has_data": !data.transactions.isEmpty, "cash": cashWallet(start, end), "balance": balancesJSON(),
            "bills_spent": r2(split.bills), "everyday_spent": r2(split.everyday),
            "bills_budget": r2(split.billBudget), "everyday_budget": r2(split.everydayBudget),
        ]
    }

    /// Every month from your first transaction to this one: spent (needs + wants), income, saved.
    func monthTotals() -> [J] {
        let cur = String(Day.today.prefix(7))
        guard let first = data.transactions.map(\.date).min().map({ String($0.prefix(7)) }) else {
            return [["month": cur, "spent": 0.0, "income": 0.0, "saved": 0.0, "count": 0]]
        }
        var out: [J] = []
        var m = min(first, cur)
        while m <= cur {
            let (s, e) = Day.monthBounds(m)
            let x = summarize(s, e)
            out.append(["month": m, "spent": r2(x.spent), "income": r2(x.income), "saved": r2(x.saved), "count": x.count])
            m = String(Day.add(e, days: 1).prefix(7))
        }
        return out
    }

    // MARK: Moving your data from the Mac

    /// Reads the file made on the Mac by `export_for_phone.py`: your transactions, rules, budgets, goals,
    /// challenges and bank connection (including the Enable Banking key, which goes into the Keychain).
    func importTransfer(_ file: Data) throws -> J {
        guard let t = try JSONSerialization.jsonObject(with: file) as? J, (t["format"] as? String) == "sprout-transfer-1" else {
            throw APIError(message: "That isn't a Sprout transfer file. Make one on your Mac with export_for_phone.py.")
        }
        var d = LocalData()
        for r in (t["transactions"] as? [J]) ?? [] {
            guard let id = r["id"] as? String, let date = r["date"] as? String, let amount = r["amount"] as? Double else { continue }
            d.transactions.append(StoredTx(
                id: id, date: Day.purchase(r["raw_name"] as? String ?? "", booked: date), amount: amount, currency: r["currency"] as? String ?? "EUR", rawName: r["raw_name"] as? String ?? "",
                merchant: r["merchant"] as? String ?? "", autoCategory: r["auto_category"] as? String ?? "other",
                categoryOverride: r["category_override"] as? String, source: r["source"] as? String ?? "manual",
                accountId: r["account_id"] as? String, pending: (r["pending"] as? Int ?? 0) != 0,
                dedupeKey: r["dedupe_key"] as? String ?? "", createdAt: r["created_at"] as? String ?? ""))
        }
        d.merchantRules = (t["merchant_rules"] as? [String: String]) ?? [:]
        d.budgets = ((t["budgets"] as? [String: Any]) ?? [:]).compactMapValues { Double("\($0)") }
        for g in (t["goals"] as? [J]) ?? [] {
            guard let id = g["id"] as? String, let name = g["name"] as? String else { continue }
            d.goals.append(StoredGoal(id: id, name: name, target: Double("\(g["target"] ?? 0)") ?? 0,
                                      saved: Double("\(g["saved"] ?? 0)") ?? 0, due: g["due"] as? String))
        }
        let st = (t["settings"] as? J) ?? [:]
        d.settings.cashBaseline = st["cash_baseline"].flatMap { Double("\($0)") }
        d.settings.dticketPrice = st["dticket_price"].flatMap { Double("\($0)") } ?? 63
        d.settings.hasSemesterticket = (st["has_semesterticket"] as? Bool) ?? false
        d.settings.expectedIncome = st["expected_income"].flatMap { Double("\($0)") } ?? 0
        d.settings.lastAutoRun = st["last_auto_run"] as? String
        for a in (t["eb_accounts"] as? [J]) ?? [] {
            guard let uid = a["uid"] as? String, let sid = a["session_id"] as? String else { continue }
            d.ebAccounts.append(EBAccount(uid: uid, sessionId: sid, bank: a["bank"] as? String, name: a["name"] as? String,
                                          iban: a["iban"] as? String, currency: a["currency"] as? String, validUntil: a["valid_until"] as? String,
                                          lastSync: a["last_sync"] as? String, lastError: nil, syncedUntil: a["synced_until"] as? String,
                                          balance: a["balance"].flatMap { Double("\($0)") }, balanceType: a["balance_type"] as? String,
                                          balanceAt: a["balance_at"] as? String))
        }
        for (week, list) in (t["plans"] as? [String: [J]]) ?? [:] {
            d.plans[week] = list.compactMap { c in
                guard let id = c["id"] as? String, let key = c["key"] as? String else { return nil }
                return ChallengeDef(id: id, key: key, type: c["type"] as? String ?? "max", target: Double("\(c["target"] ?? 0)") ?? 0,
                                    unit: c["unit"] as? String ?? "eur", last: Double("\(c["last"] ?? 0)") ?? 0,
                                    title: c["title"] as? String ?? "", detail: c["detail"] as? String ?? "")
            }
        }
        if let eb = t["enablebanking"] as? J, let appId = eb["app_id"] as? String, let key = eb["key_pkcs1_der_b64"] as? String,
           Data(base64Encoded: key) != nil {
            d.settings.ebAppId = appId
            Keychain.set(key, for: EB.keyItem)
        }
        tokenCacheValue = nil
        try replaceAll(d)
        upgradeData()
        return ["transactions": d.transactions.count, "accounts": d.ebAccounts.count, "bank": d.settings.ebAppId != nil]
    }

    /// Everything on this phone as one file, for your own backup (Settings → Export backup).
    func exportBackup() throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(data)
    }

    /// Sync if the last one was 6 or more hours ago (what the Mac did in the background).
    func syncIfDue(minAge: TimeInterval = 6 * 3600, userPresent: Bool = false) async -> Bool {
        guard ebConfigured, !data.ebAccounts.isEmpty else { return false }
        let last = data.ebAccounts.compactMap { $0.lastSync.flatMap(Day.parseStamp) }.max()
            ?? data.settings.lastAutoRun.flatMap(Day.parseStamp)
        if let last, Date().timeIntervalSince(last) < minAge { return false }
        _ = await syncAll(userPresent: userPresent)
        return true
    }
}

extension Day {
    static func parseStamp(_ s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = .current
        for fmt in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss.SSSSSS", "yyyy-MM-dd HH:mm:ss"] {
            f.dateFormat = fmt
            if let d = f.date(from: s) { return d }
        }
        return nil
    }
}
