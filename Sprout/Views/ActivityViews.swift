import SwiftUI

// MARK: Transactions

struct TransactionsView: View {
    @EnvironmentObject var model: AppModel
    var merchant: String? = nil
    @State private var items: [Transaction] = []
    @State private var search = ""
    @State private var loading = false
    @State private var showAdd = false

    var grouped: [(String, [Transaction])] {
        let q = search.lowercased()
        let filtered = q.isEmpty ? items : items.filter { $0.merchant.lowercased().contains(q) || $0.rawName.lowercased().contains(q) }
        return Dictionary(grouping: filtered, by: \.date).sorted { $0.key > $1.key }.map { ($0.key, $0.value) }
    }

    var body: some View {
        List {
            if items.isEmpty && !loading {
                Text("No transactions in \(Dates.month(model.month)).").foregroundStyle(.secondary)
            }
            ForEach(grouped, id: \.0) { day, txs in
                Section(Dates.long(day)) {
                    ForEach(txs) { t in TransactionRow(t: t, onChange: { await load() }) }
                }
            }
        }
        .searchable(text: $search, prompt: "Search stores")
        .navigationTitle(merchant ?? "Transactions")
        .screenBackground()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showAdd = true } label: { Label("Add", systemImage: "plus") }
            }
        }
        .sheet(isPresented: $showAdd) { AddTransactionView { await load() } }
        .task(id: model.month) { await load() }
        .refreshable { await load() }
        .overlay { if loading && items.isEmpty { ProgressView() } }
    }

    func load() async {
        loading = true
        defer { loading = false }
        var q = ["month": model.month]
        if let merchant { q["merchant"] = merchant }
        do { items = try await model.api.get("api/transactions", query: q) }
        catch { model.message = error.localizedDescription }
    }
}

struct TransactionRow: View {
    @EnvironmentObject var model: AppModel
    let t: Transaction
    var onChange: () async -> Void
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(t.merchant).font(.body.weight(.medium))
                    if t.source == "cash" { Pill(text: "cash") }
                    if t.pending == 1 { Pill(text: "pending") }
                }
                Text(model.state?.label(for: t.category) ?? t.category).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(Money.format(t.amount)).monospacedDigit()
                .foregroundStyle(t.amount > 0 ? Theme.accent : .primary)
        }
        .contextMenu {
            Menu("Change category") {
                ForEach(model.state?.choices ?? []) { c in
                    Button(c.label) { Task { await model.setCategory(t, to: c.id); await onChange() } }
                }
            }
            Menu("Always use for \(t.merchant)") {
                ForEach(model.state?.choices ?? []) { c in
                    Button(c.label) { Task { await model.setStoreCategory(t.merchant, to: c.id); await onChange() } }
                }
            }
        }
    }
}

struct AddTransactionView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    var onDone: () async -> Void
    @State private var desc = ""
    @State private var amount = ""
    @State private var date = Date()
    @State private var moneyIn = false
    @State private var cash = true
    @State private var category = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("Store or description", text: $desc)
                TextField("Amount (€)", text: $amount)
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                DatePicker("Date", selection: $date, displayedComponents: .date)
                Picker("Paid with", selection: $cash) { Text("Cash").tag(true); Text("Card / other").tag(false) }
                Picker("Type", selection: $moneyIn) { Text("Money out").tag(false); Text("Money in").tag(true) }
                Picker("Category", selection: $category) {
                    Text("Auto (from the store)").tag("")
                    ForEach(model.state?.choices ?? []) { Text($0.label).tag($0.id) }
                }
            }
            .navigationTitle("Add transaction")
            .keyboardDone()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        let v = Double(amount.replacingOccurrences(of: ",", with: ".")) ?? 0
                        guard v > 0 else { return }
                        Task {
                            await model.addTransaction(description: desc.isEmpty ? (cash ? "Cash" : "Transaction") : desc, amount: v,
                                                       date: date, moneyIn: moneyIn, cash: cash, category: category.isEmpty ? nil : category)
                            await onDone()
                            dismiss()
                        }
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 360)
        #endif
    }
}

// MARK: Stores

struct StoresView: View {
    @EnvironmentObject var model: AppModel
    @State private var days = 30
    @State private var data: StoresResponse?
    @State private var recurring: [Recurring] = []

    var body: some View {
        List {
            Section {
                Picker("Period", selection: $days) { Text("7 days").tag(7); Text("30 days").tag(30); Text("90 days").tag(90) }
                    .pickerStyle(.segmented)
            } footer: {
                if let d = data { Text("\(Money.format(d.spent)) across \(d.stores.count) stores. Long-press a store to set its category for every purchase.") }
            }
            if let d = data {
                let maxV = d.stores.first?.total ?? 1
                Section("Stores") {
                    ForEach(d.stores) { s in
                        NavigationLink { TransactionsView(merchant: s.merchant) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(s.merchant).font(.body.weight(.medium))
                                    Spacer()
                                    Text(Money.format(s.total)).monospacedDigit()
                                }
                                Meter(fraction: s.total / maxV)
                                Text("\(s.count) visit\(s.count == 1 ? "" : "s") · avg \(Money.format(s.avg ?? 0)) · \(model.state?.label(for: s.category) ?? s.category)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                        .contextMenu {
                            ForEach(model.state?.choices ?? []) { c in
                                Button(c.label) { Task { await model.setStoreCategory(s.merchant, to: c.id); await load() } }
                            }
                        }
                    }
                }
            }
            if !recurring.isEmpty {
                Section {
                    ForEach(recurring) { r in
                        HStack { Text(r.merchant); Spacer(); Text("\(Money.format(r.monthly))/mo").monospacedDigit().foregroundStyle(.secondary) }
                    }
                } header: { Text("Subscriptions & contracts") } footer: {
                    Text("About \(Money.format(recurring.reduce(0) { $0 + $1.monthly })) a month.")
                }
            }
        }
        .navigationTitle("Stores")
        .screenBackground()
        .task(id: days) { await load() }
        .refreshable { await load() }
    }

    func load() async {
        do {
            data = try await model.api.get("api/stores", query: ["days": String(days)])
            recurring = try await model.api.get("api/recurring")
        } catch { model.message = error.localizedDescription }
    }
}

// MARK: Weekly reports

struct ReportsView: View {
    @EnvironmentObject var model: AppModel
    @State private var weeks: [ReportSummary] = []
    @Namespace private var zoom

    var body: some View {
        List {
            Section {
                NavigationLink { ReportDetailView(week: "current").zoomFrom("current", in: zoom) } label: {
                    Label("This week so far", systemImage: "calendar")
                }
                .zoomSource("current", in: zoom)
            }
            Section("Past weeks") {
                if weeks.isEmpty { Text("Reports appear after your first full week.").foregroundStyle(.secondary) }
                ForEach(weeks) { w in
                    NavigationLink { ReportDetailView(week: w.week).zoomFrom(w.week, in: zoom) } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text("\(Dates.short(w.start)) – \(Dates.short(w.end))")
                                if w.hasCoach { Text("Coach note").font(.caption).foregroundStyle(.secondary) }
                            }
                            Spacer()
                            Text(Money.format(w.spent, whole: true)).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                    .zoomSource(w.week, in: zoom)
                }
            }
        }
        .navigationTitle("Weekly reports")
        .screenBackground()
        .task { await load() }
        .refreshable { await load() }
    }

    func load() async {
        do { weeks = try await model.api.get("api/reports") } catch { model.message = error.localizedDescription }
    }
}

struct ReportDetailView: View {
    @EnvironmentObject var model: AppModel
    let week: String
    @State private var report: Report?
    @State private var coachBusy = false

    var body: some View {
        ScrollView {
            if let r = report {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 10) {
                        kpi("Everyday", Money.format(r.everydaySpent ?? r.spent, whole: true))
                        kpi("Bills", Money.format(r.billsSpent ?? 0, whole: true))
                        kpi("vs last week", r.prevSpent > 0 ? String(format: "%+.0f%%", (r.spent - r.prevSpent) / r.prevSpent * 100) : "–")
                    }
                    if let ch = r.challenges, !ch.challenges.isEmpty {
                        Card(title: "Challenges", trailing: r.complete ? "\(ch.met ?? 0) of \(ch.challenges.count) met" : nil) {
                            ChallengeList(challenges: ch.challenges)
                        }
                    }
                    #if os(macOS)
                    // Written summaries from Claude: Mac only. Sprout on iPhone doesn't send anything to Claude.
                    if r.complete {
                        if let note = r.coach {
                            Card(title: "Note from your coach") { Text(note).font(.callout) }
                        } else {
                            Button(coachBusy ? "Writing…" : "Ask Claude for a written summary") { Task { await askCoach() } }
                                .disabled(coachBusy)
                        }
                    }
                    #endif
                    Card(title: "Advice") { TipsList(tips: r.advice) }
                    Card(title: "Stores") {
                        ForEach(r.stores) { s in
                            HStack { Text(s.merchant); Text("\(s.count)×").foregroundStyle(.secondary).font(.caption); Spacer(); Text(Money.format(s.total)).monospacedDigit() }
                        }
                    }
                    Card(title: "Categories") {
                        // What each category took this week. No weekly limits: monthly bills like rent would always look "over".
                        let cats = r.categories.filter { $0.category != "savings" && $0.spent > 0 }
                        let top = max(1, cats.map(\.spent).max() ?? 1)
                        ForEach(cats, id: \.self) { c in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack { Text(c.label); Spacer(); Text(Money.format(c.spent, whole: true)).monospacedDigit().font(.callout) }
                                Meter(fraction: c.spent / top, tint: Theme.style(c.category).color)
                            }
                        }
                    }
                    if let b = r.biggest {
                        Text("Biggest purchase: \(b.merchant), \(Money.format(b.amount)) on \(Dates.short(b.date)).").font(.callout)
                    }
                }
                .padding()
                .frame(maxWidth: 900)
                .frame(maxWidth: .infinity)
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 300)
            }
        }
        .navigationTitle(report.map { week == "current" ? "This week" : "Week of \(Dates.short($0.start))" } ?? "Report")
        .screenBackground()
        .task { await load() }
    }

    func kpi(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }

    func load() async {
        do { report = try await model.api.get(week == "current" ? "api/reports/current" : "api/reports/\(week)") }
        catch { model.message = error.localizedDescription }
    }

    func askCoach() async {
        coachBusy = true
        defer { coachBusy = false }
        do {
            let _: CoachResult = try await model.api.send("POST", "api/reports/\(week)/coach")
            await load()
        } catch { model.message = error.localizedDescription }
    }
}
