#if os(iOS)
import SwiftUI

/// Everything about the cash in your wallet: how much you have, logging what you spend or get in cash,
/// correcting the amount after you count it, and this month's cash history.
struct CashView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var router = AppRouter.shared
    @State private var history: [Transaction] = []
    @State private var sheet: CashSheet?

    enum CashSheet: String, Identifiable { case got, count; var id: String { rawValue } }

    var cash: CashWallet? { model.state?.cash }
    static var thisMonth: String { AppModel.monthString(Date()) }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                wallet.appear(0)
                actions.appear(1)
                if let c = cash, c.unlogged30d >= 5 { unloggedHint(c.unlogged30d).appear(2) }
                historyCard.appear(3)
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 24)
        }
        .navigationTitle("Cash")
        .screenBackground()
        .refreshable { await model.refresh(); await load() }
        .task(id: model.lastUpdated) { await load() }
        .sheet(item: $sheet) { s in
            switch s {
            case .got: CashInSheet()
            case .count: CountCashSheet(current: cash?.balance ?? 0)
            }
        }
    }

    // MARK: Wallet

    var wallet: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("In your wallet")
                    .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                if cash?.set == false {
                    Text("Not counted yet").font(.caption).foregroundStyle(.secondary)
                }
            }
            RollingMoney(value: cash?.balance ?? 0).font(.system(size: 48, weight: .bold, design: .rounded))
            HStack(spacing: 8) {
                stat("Withdrawn", cash?.withdrawn ?? 0, "arrow.down.circle.fill", Theme.sky)
                stat("Spent in cash", cash?.spent ?? 0, "cart.fill", Theme.orange)
            }
            Text("This month · ATM withdrawals add to your wallet, cash you log takes from it.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }

    func stat(_ label: String, _ v: Double, _ icon: String, _ tint: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.caption).foregroundStyle(.secondary)
                Text(Money.format(v, whole: true)).font(.callout.weight(.semibold)).monospacedDigit()
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(Theme.cardRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: Actions

    var actions: some View {
        HStack(spacing: 10) {
            action("Spent", "minus.circle.fill", Theme.orange) { router.quickCash = true }
            action("Got cash", "plus.circle.fill", Theme.accent) { sheet = .got }
            action("Count it", "hand.raised.fingers.spread.fill", Theme.violet) { sheet = .count }
        }
    }

    func action(_ title: String, _ icon: String, _ tint: Color, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.title2).foregroundStyle(tint).symbolRenderingMode(.hierarchical)
                Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 16)
            .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.press)
    }

    func unloggedHint(_ v: Double) -> some View {
        Button { router.quickCash = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "questionmark.circle.fill").font(.title3).foregroundStyle(Theme.amber)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Money.format(v, whole: true)) of cash isn't logged yet").font(.subheadline.weight(.semibold))
                    Text("From ATM withdrawals in the last 30 days. Log what you spent it on so it counts in your budget.")
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(14)
            .background(Theme.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        }
        .buttonStyle(.press)
    }

    // MARK: History

    var historyCard: some View {
        Card(title: "Cash this month", trailing: history.isEmpty ? nil : "Swipe left to delete") {
            if history.isEmpty {
                Text("Nothing yet. Tap Spent when you pay with cash.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(history) { t in
                        CashRow(t: t, label: model.state?.label(for: t.category) ?? t.category)
                            .contextMenu {
                                if t.source == "cash" {
                                    Button(role: .destructive) { Task { await delete(t) } } label: { Label("Delete", systemImage: "trash") }
                                }
                            }
                            .swipeToDelete(enabled: t.source == "cash") { Task { await delete(t) } }
                        if t.id != history.last?.id { Divider().padding(.leading, 46) }
                    }
                }
            }
        }
    }

    func load() async {
        let all: [Transaction] = (try? await model.api.get("api/transactions", query: ["month": Self.thisMonth])) ?? []
        let rows = all.filter { $0.source == "cash" || $0.category == "cashout" }
        withAnimation(Motion.spring) { history = rows }
    }

    func delete(_ t: Transaction) async {
        await model.perform("Deleted \(Money.format(-t.amount)) cash") {
            let _: OK = try await model.api.send("DELETE", "api/transactions/\(t.id)")
        }
        await load()
    }
}

struct CashRow: View {
    let t: Transaction
    let label: String
    var atm: Bool { t.category == "cashout" }
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: atm ? "building.columns.fill" : (t.amount > 0 ? "plus" : "banknote"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(atm ? Theme.sky : (t.amount > 0 ? Theme.accent : Theme.orange))
                .frame(width: 34, height: 34)
                .background((atm ? Theme.sky : (t.amount > 0 ? Theme.accent : Theme.orange)).opacity(0.15), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(atm ? "ATM withdrawal" : t.merchant).font(.subheadline.weight(.medium)).lineLimit(1)
                Text("\(Dates.short(t.date)) · \(atm ? "into your wallet" : label)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            // ATM: money into the wallet, so show it as a plus.
            Text((atm || t.amount > 0 ? "+" : "−") + Money.format(abs(t.amount)))
                .font(.subheadline.weight(.semibold)).monospacedDigit()
                .foregroundStyle(atm || t.amount > 0 ? Theme.accent : .primary)
        }
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }
}

/// Swipe a row left to reveal Delete (rows here aren't in a List, so this does what List's swipe would).
private struct SwipeToDelete: ViewModifier {
    let enabled: Bool
    let onDelete: () -> Void
    @State private var offset: CGFloat = 0
    func body(content: Content) -> some View {
        if !enabled { content } else {
            ZStack(alignment: .trailing) {
                Button(role: .destructive) { withAnimation(Motion.spring) { offset = 0 }; onDelete() } label: {
                    Image(systemName: "trash.fill").foregroundStyle(.white).frame(width: 64).frame(maxHeight: .infinity)
                        .background(Theme.red, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .opacity(offset < -8 ? 1 : 0)
                content
                    .background(Theme.card)
                    .offset(x: offset)
                    .gesture(DragGesture(minimumDistance: 20)
                        .onChanged { g in if abs(g.translation.width) > abs(g.translation.height) { offset = min(0, max(-80, g.translation.width + (offset < -40 ? -72 : 0))) } }
                        .onEnded { _ in withAnimation(Motion.spring) { offset = offset < -40 ? -72 : 0 } })
            }
        }
    }
}

extension View {
    fileprivate func swipeToDelete(enabled: Bool, _ run: @escaping () -> Void) -> some View {
        modifier(SwipeToDelete(enabled: enabled, onDelete: run))
    }
}

// MARK: Sheets

/// Cash you received: a friend paying you back, money from home, selling something.
struct CashInSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var amount = ""
    @State private var note = ""
    @FocusState private var focused: Bool
    var value: Double { Double(amount.replacingOccurrences(of: ",", with: ".")) ?? 0 }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                BigAmount(amount: amount, caption: "Cash received")
                TextField("From? e.g. friend paid me back", text: $note).focused($focused).submitLabel(.done)
                    .padding(12).background(Theme.cardRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                Text("Goes into your wallet. It doesn't change your spending budget.")
                    .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 0)
                if !focused { AmountKeypad(amount: $amount).transition(.move(edge: .bottom).combined(with: .opacity)) }
                Button {
                    Task {
                        await model.addTransaction(description: note.isEmpty ? "Cash received" : note, amount: value, date: Date(),
                                                   moneyIn: true, cash: true, category: nil)
                        dismiss()
                    }
                } label: { Text("Add \(value > 0 ? Money.format(value) : "cash")").frame(maxWidth: .infinity) }
                .buttonStyle(.ink)
                .disabled(!(value > 0 && value <= 5000))
            }
            .padding(20)
            .animation(Motion.spring, value: focused)
            .navigationTitle("Got cash").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.large])
    }
}

/// You counted the notes and coins: the wallet is set to that from now on.
struct CountCashSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let current: Double
    @State private var amount = ""
    var value: Double? { Double(amount.replacingOccurrences(of: ",", with: ".")) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                BigAmount(amount: amount, caption: "I have")
                Text("Sprout thinks you have \(Money.format(current)). Count your notes and coins and enter the real amount: the wallet matches it from now on.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if let v = value, abs(v - current) >= 0.01 {
                    let diff = v - current
                    Text(diff < 0 ? "\(Money.format(-diff)) less than expected. Maybe something wasn't logged?" : "\(Money.format(diff)) more than expected.")
                        .font(.footnote.weight(.medium)).foregroundStyle(diff < 0 ? Theme.amber : Theme.accent)
                }
                Spacer(minLength: 0)
                AmountKeypad(amount: $amount)
                Button {
                    guard let v = value else { return }
                    Task { await model.setCashOnHand(v); dismiss() }
                } label: { Text("Set wallet to \(value.map { Money.format($0) } ?? "…")").frame(maxWidth: .infinity) }
                .buttonStyle(.ink)
                .disabled(!((value ?? -1) >= 0 && (value ?? 0) <= 20000))
            }
            .padding(20)
            .navigationTitle("Count your cash").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.large])
    }
}
#endif
