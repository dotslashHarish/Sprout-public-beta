import Charts
import SwiftUI

// Transactions: month by month. Insights: where the money went. Budget: your own limits.

struct TransactionsTab: View {
    var body: some View {
        MonthPage(title: "Transactions") { month, months in MonthlyTransactions(month: month, months: months) }
    }
}

struct InsightsTab: View {
    var body: some View {
        MonthPage(title: "Insights") { month, _ in InsightsPanel(month: month.wrappedValue) }
    }
}

/// A scrolling screen with the month switcher on top.
struct MonthPage<Content: View>: View {
    @EnvironmentObject var model: AppModel
    let title: String
    @ViewBuilder let content: (Binding<String>, [MonthTotal]) -> Content
    @State private var months: [MonthTotal] = []
    @State private var month: String = AppModel.monthString(Date())

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                MonthSwitcher(month: $month, months: months)
                content($month, months)
            }
            .sensoryFeedback(.selection, trigger: month)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .navigationTitle(title)
        .screenBackground()
        .task { await loadMonths() }
        .refreshable { await model.pullToRefresh(); await loadMonths() }
    }

    func loadMonths() async {
        do {
            let m: [MonthTotal] = try await model.api.get("api/months")
            let firstLoad = months.isEmpty
            months = m
            // Open on the newest month that has spending, so the charts are never blank at the start of a month.
            if firstLoad, let cur = m.first(where: { $0.month == month }), cur.spent == 0,
               let latest = m.last(where: { $0.spent > 0 }) {
                month = latest.month
            }
        } catch { model.message = error.localizedDescription }
    }
}

/// ‹ November 2026 › with the arrows limited to months you have data for.
struct MonthSwitcher: View {
    @Binding var month: String
    let months: [MonthTotal]
    var index: Int? { months.firstIndex { $0.month == month } }
    @State private var backTaps = 0
    @State private var forwardTaps = 0
    @State private var direction = 1
    var body: some View {
        HStack {
            Button { step(-1) } label: {
                Image(systemName: "chevron.left").font(.body.weight(.semibold)).frame(width: 40, height: 40)
                    .symbolEffect(.bounce, options: .nonRepeating, value: backTaps)
            }
            .disabled((index ?? 0) <= 0)
            .accessibilityLabel("Previous month")
            Spacer()
            Text(Dates.month(month)).font(.headline)
                .contentTransition(.numericText(countsDown: direction < 0))
                .animation(Motion.spring, value: month)
            Spacer()
            Button { step(1) } label: {
                Image(systemName: "chevron.right").font(.body.weight(.semibold)).frame(width: 40, height: 40)
                    .symbolEffect(.bounce, options: .nonRepeating, value: forwardTaps)
            }
            .disabled(index == nil || index! >= months.count - 1)
            .accessibilityLabel("Next month")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
        #if os(iOS)
        .glassEffect(.regular.interactive(), in: Capsule())
        #else
        .background(Theme.card, in: Capsule())
        #endif
    }
    func step(_ d: Int) {
        guard let i = index, months.indices.contains(i + d) else { return }
        direction = d
        if d < 0 { backTaps += 1 } else { forwardTaps += 1 }
        withAnimation(Motion.spring) { month = months[i + d].month }
    }
}

// MARK: Transactions, month by month

struct MonthlyTransactions: View {
    @EnvironmentObject var model: AppModel
    @Binding var month: String
    let months: [MonthTotal]
    @State private var items: [Transaction] = []
    @State private var search = ""
    @State private var showAdd = false
    @State private var editing: Transaction?
    @Namespace private var zoom

    var shown: [Transaction] {
        let q = search.lowercased()
        return q.isEmpty ? items : items.filter { $0.merchant.lowercased().contains(q) || $0.rawName.lowercased().contains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            MonthBarsCard(months: months, selected: $month).appear(0).scrollFade()

            let out = items.filter { $0.amount < 0 }.reduce(0) { $0 - $1.amount }
            let inn = items.filter { $0.amount > 0 }.reduce(0) { $0 + $1.amount }
            HStack(spacing: 12) {
                mini("Money out", Money.format(out))
                mini("Money in", Money.format(inn))
                mini("Transactions", "\(items.count)")
            }
            .appear(1)

            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search stores", text: $search).textInputAutocapitalizationNever()
                }
                .padding(10)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                Button { showAdd = true } label: {
                    Image(systemName: "plus").font(.body.weight(.bold)).frame(width: 42, height: 42)
                }
                #if os(iOS)
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: Circle())
                #else
                .buttonStyle(.ink)
                #endif
                .accessibilityLabel("Add a transaction")
            }

            if shown.isEmpty {
                Text(search.isEmpty ? "No transactions in \(Dates.month(month))." : "Nothing matches “\(search)”.")
                    .font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 20).frame(maxWidth: .infinity)
            }
            DayList(items: shown, zoom: zoom, firstIndex: 2) { editing = $0 }
            Text("Tap a transaction to split it, change its category, or see everything from that store.").font(.caption).foregroundStyle(.secondary)
        }
        .task(id: month) { await load() }
        .onChange(of: model.lastUpdated) { _, _ in Task { await load() } }
        .sheet(isPresented: $showAdd) { AddTransactionView { await load() } }
        .sheet(item: $editing) { t in
            CategorizeSheet(t: t) { await load() }
                .zoomFrom(t.id, in: zoom)   // opens out of the row you tapped
        }
    }

    func mini(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.subheadline.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    func load() async {
        do {
            let t: [Transaction] = try await model.api.get("api/transactions", query: ["month": month])
            withAnimation(Motion.spring) { items = t }
        } catch { model.message = error.localizedDescription }
    }
}

extension View {
    @ViewBuilder func textInputAutocapitalizationNever() -> some View {
        #if os(iOS)
        self.textInputAutocapitalization(.never).autocorrectionDisabled()
        #else
        self
        #endif
    }
}

struct TxLine: View {
    @EnvironmentObject var model: AppModel
    let t: Transaction
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            StoreMark(store: t.merchant, raw: t.rawName, category: t.category, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(t.merchant).font(.subheadline.weight(.medium)).lineLimit(1)
                    if t.source == "cash" { Pill(text: "cash") }
                    if t.source == "friend" { Pill(text: "friend paid") }
                    if t.pending == 1 && t.category != "pending" { Pill(text: "pending") }
                }
                Text((model.state?.label(for: t.category) ?? t.category)
                     + (t.splitPeople.map { " · your part of \(Money.format(-(t.fullAmount ?? t.amount))), split by \($0)" } ?? ""))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(Money.format(t.amount)).font(.subheadline).monospacedDigit()
                .foregroundStyle(t.amount > 0 ? Theme.accent : .primary)
                .layoutPriority(1)
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .contentShape(Rectangle())
    }
}

/// Monthly spending as bars; tap a bar to open that month. Newest months on the right, scrolls sideways
/// when there are many, so bars never get squeezed on a phone.
struct MonthBarsCard: View {
    let months: [MonthTotal]
    @Binding var selected: String
    @State private var grown = false
    private static let abbr: DateFormatter = { let f = DateFormatter(); f.dateFormat = "MMM"; f.locale = Locale(identifier: "en_GB"); return f }()

    func short(_ m: String) -> String { Dates.date(m + "-01").map { Self.abbr.string(from: $0) } ?? m }

    var body: some View {
        Card(title: "Spending by month", trailing: months.first(where: { $0.month == selected }).map { Money.format($0.spent, whole: true) }) {
            if months.allSatisfy({ $0.spent == 0 }) {
                Text("No spending recorded yet.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                let top = max(1, months.map(\.spent).max() ?? 1)
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .bottom, spacing: 10) {
                            ForEach(Array(months.enumerated()), id: \.element.id) { i, m in
                                let on = m.month == selected
                                Button { withAnimation(Motion.spring) { selected = m.month } } label: {
                                    VStack(spacing: 6) {
                                        Text(Money.format(m.spent, whole: true))
                                            .font(.system(size: 10, weight: on ? .semibold : .regular)).monospacedDigit()
                                            .foregroundStyle(on ? .primary : .secondary).lineLimit(1).fixedSize()
                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                            .fill(on ? Theme.accent : Theme.accent.opacity(0.3))
                                            .frame(width: 34, height: max(4, 120 * m.spent / top * (grown ? 1 : 0)))
                                            // Bars spring up one after another, newest first.
                                            .animation(.spring(response: 0.6, dampingFraction: 0.72).delay(0.1 + 0.05 * Double(min(months.count - 1 - i, 8))), value: grown)
                                        Text(short(m.month)).font(.caption2.weight(on ? .bold : .regular))
                                            .foregroundStyle(on ? .primary : .secondary)
                                    }
                                    .frame(minWidth: 44)
                                }
                                .buttonStyle(.plain)
                                .id(m.month)
                                .accessibilityLabel("\(Dates.month(m.month)): \(Money.format(m.spent, whole: true)) spent")
                            }
                        }
                        .frame(height: 170, alignment: .bottom)
                        .padding(.horizontal, 2)
                    }
                    .onAppear { proxy.scrollTo(selected, anchor: .trailing) }
                    .onReveal { grown = true } reset: { grown = false }
                    .onChange(of: selected) { _, m in withAnimation { proxy.scrollTo(m, anchor: .center) } }
                }
            }
        }
    }
}

/// Change one transaction's category, or every purchase at that store.
struct CategorizeSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let t: Transaction
    var onDone: () async -> Void
    @State private var category = ""
    @State private var wholeStore = false
    @State private var newCategory = false
    var group: String { model.state?.categories.first { $0.id == t.category }?.group ?? "" }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        StoreMark(store: t.merchant, raw: t.rawName, category: t.category, size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.merchant).font(.headline)
                            Text(Money.format(t.amount)).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                    NavigationLink {
                        StorePicker { name, _ in
                            Task {
                                await model.setStore(t, to: name)
                                await onDone()
                                dismiss()
                            }
                        }
                    } label: { LabeledContent("Store", value: t.rawName == "Card payment" && t.merchant == "Card payment" ? "Choose" : t.merchant) }
                    LabeledContent("Date", value: Dates.long(t.date))
                    Text(t.rawName).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                }
                #if os(iOS)
                if t.splitPeople != nil || (t.amount < 0 && t.source != "friend" && ["needs", "wants"].contains(group)) {
                    Section {
                        if let n = t.splitPeople {
                            NavigationLink { OwedView() } label: { Label("Split by \(n) people", systemImage: "person.2.fill") }
                        } else {
                            NavigationLink { SplitEditor(t: t) { dismiss() } } label: { Label("Split this bill", systemImage: "person.2.fill") }
                        }
                    }
                }
                #endif
                Section {
                    Picker("Category", selection: $category) {
                        if category == "pending" { Text("Choose…").tag("pending") }
                        ForEach(model.state?.choices ?? []) { Text($0.label).tag($0.id) }
                    }
                    #if os(iOS)
                    Button { newCategory = true } label: { Label("New category", systemImage: "plus.circle") }
                    #endif
                    if t.pending == 0 && t.merchant != "Card payment" {
                        Toggle("Every purchase at \(t.merchant)", isOn: $wholeStore).tint(Theme.accent)
                    }
                } footer: {
                    if t.pending == 1 {
                        Text("Your bank hasn't booked this payment yet. Sprout keeps the category you choose when it does.")
                    } else {
                        Text(wholeStore ? "Past and future purchases at \(t.merchant) use this category." : "Only this transaction changes.")
                    }
                }
                Section("See all transactions") {
                    let spending = ["needs", "wants"].contains(group), month = String(t.date.prefix(7))
                    let label = model.state?.label(for: t.category) ?? t.category
                    NavigationLink {
                        FilteredTransactions(filter: TxFilter(title: t.merchant, month: month, category: t.category, store: t.merchant,
                                                              stores: [t.merchant], spendingOnly: spending))
                    } label: { Label(t.merchant, systemImage: "storefront.fill") }
                    NavigationLink {
                        FilteredTransactions(filter: TxFilter(title: label, month: month, category: t.category,
                                                              categories: [t.category], spendingOnly: spending))
                    } label: { Label(label, systemImage: Theme.style(t.category).icon) }
                }
            }
            .navigationTitle("Transaction")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            if wholeStore { await model.setStoreCategory(t.merchant, to: category) }
                            else { await model.setCategory(t, to: category) }
                            await onDone()
                            dismiss()
                        }
                    }
                    .disabled(category.isEmpty || category == "pending")
                }
            }
            .onAppear { if category.isEmpty { category = t.category } }
            #if os(iOS)
            .sheet(isPresented: $newCategory) { CategoryEditor { id in category = id } }
            #endif
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: Insights

struct InsightsPanel: View {
    @EnvironmentObject var model: AppModel
    let month: String
    @Namespace private var zoom
    @State private var state: AppState?
    @State private var recurring: [Recurring] = []
    @State private var open: TxFilter?      // the category or store you tapped

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let s = state {
                CategoryDonutCard(state: s, zoom: zoom) { open = $0 }.appear(0).scrollFade().id("donut-\(month)")
                StoreBarsCard(state: s, zoom: zoom) { open = $0 }.appear(1).scrollFade().id("stores-\(month)")
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 200)
            }
            if let advice = model.currentReport?.advice, !advice.isEmpty {
                Card(title: "Your insights") { TipsList(tips: advice) }.appear(2).scrollFade()
            }
            if !recurring.isEmpty {
                Card(title: "Regular payments", trailing: "\(Money.format(recurring.reduce(0) { $0 + $1.monthly }, whole: true))/mo") {
                    VStack(spacing: 8) {
                        ForEach(recurring) { r in
                            Button {
                                open = TxFilter(title: r.merchant, month: month, category: r.category, store: r.merchant, stores: [r.merchant])
                            } label: { HStack(spacing: 10) {
                                StoreMark(store: r.merchant, category: r.category, size: 28)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(r.merchant).font(.subheadline).lineLimit(1)
                                    // So rent shows as Rent, not as a subscription.
                                    Text(model.state?.label(for: r.category) ?? r.category).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text("\(Money.format(r.monthly))/mo").font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                            }.contentShape(Rectangle()) }
                            .buttonStyle(.press)
                        }
                    }
                }
                .appear(3)
            }
            #if os(iOS)
            if month < AppModel.monthString(Date()) {
                Button { AppRouter.shared.recapMonth = month } label: {
                    HStack {
                        Label("\(Dates.month(month)) recap", systemImage: "sparkles")
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .padding(16)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                }
                .buttonStyle(.press)
                .appear(4)
            }
            #endif
            #if os(iOS)
            NavigationLink { TaxView() } label: {
                HStack {
                    Label("Tax estimate", systemImage: "percent")
                    Text("BETA").font(.caption2.weight(.bold)).padding(.horizontal, 6).padding(.vertical, 2)
                        .foregroundStyle(Theme.orange).background(Theme.orange.opacity(0.16), in: Capsule())
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .padding(16)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            }
            .buttonStyle(.press)
            .appear(4)
            #endif
            NavigationLink {
                ReportsView().zoomFrom("reports", in: zoom)
            } label: {
                HStack {
                    Label("Weekly reports", systemImage: "calendar")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .padding(16)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                .zoomSource("reports", in: zoom)
            }
            .buttonStyle(.press)
            .appear(4)
        }
        .navigationDestination(item: $open) { f in FilteredTransactions(filter: f).zoomFrom(f.id, in: zoom) }
        .task(id: month) { await load() }
        .onChange(of: model.lastUpdated) { _, _ in Task { await load() } }
    }

    func load() async {
        do {
            let s: AppState = try await model.api.get("api/state", query: ["month": month])
            let r: [Recurring] = try await model.api.get("api/recurring")
            withAnimation(Motion.spring) { state = s; recurring = r }
        } catch { model.message = error.localizedDescription }
    }
}

struct Slice: Identifiable {
    let id: String
    let label: String
    let amount: Double
    let color: Color
}

/// Every category you spent on, each in its own colour. The list underneath has the amounts.
struct CategoryDonutCard: View {
    let state: AppState
    let zoom: Namespace.ID
    let onOpen: (TxFilter) -> Void
    @State private var picked: String?

    var slices: [Slice] {
        let cats = state.categories.filter { $0.group == "needs" || $0.group == "wants" }
            .map { ($0, state.summary.byCat[$0.id] ?? 0) }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }
        return cats.map { c in Slice(id: c.0.id, label: c.0.label, amount: c.1, color: Theme.style(c.0.id).color) }
    }

    private func filter(_ s: Slice) -> TxFilter {
        TxFilter(title: s.label, month: state.month, category: s.id, categories: [s.id])
    }
    private func open(_ s: Slice) {
        withAnimation(Motion.quick) { picked = s.id }
        onOpen(filter(s))
    }

    var body: some View {
        let data = slices
        let total = data.reduce(0) { $0 + $1.amount }
        Card(title: "Spent by category", trailing: total > 0 ? Money.format(total, whole: true) : nil) {
            if data.isEmpty {
                Text("No spending in \(Dates.month(state.month)).").font(.subheadline).foregroundStyle(.secondary)
            } else {
                let focus = data.first { $0.id == picked }
                DonutChart(items: data.map { .init(id: $0.id, value: $0.amount, color: $0.color) }, highlighted: picked, thickness: 30) { id in
                    if let s = data.first(where: { $0.id == id }) { open(s) }
                }
                    .sensoryFeedback(.selection, trigger: picked) { _, new in new != nil }
                    .onReveal { withAnimation(Motion.spring) { picked = nil } }
                    .frame(width: 210, height: 210)
                    .overlay {
                        VStack(spacing: 2) {
                            Text(Money.format(focus?.amount ?? total, whole: true)).font(.title3.weight(.bold)).monospacedDigit()
                                .contentTransition(.numericText(value: focus?.amount ?? total))
                            Text(focus?.label ?? "spent").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                .multilineTextAlignment(.center).frame(maxWidth: 120)
                        }
                        .animation(Motion.spring, value: picked)
                        .allowsHitTesting(false)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .accessibilityElement()
                    .accessibilityLabel(data.map { "\($0.label) \(Int(($0.amount / total * 100).rounded())) percent" }.joined(separator: ", "))
                VStack(spacing: 2) {
                    ForEach(data) { s in
                        Button { open(s) } label: {
                            HStack(spacing: 10) {
                                CategoryIcon(category: s.id, size: 26)
                                Text(s.label).font(.subheadline).lineLimit(1)
                                Spacer(minLength: 8)
                                Text(Money.format(s.amount)).font(.subheadline).monospacedDigit()
                                Text("\(Int((s.amount / total * 100).rounded()))%").font(.caption).foregroundStyle(.secondary)
                                    .monospacedDigit().frame(width: 38, alignment: .trailing)
                                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 6).padding(.horizontal, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.press)
                        .zoomSource(filter(s).id, in: zoom)
                    }
                }
            }
        }
    }
}

/// Where you shopped: a pie with each store's logo next to its slice, then every store with its amount.
struct StoreBarsCard: View {
    let state: AppState
    let zoom: Namespace.ID
    let onOpen: (TxFilter) -> Void
    @State private var showAll = false
    @State private var picked: String?

    /// Colours repeat once there are many stores, but never side by side (the last slice also touches the first).
    private static func color(_ i: Int, of n: Int) -> Color {
        let k = Theme.slots.count
        return Theme.slots[i == n - 1 && i > 0 && i % k == 0 ? 2 : i % k]
    }
    /// Rent and insurance aren't shops and would dwarf the rest of the pie. They stay in the list below it.
    private static let notShops: Set<String> = ["housing", "insurance"]

    var body: some View {
        let all = state.summary.stores.filter { $0.total > 0 }
        let shops = all.filter { !Self.notShops.contains($0.category) }
        let colors = Dictionary(shops.enumerated().map { ($1.merchant, Self.color($0, of: shops.count)) }, uniquingKeysWith: { a, _ in a })
        let stores = showAll ? all : Array(all.prefix(8))
        let top = max(1, all.first?.total ?? 1)
        Card(title: "Spent by store", trailing: all.isEmpty ? nil : "\(all.count) store\(all.count == 1 ? "" : "s")") {
            if all.isEmpty {
                Text("No purchases in \(Dates.month(state.month)).").font(.subheadline).foregroundStyle(.secondary)
            } else {
                if !shops.isEmpty { VStack(spacing: 12) { pie(shops, colors) }.revealWhenSeen() }
                VStack(spacing: 4) {
                    ForEach(stores) { s in
                        Button { open(s) } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(alignment: .center, spacing: 10) {
                                    StoreMark(store: s.merchant, category: s.category, size: 28)
                                    Text(s.merchant).font(.subheadline.weight(.medium)).lineLimit(1)
                                    Spacer(minLength: 8)
                                    Text(Money.format(s.total)).font(.subheadline).monospacedDigit()
                                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                                }
                                Meter(fraction: s.total / top, tint: colors[s.merchant] ?? Theme.other, height: 8)
                                Text("\(s.count) purchase\(s.count == 1 ? "" : "s") · \(state.label(for: s.category))")
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .padding(6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.press)
                        .zoomSource("s-" + s.merchant, in: zoom)
                        .accessibilityElement(children: .combine)
                    }
                    if all.count > 8 {
                        Button(showAll ? "Show top 8" : "Show all \(all.count) stores") { withAnimation(Motion.spring) { showAll.toggle() } }
                            .font(.subheadline.weight(.medium))
                            .padding(6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: picked) { _, new in new != nil }
        .onReveal { withAnimation(Motion.spring) { picked = nil } }
    }

    private func open(_ s: StoreStat) {
        withAnimation(Motion.quick) { picked = s.merchant }
        onOpen(TxFilter(title: s.merchant, month: state.month, category: s.category, store: s.merchant, stores: [s.merchant]))
    }

    @ViewBuilder
    private func pie(_ shops: [StoreStat], _ colors: [String: Color]) -> some View {
        let total = shops.reduce(0) { $0 + $1.total }
        let items = shops.map { DonutChart.Item(id: $0.merchant, value: $0.total, color: colors[$0.merchant] ?? Theme.other) }
        let amount = items.first { $0.id == picked }?.value ?? total
        let size: CGFloat = 188, ring = size / 2 + 24
        DonutChart(items: items, highlighted: items.contains { $0.id == picked } ? picked : nil, thickness: 28) { id in
            if let s = shops.first(where: { $0.merchant == id }) { open(s) }
        }
            .frame(width: size, height: size)
            .overlay {
                VStack(spacing: 2) {
                    Text(Money.format(amount, whole: true)).font(.title3.weight(.bold)).monospacedDigit()
                        .contentTransition(.numericText(value: amount))
                    Text(items.first { $0.id == picked }?.id ?? "in stores").font(.caption).foregroundStyle(.secondary)
                        .lineLimit(2).multilineTextAlignment(.center).frame(maxWidth: 104)
                }
                .allowsHitTesting(false)
            }
            .overlay {
                ForEach(Array(logos(shops, total).enumerated()), id: \.element.0.merchant) { i, spot in
                    let (s, turn) = spot
                    Button { open(s) } label: { StoreMark(store: s.merchant, category: s.category, size: 30) }
                        .buttonStyle(.press)
                        .scaleEffect(picked == s.merchant ? 1.15 : 1)
                        .modifier(PopIn(delay: 0.35 + 0.07 * Double(i)))
                        .offset(x: sin(turn * 2 * .pi) * (ring + (picked == s.merchant ? 7 : 0)),
                                y: -cos(turn * 2 * .pi) * (ring + (picked == s.merchant ? 7 : 0)))
                        .accessibilityHidden(true)
                }
            }
            .frame(width: size + 82, height: size + 82)
            .frame(maxWidth: .infinity)
        if shops.count < state.summary.stores.filter({ $0.total > 0 }).count {
            Text("The chart leaves out rent and insurance.").font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
        }
    }

    /// Each store's logo sits beside the middle of its slice. Biggest first; one that would overlap another is left out.
    private func logos(_ shops: [StoreStat], _ total: Double) -> [(StoreStat, Double)] {
        var out: [(StoreStat, Double)] = [], at = 0.0
        for s in shops {
            let part = s.total / max(total, 0.01), mid = at + part / 2
            at += part
            let clear = out.allSatisfy { let d = abs($0.1 - mid); return min(d, 1 - d) > 0.05 }
            if clear { out.append((s, mid)) }
        }
        return out
    }
}

/// Pops a small view in with a bounce when its screen opens.
struct PopIn: ViewModifier {
    var delay: Double
    @State private var shown = false
    func body(content: Content) -> some View {
        content.scaleEffect(shown ? 1 : 0.01).opacity(shown ? 1 : 0)
            .onReveal { withAnimation(.spring(response: 0.45, dampingFraction: 0.62).delay(delay)) { shown = true } } reset: { shown = false }
    }
}

// MARK: Budget

struct BudgetView: View {
    @EnvironmentObject var model: AppModel
    @State private var amounts: [String: String] = [:]
    @State private var suggestions: [BudgetSuggestion] = []
    @State private var dirty = false
    @FocusState private var focused: String?
    @State private var savedCount = 0
    @State private var justSaved = false

    var spendCats: [Category] { (model.state?.choices ?? []).filter { $0.group == "needs" || $0.group == "wants" } }
    var saveCats: [Category] { (model.state?.categories ?? []).filter { $0.group == "save" } }

    func value(_ id: String) -> Double {
        guard let typed = amounts[id] else { return model.state?.budgets[id] ?? 0 }   // before the fields are filled in
        return Double(typed.replacingOccurrences(of: ",", with: ".")) ?? 0
    }
    var total: Double { spendCats.reduce(0) { $0 + value($1.id) } }
    var spent: Double { model.state?.summary.spent ?? 0 }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
            if let s = model.state {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Left this month").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                                RollingMoney(value: total - spent).font(.system(size: 34, weight: .bold, design: .rounded))
                                    .fixedSize()
                                    .foregroundStyle(total - spent < 0 ? Theme.bad : .primary)
                                #if os(iOS)
                                HStack(spacing: 14) {
                                    ForEach(rings(s)) { r in
                                        HStack(spacing: 6) {
                                            Circle().fill(r.tint).frame(width: 9, height: 9)
                                            Text(r.id).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                #endif
                            }
                            .layoutPriority(1)   // the amount keeps its full size
                            Spacer(minLength: 0)
                            #if os(iOS)
                            BudgetRings(rings: rings(s))
                            #endif
                        }
                        #if os(macOS)
                        Meter(fraction: total > 0 ? spent / total : 0, tint: spent > total ? Theme.bad : (spent >= total * 0.8 ? Theme.warn : Theme.accent))
                        #endif
                        Text("\(Money.format(spent, whole: true)) spent of \(Money.format(total, whole: true)) budget in \(Dates.month(s.month)).")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                    .appear(0).scrollFade()
                section("Needs", spendCats.filter { $0.group == "needs" }, s).appear(1).scrollFade()
                section("Wants", spendCats.filter { $0.group == "wants" }, s).appear(2).scrollFade()
                section("Saving", saveCats, s, footer: "Saving doesn't count as spending, so it doesn't change what's left this month.").appear(3).scrollFade()
                if !suggestions.isEmpty {
                    Card(title: "Suggestions from your spending") {
                        ForEach(suggestions) { x in
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("\(x.label): \(Money.format(x.current, whole: true)) → \(Money.format(x.suggested, whole: true))").font(.subheadline.weight(.medium))
                                    Text(x.reason).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Use") { amounts[x.category] = format(x.suggested); dirty = true }
                                    .buttonStyle(.bordered).tint(.primary)
                            }
                        }
                    }
                    .appear(4).scrollFade()
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 300)
            }
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Budget")
        .keyboardDone()
        .screenBackground()
        .sensoryFeedback(.success, trigger: savedCount)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button { Task { await save() } } label: {
                    if justSaved {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                            .transition(.symbolEffect(.appear))
                    } else {
                        Text("Save").fontWeight(.semibold)
                    }
                }
                .disabled(!dirty && !justSaved)
                .animation(Motion.spring, value: justSaved)
            }
            #if os(iOS)
            #endif
        }
        .onAppear { if !dirty { fill() } }
        .onChange(of: model.state?.budgets) { _, _ in if !dirty { fill() } }
        .task { suggestions = (try? await model.api.get("api/budget_suggestions")) ?? [] }
    }

    #if os(iOS)
    /// Needs and Wants against the limits you set. Pending payments count as Wants until they're booked.
    func rings(_ s: AppState) -> [BudgetRings.Ring] {
        [("Needs", "needs", Theme.accent), ("Wants", "wants", Theme.pink)].map { name, group, color in
            let cats = s.categories.filter { $0.group == group }
            return BudgetRings.Ring(id: name, used: cats.reduce(0) { $0 + (s.summary.byCat[$1.id] ?? 0) },
                                    budget: cats.reduce(0) { $0 + value($1.id) }, color: color)
        }
    }
    #endif

    func section(_ title: String, _ cats: [Category], _ s: AppState, footer: String? = nil) -> some View {
        Card(title: title, trailing: Money.format(cats.reduce(0) { $0 + value($1.id) }, whole: true) + "/mo") {
            ForEach(Array(cats.enumerated()), id: \.element.id) { i, c in
                let used = s.summary.byCat[c.id] ?? 0
                let b = value(c.id)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 12) {
                        CategoryIcon(category: c.id, size: 32)
                        Text(c.label).font(.subheadline.weight(.medium))
                        Spacer()
                        HStack(spacing: 2) {
                            Text("€").foregroundStyle(.secondary)
                            TextField("0", text: binding(c.id))
                                #if os(iOS)
                                .keyboardType(.decimalPad)
                                #endif
                                .multilineTextAlignment(.trailing)
                                .monospacedDigit()
                                .frame(width: 70)
                                .focused($focused, equals: c.id)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    }
                    Meter(fraction: b > 0 ? used / b : (used > 0 ? 1 : 0), tint: used > b ? Theme.bad : (used >= b * 0.8 ? Theme.warn : Theme.style(c.id).color))
                    Text(b > 0 ? "\(Money.format(used, whole: true)) spent · \(used > b ? "\(Money.format(used - b, whole: true)) over" : "\(Money.format(b - used, whole: true)) left")"
                               : "\(Money.format(used, whole: true)) spent · no budget set")
                        .font(.caption).foregroundStyle(used > b ? Theme.bad : .secondary)
                }
                .padding(.vertical, 3)
                .revealWhenSeen()
                .appear(min(i + 2, 8))      // rows spring in one after another
                if i < cats.count - 1 { Divider() }
            }
            if let footer { Text(footer).font(.caption).foregroundStyle(.secondary) }
        }
    }

    func binding(_ id: String) -> Binding<String> {
        Binding(get: { amounts[id] ?? "" }, set: { amounts[id] = $0; dirty = true })
    }

    func format(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%.2f", v) }

    func fill() {
        guard let b = model.state?.budgets else { return }
        amounts = b.mapValues(format)
    }

    func save() async {
        focused = nil
        var out: [String: Double] = [:]
        for c in spendCats + saveCats { out[c.id] = max(0, value(c.id)) }
        await model.saveBudgets(out)
        savedCount += 1
        justSaved = true
        Task { try? await Task.sleep(for: .seconds(1.6)); justSaved = false }
        dirty = false
        fill()
        suggestions = (try? await model.api.get("api/budget_suggestions")) ?? []
    }
}
