import SwiftUI

/// What you tapped in Insights (a category or a store), to show every transaction behind it.
struct TxFilter: Hashable, Identifiable {
    let title: String
    let month: String               // the month you were looking at
    var category: String            // for the icon
    var store: String? = nil        // for the logo
    var categories: Set<String> = []
    var stores: Set<String> = []
    var spendingOnly = true         // the same money the charts count
    var id: String { (store == nil ? "c-" : "s-") + title }
}

/// Every transaction for one category or store: the month you came from, or all time.
struct FilteredTransactions: View {
    @EnvironmentObject var model: AppModel
    let filter: TxFilter
    @State private var items: [Transaction] = []
    @State private var allTime = false
    @State private var loaded = false
    @State private var editing: Transaction?
    @Namespace private var zoom

    private var total: Double { items.reduce(0) { $0 - $1.amount } }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                header.appear(0)
                Picker("Show", selection: $allTime.animation(Motion.spring)) {
                    Text(Dates.month(filter.month)).tag(false)
                    Text("All time").tag(true)
                }
                .pickerStyle(.segmented)
                .sensoryFeedback(.selection, trigger: allTime)
                if items.isEmpty && loaded {
                    Text(allTime ? "No transactions yet." : "No transactions in \(Dates.month(filter.month)).")
                        .font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 20)
                }
                DayList(items: items, zoom: zoom) { editing = $0 }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
        }
        .navigationTitle(filter.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .screenBackground()
        .task(id: allTime) { await load() }
        .onChange(of: model.lastUpdated) { _, _ in Task { await load() } }
        .sheet(item: $editing) { t in
            CategorizeSheet(t: t) { await load() }.zoomFrom(t.id, in: zoom)
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            if let s = filter.store { StoreMark(store: s, category: filter.category, size: 52) }
            else { CategoryIcon(category: filter.category, size: 52) }
            VStack(alignment: .leading, spacing: 2) {
                RollingMoney(value: abs(total)).font(.system(size: 32, weight: .bold, design: .rounded))
                Text("\(items.count) transaction\(items.count == 1 ? "" : "s")"
                     + (items.count > 1 ? " · about \(Money.format(abs(total) / Double(items.count))) each" : ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }

    private func load() async {
        do {
            let all: [Transaction] = try await model.api.get("api/transactions", query: ["month": allTime ? "all" : filter.month])
            let spend = Set((model.state?.categories ?? []).filter { ["needs", "wants"].contains($0.group) }.map(\.id))
            let hits = all.filter {
                (filter.categories.isEmpty || filter.categories.contains($0.category))
                    && (filter.stores.isEmpty || filter.stores.contains($0.merchant))
                    && (!filter.spendingOnly || spend.contains($0.category))
            }
            guard !Task.isCancelled else { return }
            withAnimation(Motion.spring) { items = hits; loaded = true }
        } catch { if !Task.isCancelled { model.message = error.localizedDescription } }
    }
}

/// Transactions grouped by day, newest first.
struct DayList: View {
    let items: [Transaction]
    let zoom: Namespace.ID
    var firstIndex = 1              // where these cards come in the screen's entrance animation
    let onTap: (Transaction) -> Void

    private static func title(_ day: String) -> String {
        let year = String(day.prefix(4))
        return Dates.long(day) + (year == AppModel.monthString(Date()).prefix(4) ? "" : " \(year)")
    }

    var body: some View {
        let days = Dictionary(grouping: items, by: \.date).sorted { $0.key > $1.key }
        ForEach(Array(days.enumerated()), id: \.element.key) { i, group in
            let txs = group.value
            VStack(alignment: .leading, spacing: 0) {
                Text(Self.title(group.key)).font(.footnote.weight(.semibold)).foregroundStyle(.secondary).padding(.bottom, 6)
                VStack(spacing: 0) {
                    ForEach(Array(txs.enumerated()), id: \.element.id) { n, t in
                        Button { onTap(t) } label: { TxLine(t: t) }.buttonStyle(.press)
                            .zoomSource(t.id, in: zoom)
                        if n < txs.count - 1 { Divider().padding(.leading, 62) }
                    }
                }
                .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            }
            .transition(.opacity.combined(with: .move(edge: .bottom)))
            .appear(i < 8 ? i + firstIndex : 0)
            .scrollFade()
        }
    }
}
