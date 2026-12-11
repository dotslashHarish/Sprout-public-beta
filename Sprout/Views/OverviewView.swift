import Charts
import SwiftUI

struct OverviewView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let s = model.state {
                    StatusLine()
                    BalanceHeader(state: s).appear(0).scrollFade()
                    #if os(iOS)
                    QuickStats(state: s).appear(1).scrollFade()
                    SpendLineCard().revealWhenSeen().appear(2).scrollFade()
                    OwedCard(total: s.owedToYou ?? 0).appear(3).scrollFade()
                    #else
                    QuickStats(state: s).appear(1).scrollFade()
                    #endif
                    ChallengesCard(plan: model.plan).revealWhenSeen().appear(3).scrollFade()
                    #if os(macOS)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 16, alignment: .top)], spacing: 16) {
                        CategoryChartCard(state: s)
                        StoreChartCard(state: s)
                    }
                    #endif
                    #if os(iOS)
                    LatestCard().appear(3).scrollFade()     // cash has its own tab
                    #else
                    CashWalletCard(cash: s.cash).appear(3).scrollFade()
                    #endif
                    if let advice = model.currentReport?.advice, !advice.isEmpty {
                        Card(title: "Insights") { TipsList(tips: Array(advice.prefix(3))) }.appear(4).scrollFade()
                    }
                } else if model.isLoading {
                    ProgressView("Loading your numbers…").frame(maxWidth: .infinity, minHeight: 300)
                } else {
                    #if os(iOS)
                    ContentUnavailableView("Couldn't load your numbers", systemImage: "exclamationmark.triangle",
                                           description: Text(model.message ?? "Pull down to try again."))
                    #else
                    ContentUnavailableView("Sprout isn't reachable", systemImage: "wifi.slash",
                                           description: Text(model.message ?? "Open Sprout on your Mac and try again."))
                    #endif
                }
            }
            .padding()
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
        }
        .screenBackground()
        .refreshable { await model.pullToRefresh() }  // on iPhone this also pulls new transactions from your bank
        .navigationTitle("Overview")
        #if os(iOS)
        .toolbar {   // the tab bar fits five, so Settings lives here
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink { PhoneSettingsView() } label: { Image(systemName: "gearshape").foregroundStyle(Color.primary) }.accessibilityLabel("Settings")
            }
        }
        #endif
    }
}

struct StatusLine: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        if model.isOffline, let at = model.lastUpdated {
            Label("Offline · showing numbers from \(at.formatted(date: .abbreviated, time: .shortened))", systemImage: "icloud.slash")
                .font(.caption).foregroundStyle(.secondary)
        } else if model.state?.demo == true {
            Label("Demo data", systemImage: "theatermasks").font(.caption).foregroundStyle(.secondary)
        } else if let last = model.lastBankSync {
            Label {
                Text(model.isLoading ? "Syncing…" : "Bank synced \(last.formatted(.relative(presentation: .named))) · pull down to sync")
                    .contentTransition(.opacity)
            } icon: {
                #if os(iOS)
                Image(systemName: "arrow.triangle.2.circlepath")
                    .symbolEffect(.rotate, options: .repeat(.continuous), isActive: model.isLoading)
                #else
                Image(systemName: "arrow.triangle.2.circlepath")
                #endif
            }
            .font(.caption).foregroundStyle(.secondary)
            .animation(Motion.spring, value: model.isLoading)
        }
    }
}

struct BalanceHeader: View {
    let state: AppState
    @State private var change: Double?      // shown for a few seconds after the balance moves
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Bank balance").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                if let c = change {
                    Label(Money.format(abs(c)), systemImage: c < 0 ? "arrow.down" : "arrow.up")
                        .font(.caption.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(c < 0 ? Theme.orange : Theme.accent)
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background((c < 0 ? Theme.orange : Theme.accent).opacity(0.16), in: Capsule())
                        .transition(.scale(scale: 0.6, anchor: .trailing).combined(with: .opacity))
                }
            }
            .frame(height: 24)
            if let total = state.balance?.total {
                RollingMoney(value: total).font(.system(size: 48, weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.7)
                Text("With \(Money.format(state.cash.balance)) cash: \(Money.format(total + state.cash.balance)) in total")
                    .font(.subheadline).foregroundStyle(.secondary)
                if let owed = state.owedToYou, owed < 0 {
                    Text("− \(Money.format(-owed)) you owe").font(.subheadline.weight(.medium)).foregroundStyle(Theme.orange)
                } else if let owed = state.owedToYou, owed > 0 {
                    Text("+ \(Money.format(owed)) owed to you").font(.subheadline.weight(.medium)).foregroundStyle(Theme.accent)
                }
                if let accounts = state.balance?.accounts, accounts.count > 1 {
                    ForEach(accounts, id: \.self) { a in
                        Text("\(a.bank ?? "Bank") ··\(a.ibanEnd ?? ""): \(Money.format(a.amount))").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else {
                Text("–").font(.system(size: 44, weight: .bold, design: .rounded))
                #if os(iOS)
                Text("Connect your bank in Settings to see your balance.").font(.subheadline).foregroundStyle(.secondary)
                #else
                Text("Connect your bank on your Mac to see your balance.").font(.subheadline).foregroundStyle(.secondary)
                #endif
            }
        }
        .onChange(of: state.balance?.total) { old, new in
            guard let old, let new, abs(new - old) >= 0.01 else { return }
            withAnimation(Motion.spring) { change = new - old }
        }
        .task(id: change) {
            guard change != nil else { return }
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { withAnimation(Motion.spring) { change = nil } }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }
}

struct QuickStats: View {
    let state: AppState
    var body: some View {
        // Month-based only: bills (rent, phone…) are paid once a month, so nothing here is split into weeks.
        let bills = state.billsSpent ?? 0, billsBudget = state.billsBudget ?? 0
        let everyday = state.everydaySpent ?? 0, everydayBudget = state.everydayBudget ?? 0
        // Income for this month starts 10 days before it, so a salary paid on the 25th counts for the month it pays for.
        let income = state.incomeForMonth ?? state.summary.income
        // Not a lazy grid: that would start the second row's animations late.
        VStack(spacing: 12) {
            HStack(spacing: 12) {
            stat("Left this month", state.remaining, color: Theme.accent, icon: "wallet.pass.fill",
                 sub: "of \(Money.format(state.spendBudget, whole: true)) budget", bad: state.remaining < 0,
                 part: state.spendBudget > 0 ? state.remaining / state.spendBudget : 0)
            stat("Spent", state.summary.spent, color: Theme.orange, icon: "arrow.up.right",
                 sub: income > 0 ? "of \(Money.format(income, whole: true)) income" : "\(state.daysLeft) days to go",
                 part: state.summary.spent / max(1, income > 0 ? income : state.spendBudget))
            }
            HStack(spacing: 12) {
            stat("Everyday left", everydayBudget - everyday, color: Theme.pink, icon: "cart.fill",
                 sub: "groceries, food, shopping…", bad: everyday > everydayBudget && everydayBudget > 0,
                 part: everydayBudget > 0 ? (everydayBudget - everyday) / everydayBudget : 0)
            stat("Bills paid", bills, color: Theme.violet, icon: "house.fill",
                 sub: "of \(Money.format(billsBudget, whole: true)): rent, phone…", part: billsBudget > 0 ? bills / billsBudget : 0)
            }
        }
    }
    func stat(_ label: String, _ amount: Double, color: Color, icon: String, sub: String, bad: Bool = false, part: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(color).bounceOnAppear(delay: 0.35)
                Text(label).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
            RollingMoney(value: amount, whole: true).font(.system(size: 28, weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(bad ? Theme.bad : .primary)
            Meter(fraction: max(0, part), tint: bad ? Theme.bad : color, height: 6)
            Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

// MARK: Challenges

struct ChallengesCard: View {
    let plan: Plan?
    var body: some View {
        Card(title: "This week's challenges", trailing: plan.map { "\(Dates.short($0.current.start)) – \(Dates.short($0.current.end))" }) {
            if let plan, !plan.current.challenges.isEmpty {
                ChallengeList(challenges: plan.current.challenges)
                if !plan.last.challenges.isEmpty {
                    Text("Last week you met \(plan.last.met ?? 0) of \(plan.last.challenges.count) challenges.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("Your first challenges appear once Sprout has a week of your transactions.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}

struct ChallengeList: View {
    let challenges: [Challenge]
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(challenges) { c in ChallengeRow(c: c) }
        }
    }
}

struct ChallengeRow: View {
    let c: Challenge
    var value: Double { c.value ?? 0 }
    var fraction: Double { c.target > 0 ? value / c.target : (value > 0 ? 1 : 0) }
    var statusText: (String, Bool) {
        switch c.status {
        case "met": return ("Done ✓", false)
        case "over": return ("Over", true)
        case "missed": return ("Missed", true)
        case "in_progress": return ("In progress", false)
        default: return ("On track", false)
        }
    }
    var tint: Color {
        if c.status == "over" || c.status == "missed" { return Theme.bad }
        if c.type == "max" && fraction >= 0.8 && c.status != "met" { return Theme.warn }
        return Theme.accent
    }
    func fmt(_ v: Double) -> String {
        switch c.unit {
        case "eur": return Money.format(v, whole: true)
        case "days": return "\(Int(v)) day\(Int(v) == 1 ? "" : "s")"
        default: return "\(Int(v))×"
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(c.title).font(.subheadline.weight(.semibold))
                Spacer()
                Pill(text: statusText.0, strong: statusText.1)
            }
            Meter(fraction: c.type == "max" && c.target == 0 ? (value > 0 ? 1 : 0) : fraction, tint: tint)
            Text("\(c.detail) \(fmt(value)) of \(fmt(c.target))\(c.type == "max" ? " max" : "").")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: Charts

struct CategorySlice: Identifiable {
    let id: String
    let label: String
    let amount: Double
    let color: Color
}

struct CategoryChartCard: View {
    let state: AppState
    var slices: [CategorySlice] {
        let cats = state.categories.filter { $0.group == "needs" || $0.group == "wants" }
            .map { ($0, state.summary.byCat[$0.id] ?? 0) }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }
        var out = cats.prefix(5).map { c in CategorySlice(id: c.0.id, label: c.0.label, amount: c.1, color: Theme.style(c.0.id).color) }
        let rest = cats.dropFirst(5)
        if !rest.isEmpty { out.append(CategorySlice(id: "other", label: "Other (\(rest.count))", amount: rest.reduce(0) { $0 + $1.1 }, color: Theme.other)) }
        return out
    }
    var body: some View {
        let data = slices
        let total = data.reduce(0) { $0 + $1.amount }
        Card(title: "Spending by category", trailing: total > 0 ? "\(Money.format(total, whole: true)) this month" : nil) {
            if data.isEmpty {
                Text("No spending this month yet.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                Chart(data) { s in
                    BarMark(x: .value("Amount", s.amount), y: .value("Month", "Spending"))
                        .foregroundStyle(s.color)
                }
                .chartXAxis(.hidden).chartYAxis(.hidden).chartLegend(.hidden)
                .frame(height: 16)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .accessibilityLabel(data.map { "\($0.label) \(Int(($0.amount / total * 100).rounded())) percent" }.joined(separator: ", "))
                VStack(spacing: 6) {
                    ForEach(data) { s in
                        HStack(spacing: 10) {
                            RoundedRectangle(cornerRadius: 3).fill(s.color).frame(width: 10, height: 10)
                            Text(s.label).font(.subheadline)
                            Spacer()
                            Text(Money.format(s.amount)).font(.subheadline).monospacedDigit()
                            Text("\(Int((s.amount / total * 100).rounded()))%").font(.caption).foregroundStyle(.secondary)
                                .monospacedDigit().frame(width: 36, alignment: .trailing)
                        }
                    }
                }
            }
        }
    }
}

struct StoreChartCard: View {
    let state: AppState
    var body: some View {
        let stores = Array(state.summary.stores.prefix(8))
        Card(title: "Spending by store", trailing: state.summary.stores.count > 8 ? "+ \(state.summary.stores.count - 8) more" : nil) {
            if stores.isEmpty {
                Text("No purchases this month yet.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                Chart(stores) { s in
                    BarMark(x: .value("Spent", s.total), y: .value("Store", s.merchant))
                        .foregroundStyle(Theme.accent)
                        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 0, bottomTrailingRadius: 4, topTrailingRadius: 4))
                        .annotation(position: .trailing, alignment: .leading) {
                            Text(Money.format(s.total, whole: true)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        }
                }
                .chartXAxis(.hidden)
                .chartYAxis { AxisMarks { _ in AxisValueLabel().font(.caption) } }
                .chartXScale(domain: 0...(stores.first!.total * 1.18))
                .frame(height: CGFloat(stores.count) * 30)
            }
        }
    }
}

// MARK: Cash wallet

struct CashWalletCard: View {
    @EnvironmentObject var model: AppModel
    let cash: CashWallet
    @State private var amount = ""
    @State private var what = ""
    @FocusState private var focused: Bool

    var body: some View {
        Card(title: "Cash in your wallet") {
            Text(Money.format(cash.balance)).font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
            HStack(spacing: 8) {
                mini("Withdrawn", cash.withdrawn)
                mini("Cash spent", cash.spent)
                mini("Not logged", cash.unlogged30d)
            }
            HStack(spacing: 8) {
                TextField("€", text: $amount)
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .frame(width: 80)
                    .focused($focused)
                TextField("What for? e.g. kebab", text: $what).focused($focused)
                Button("Log cash") {
                    let v = Double(amount.replacingOccurrences(of: ",", with: ".")) ?? 0
                    guard v > 0 else { return }
                    let d = what
                    amount = ""; what = ""; focused = false
                    Task { await model.logCash(amount: v, description: d) }
                }
                .buttonStyle(.ink)
            }
            .textFieldStyle(.roundedBorder)
            Text("ATM withdrawals move money into your wallet. Spending counts when you log it here.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
    func mini(_ label: String, _ v: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(Money.format(v, whole: true)).font(.callout).monospacedDigit()
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct TipsList: View {
    let tips: [Tip]
    private static func icon(_ level: String) -> (String, Color) {
        switch level {
        case "warn": return ("exclamationmark", Theme.orange)
        case "good": return ("checkmark", Theme.accent)
        case "tip": return ("lightbulb.fill", Theme.amber)
        default: return ("info", Theme.sky)
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(tips, id: \.self) { t in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: Self.icon(t.level).0).font(.system(size: 14, weight: .semibold)).foregroundStyle(Self.icon(t.level).1)
                        .frame(width: 32, height: 32).background(Self.icon(t.level).1.opacity(0.16), in: Circle())
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(t.title).font(.subheadline.weight(.semibold))
                            Spacer()
                            if t.savingMonth >= 5 { Pill(text: "save ~\(Money.format(t.savingMonth, whole: true))/mo") }
                        }
                        Text(t.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}
