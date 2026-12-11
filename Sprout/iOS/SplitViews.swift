#if os(iOS)
import SwiftUI

private func euros(_ s: String) -> Double? { Double(s.replacingOccurrences(of: ",", with: ".")) }
private func plain(_ v: Double) -> String { String(format: "%.2f", v) }

/// On the Overview: what friends owe you. Opens the list where you change or settle it.
struct OwedCard: View {
    let total: Double
    var body: some View {
        NavigationLink { OwedView() } label: {
            HStack(spacing: 12) {
                Image(systemName: "person.2.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                    .frame(width: 36, height: 36).background(Theme.accent.opacity(0.16), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(total < 0 ? "You owe" : "Owed to you").font(.subheadline.weight(.medium))
                    Text(total != 0 ? "Tap to settle up or change it" : "Split costs with friends").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(Money.format(abs(total))).font(.headline).monospacedDigit()
                    .foregroundStyle(total > 0 ? Theme.accent : total < 0 ? Theme.orange : .primary)
                    .contentTransition(.numericText(value: total)).animation(Motion.spring, value: total)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(14)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        }
        .buttonStyle(.press)
    }
}

/// Everything you're owed, what's been paid back, and recent payments you can split.
struct OwedView: View {
    @EnvironmentObject var model: AppModel
    @State private var list: SplitList?
    @State private var recent: [Transaction] = []
    @State private var settling: SplitBill?
    @State private var splitting: Transaction?
    @State private var paying: FriendBuy?
    @State private var adding = false
    @State private var lending = false

    var borrows: [FriendBuy] { list?.borrows ?? [] }
    var open: [SplitBill] { (list?.splits ?? []).filter { $0.left > 0 } }
    var done: [SplitBill] { (list?.splits ?? []).filter { $0.left <= 0 } }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text((list?.total ?? 0) < 0 ? "You owe" : "Owed to you").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                    Text(Money.format(abs(list?.total ?? 0))).font(.system(size: 40, weight: .bold, design: .rounded)).monospacedDigit()
                        .contentTransition(.numericText(value: list?.total ?? 0))
                        .foregroundStyle((list?.total ?? 0) > 0 ? Theme.accent : (list?.total ?? 0) < 0 ? Theme.orange : .primary)
                }
                .padding(.vertical, 4)
                Button { lending = true } label: { Label("Someone owes me", systemImage: "plus.circle.fill") }
                Button { adding = true } label: { Label("A friend paid for me", systemImage: "gift.fill") }
            } footer: { Text("Only your own part counts as your spending.") }
            if borrows.contains(where: { $0.left > 0 }) {
                Section("You owe") {
                    ForEach(borrows.filter { $0.left > 0 }) { b in Button { paying = b } label: { FriendBuyRow(b: b) }.buttonStyle(.plain) }
                }
            }
            if !open.isEmpty {
                Section("To settle") {
                    ForEach(open) { s in Button { settling = s } label: { SplitRow(s: s) }.buttonStyle(.plain) }
                }
            }
            Section("Split a recent payment") {
                if recent.isEmpty { Text("No recent payments to split.").foregroundStyle(.secondary) }
                ForEach(recent) { t in
                    Button { splitting = t } label: {
                        HStack(spacing: 12) {
                            StoreMark(store: t.merchant, raw: t.rawName, category: t.category, size: 32)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t.merchant).font(.subheadline.weight(.medium)).lineLimit(1)
                                Text(Dates.short(t.date)).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(Money.format(-t.amount)).font(.subheadline).monospacedDigit()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            if !done.isEmpty || borrows.contains(where: { $0.left <= 0 }) {
                Section("Settled") {
                    ForEach(borrows.filter { $0.left <= 0 }) { b in Button { paying = b } label: { FriendBuyRow(b: b) }.buttonStyle(.plain) }
                    ForEach(done) { s in Button { settling = s } label: { SplitRow(s: s) }.buttonStyle(.plain) }
                }
            }
        }
        .navigationTitle("Friends")
        .screenBackground()
        .task(id: model.lastUpdated) { await load() }
        .sheet(item: $settling) { SettleSheet(s: $0) }
        .sheet(item: $paying) { FriendBuyDetail(b: $0) }
        .sheet(isPresented: $lending) { OwedSheet() }
        .sheet(isPresented: $adding) { FriendBuySheet(open: open) }
        .sheet(item: $splitting) { t in
            NavigationStack { SplitEditor(t: t, inSheet: true) { splitting = nil } }.presentationDetents([.large])
        }
    }

    func load() async {
        let l: SplitList? = try? await model.api.get("api/splits")
        let now = Date(), last = Calendar.current.date(byAdding: .month, value: -1, to: now)!
        var txs: [Transaction] = []
        for m in [now, last] { txs += (try? await model.api.get("api/transactions", query: ["month": AppModel.monthString(m)])) ?? [] }
        let spend = Set((model.state?.categories ?? []).filter { $0.group == "needs" || $0.group == "wants" }.map(\.id))
        let split = Set((l?.splits ?? []).map(\.txId))
        withAnimation(Motion.spring) {
            list = l
            recent = Array(txs.filter { $0.amount < 0 && $0.source != "friend" && spend.contains($0.category) && !split.contains($0.id) }.prefix(12))
        }
    }
}

struct SplitRow: View {
    let s: SplitBill
    var body: some View {
        HStack(spacing: 12) {
            if s.manual == true {
                Image(systemName: "person.fill").foregroundStyle(Theme.accent).frame(width: 36, height: 36).background(Theme.accent.opacity(0.16), in: Circle())
            } else { StoreMark(store: s.merchant, category: s.category, size: 36) }
            VStack(alignment: .leading, spacing: 2) {
                Text(s.merchant).font(.subheadline.weight(.medium)).lineLimit(1)
                Text(s.manual == true ? "\(s.note.map { "\($0) · " } ?? "")\(Dates.short(s.date))" : "\(s.with.map { "\($0) · " } ?? "")\(Money.format(s.total)) between \(s.people) · \(Dates.short(s.date))")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if s.left > 0 { Text(Money.format(s.left)).font(.subheadline.weight(.semibold)).monospacedDigit() }
            else { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent).accessibilityLabel("Settled") }
        }
        .contentShape(Rectangle())
    }
}

/// Choose how many people share a payment, and how much the others owe.
struct SplitEditor: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let t: Transaction
    var inSheet = false     // opened on its own, so it needs a Cancel button instead of Back
    var start: SplitBill?   // changing a split you already made
    var onSaved: () -> Void
    @State private var started = false
    @State private var people = 2
    @State private var owed = ""
    @State private var with = ""
    @State private var saving = false
    @State private var error: String?
    @FocusState private var typing: Bool

    var total: Double { -(t.fullAmount ?? t.amount) }
    var each: Double { (total / Double(people) * 100).rounded() / 100 }
    var owedValue: Double { euros(owed) ?? 0 }
    var valid: Bool { owedValue > 0 && owedValue <= total + 0.001 }

    var body: some View {
        Form {
            Section {
                LabeledContent(t.merchant, value: Money.format(total))
                Stepper(value: $people, in: 2...50) {
                    Text("\(people) people").font(.headline).monospacedDigit().contentTransition(.numericText(value: Double(people)))
                }
                LabeledContent("Split evenly, each pays", value: Money.format(each))
            } footer: { Text("Count yourself too.") }
            Section {
                AmountRow(title: "Others owe you", text: $owed)
                LabeledContent("Your part", value: Money.format(max(0, total - owedValue)))
                TextField("Who with? (optional)", text: $with)
            } footer: {
                if let error { Text(error).foregroundStyle(Theme.bad) }
                else if !valid { Text("Enter an amount up to \(Money.format(total)).") }
                else { Text("Change the amount if it wasn't an even split.") }
            }
        }
        .navigationTitle("Split bill").navigationBarTitleDisplayMode(.inline)
        .keyboardDone()
        .toolbar {
            if inSheet { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Split") { Task { await save() } }.disabled(!valid || saving)
            }
        }
        .onAppear {
            guard !started else { return }
            if let s = start { people = s.people; owed = plain(s.owed); with = s.with ?? "" } else { owed = plain(total - each) }
            DispatchQueue.main.async { started = true }     // the steppers you touch from now on recalculate the split
        }
        .onChange(of: people) { _, _ in if started { owed = plain(total - each) } }
    }

    func save() async {
        saving = true; defer { saving = false }
        do {
            let _: OK = try await model.api.send("POST", "api/splits", body: ["tx_id": t.id, "people": people, "owed": owedValue, "with": with])
            model.message = "You're owed \(Money.format(owedValue)) for \(t.merchant)"
            await model.refresh()
            onSaved()
        } catch { self.error = error.localizedDescription }
    }
}

/// Settle up in full or in part, change what's still owed, or undo.
struct SettleSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let s: SplitBill
    @State private var amount = ""
    @State private var cash = false
    @State private var left = ""
    @State private var error: String?
    @State private var busy = false
    @State private var confirmRemove = false
    @State private var bought = false
    @State private var edit = false
    /// What you took off an even split, for example because they bought you something.
    private var takenOff: Double {
        let others = s.total - (s.total / Double(max(s.people, 1)) * 100).rounded() / 100
        return ((others - s.owed) * 100).rounded() / 100
    }

    var value: Double { euros(amount) ?? 0 }
    var perPerson: Double { min(s.left, (s.owed / Double(max(s.people - 1, 1)) * 100).rounded() / 100) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SplitRow(s: s)
                    LabeledContent("Paid back", value: "\(Money.format(s.paidBack)) of \(Money.format(s.owed))")
                } footer: { if let error { Text(error).foregroundStyle(Theme.bad) } }
                if takenOff >= 0.01 {
                    Section {
                        Button { bought = true } label: { Label("They bought me something for \(Money.format(takenOff))", systemImage: "gift.fill") }
                    } footer: { Text("You took \(Money.format(takenOff)) off this bill. Add the store and category, so it counts as what it was.") }
                }
                if s.left > 0 {
                    Section {
                        AmountRow(title: "Amount", text: $amount)
                        if s.people > 2 && perPerson < s.left {
                            Button("One person paid: \(Money.format(perPerson))") { amount = plain(perPerson) }
                        }
                        Toggle("Paid in cash", isOn: $cash)
                        Button("Settle \(Money.format(value))") {
                            run(["action": "settle", "amount": value, "cash": cash], "\(Money.format(value)) paid back")
                        }
                        .fontWeight(.semibold).disabled(busy || value <= 0 || value > s.left + 0.001)
                    } header: { Text("Settle up") } footer: { Text(cash ? "Adds the cash to your wallet." : "When the transfer arrives, set its category to Friends so it doesn't count as income.") }
                }
                Section {
                    AmountRow(title: "Still owed", text: $left)
                    Button("Save new amount") { run(["left": euros(left) ?? 0], "Now owed \(Money.format(euros(left) ?? 0))") }
                        .disabled(busy || euros(left) == nil || euros(left) == s.left)
                } header: { Text("Change what you're owed") } footer: { if s.manual != true { Text("Whatever they don't owe counts as your own spending.") } }
                Section {
                    if s.paidBack > 0 { Button("Undo last payment") { run(["action": "undo"], "Payment undone") } }
                    Button(s.manual == true ? "Remove" : "Remove split", role: .destructive) { confirmRemove = true }
                }
                .disabled(busy)
            }
            .navigationTitle("Settle up").navigationBarTitleDisplayMode(.inline)
            .keyboardDone()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { Button("Edit") { edit = true } }
            }
            .sheet(isPresented: $edit) {
                if s.manual == true { OwedSheet(editing: s) { dismiss() } }
                else {
                    NavigationStack {
                        SplitEditor(t: Transaction(id: s.txId, date: s.date, amount: -s.total, rawName: s.merchant, merchant: s.merchant, source: "",
                                                   pending: 0, category: s.category, fullAmount: -s.total, splitPeople: s.people),
                                    inSheet: true, start: s) { edit = false; dismiss() }
                    }
                }
            }
            .confirmationDialog(s.manual == true ? "Remove this?" : "Remove this split?", isPresented: $confirmRemove, titleVisibility: .visible) {
                Button("Remove", role: .destructive) { run(nil, "Removed") }
            } message: { Text(s.manual == true ? "\(s.merchant) no longer owes you this money." : "The full \(Money.format(s.total)) counts as your spending again.") }
            .scrollDismissesKeyboard(.interactively)
            .sheet(isPresented: $bought) { FriendBuySheet(open: [], from: s, amount: takenOff) { dismiss() } }
            .onAppear { amount = plain(s.left); left = plain(s.left) }
        }
        .presentationDetents([.large])
    }

    /// nil body removes the split.
    func run(_ body: [String: Any]?, _ done: String) {
        busy = true
        Task {
            defer { busy = false }
            do {
                let _: OK = try await model.api.send(body == nil ? "DELETE" : "PATCH", "api/splits/\(s.id)", body: body)
                model.message = done
                await model.refresh()
                dismiss()
                if body?["action"] as? String == "settle", value >= s.left - 0.005 {
                    try? await Task.sleep(for: .seconds(0.45))   // once the sheet is out of the way
                    AppRouter.shared.celebrations += 1
                }
            } catch { self.error = error.localizedDescription }
        }
    }
}
#endif
