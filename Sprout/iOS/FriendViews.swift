#if os(iOS)
import AppIntents
import SwiftUI

private func euros(_ s: String) -> Double? { Double(s.replacingOccurrences(of: ",", with: ".")) }

/// A friend paid for something. Pick the store and category; your part counts as your spending and comes off what they owe you.
struct FriendBuySheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let open: [SplitBill]               // bills friends still owe you for
    var from: SplitBill?                // opened from a bill you'd already lowered by hand...
    var amount: Double?                 // ...by this much
    var editing: FriendBuy?             // changing one you added before
    var onSaved: () -> Void = {}
    @State private var store = ""
    @State private var category = "groceries"
    @State private var paid = ""
    @State private var people = 1
    @State private var with = ""
    @State private var date = Date()
    @State private var takeOff = ""     // id of the bill it comes off, or empty
    @State private var error: String?
    @State private var busy = false
    @FocusState private var typing: Bool

    private var total: Double { euros(paid) ?? 0 }
    private var part: Double { (total / Double(people) * 100).rounded() / 100 }
    private var choices: [Category] { (model.state?.choices ?? []).filter { $0.group == "needs" || $0.group == "wants" } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        StorePicker { name, cat in
                            store = name
                            if let cat, choices.contains(where: { $0.id == cat }) { category = cat }
                        }
                    } label: {
                        HStack(spacing: 12) {
                            if store.isEmpty {
                                Image(systemName: "storefront.fill").foregroundStyle(Theme.accent).frame(width: 36, height: 36)
                                    .background(Theme.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            } else { StoreMark(store: store, category: category, size: 36) }
                            Text(store.isEmpty ? "Choose the store" : store).fontWeight(.medium)
                        }
                    }
                    Picker("Category", selection: $category) { ForEach(choices) { Text($0.label).tag($0.id) } }
                }
                Section {
                    AmountRow(title: "They paid", text: $paid)
                    if from == nil || editing != nil {
                        Stepper(value: $people, in: 1...50) { Text(people == 1 ? "All for you" : "Split between \(people)") }
                    }
                    LabeledContent("Your part") { Text(Money.format(part)).fontWeight(.semibold).foregroundStyle(.primary) }
                } footer: { Text("Your part counts as your spending.") }
                Section {
                    TextField("Who paid? (optional)", text: $with)
                    DatePicker("Date", selection: $date, in: ...Date(), displayedComponents: .date)
                    if from == nil && editing == nil && !open.isEmpty {
                        Picker("Take it off", selection: $takeOff) {
                            ForEach(open) { s in Text("\(s.with ?? s.merchant): \(Money.format(s.left))").tag(s.id) }
                            Text("Nothing, I owe them").tag("")
                        }
                    }
                } footer: {
                    if let error { Text(error).foregroundStyle(Theme.bad) }
                    else if editing != nil { Text("Anything you've already settled stays settled.") }
                    else if let from { Text("You already took \(Money.format(amount ?? 0)) off the \(from.merchant) bill, so what they owe you stays the same.") }
                    else if let s = open.first(where: { $0.id == takeOff }) {
                        Text(part <= s.left ? "They'll owe you \(Money.format(max(0, s.left - part))) for that bill." : "That settles the bill, and you'll owe them \(Money.format(part - s.left)).")
                    } else { Text("You'll owe them \(Money.format(part)).") }
                }
            }
            .navigationTitle(editing == nil ? "A friend paid" : "Edit").navigationBarTitleDisplayMode(.inline)
            .keyboardDone()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(editing == nil ? "Add" : "Save") { save() }.disabled(busy || store.isEmpty || part <= 0) }
            }
            .onAppear {
                guard paid.isEmpty, store.isEmpty else { return }
                if let e = editing {
                    store = e.merchant; category = e.category; paid = String(format: "%.2f", e.total); people = e.people
                    with = e.with ?? ""; date = Dates.date(e.date) ?? Date()
                    return
                }
                if let amount { paid = String(format: "%.2f", amount) }
                with = from?.with ?? ""
                takeOff = from?.id ?? open.first?.id ?? ""
            }
        }
    }

    private func save() {
        busy = true
        Task {
            defer { busy = false }
            var body: [String: Any] = ["store": store, "category": category, "total": total, "people": people, "with": with,
                                       "date": Day.string(date), "restore": from != nil]
            if !takeOff.isEmpty { body["split_id"] = takeOff }
            do {
                if let e = editing {
                    body["action"] = "edit"
                    let _: OK = try await model.api.send("PATCH", "api/borrows/\(e.id)", body: body)
                    model.message = "Saved"
                } else {
                    let _: OK = try await model.api.send("POST", "api/borrows", body: body)
                    model.message = "\(Money.format(part)) at \(store) added"
                }
                await model.refresh()
                dismiss()
                onSaved()
            } catch { self.error = error.localizedDescription }
        }
    }
}

/// Money someone owes you that isn't part of a payment: you lent it, or they still have to pay you.
struct OwedSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    var editing: SplitBill?
    var onSaved: () -> Void = {}
    @State private var who = ""
    @State private var amount = ""
    @State private var note = ""
    @State private var date = Date()
    @State private var cash = false
    @State private var error: String?
    @State private var busy = false
    @FocusState private var typing: Bool
    private var value: Double { euros(amount) ?? 0 }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Who owes you?", text: $who).focused($typing)
                    AmountRow(title: "Amount", text: $amount)
                    TextField("What for? (optional)", text: $note).focused($typing)
                    DatePicker("Date", selection: $date, in: ...Date(), displayedComponents: .date)
                } footer: { if let error { Text(error).foregroundStyle(Theme.bad) } }
                Section {
                    Toggle("I gave it to them in cash", isOn: $cash)
                } footer: {
                    Text(cash ? "Takes the cash out of your wallet. It doesn't count as spending."
                              : "Did you send it from your bank? Set that transfer's category to Friends so it doesn't count as spending.")
                }
            }
            .navigationTitle(editing == nil ? "Someone owes me" : "Edit").navigationBarTitleDisplayMode(.inline)
            .keyboardDone()
            .onAppear {
                guard let e = editing, who.isEmpty else { return }
                who = e.merchant; amount = String(format: "%.2f", e.total); note = e.note ?? ""
                date = Dates.date(e.date) ?? Date(); cash = e.lentCash ?? false
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(editing == nil ? "Add" : "Save") { save() }.disabled(busy || value <= 0 || who.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func save() {
        busy = true
        Task {
            defer { busy = false }
            do {
                let body: [String: Any] = ["who": who, "amount": value, "note": note, "date": Day.string(date), "cash": cash]
                if let e = editing {
                    let _: OK = try await model.api.send("PATCH", "api/splits/\(e.id)", body: body.merging(["action": "edit"]) { a, _ in a })
                    model.message = "Saved"
                } else {
                    let _: OK = try await model.api.send("POST", "api/owed", body: body)
                    model.message = "\(who) owes you \(Money.format(value))"
                }
                await model.refresh()
                dismiss()
                onSaved()
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct FriendBuyRow: View {
    let b: FriendBuy
    var body: some View {
        HStack(spacing: 12) {
            StoreMark(store: b.merchant, category: b.category, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(b.merchant).font(.subheadline.weight(.medium)).lineLimit(1)
                Text("\(b.with ?? "A friend") paid · \(Dates.short(b.date))").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if b.left > 0 { Text(Money.format(b.left)).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.orange) }
            else { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent).accessibilityLabel("Settled") }
        }
        .contentShape(Rectangle())
    }
}

/// Pay a friend back for something they bought you, or remove it.
struct FriendBuyDetail: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let b: FriendBuy
    @State private var amount = ""
    @State private var cash = true
    @State private var error: String?
    @State private var busy = false
    @State private var confirm = false
    @State private var edit = false
    private var value: Double { euros(amount) ?? 0 }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    FriendBuyRow(b: b)
                    LabeledContent("Category", value: model.state?.label(for: b.category) ?? b.category)
                    LabeledContent("They paid", value: Money.format(b.total) + (b.people > 1 ? " for \(b.people)" : ""))
                    LabeledContent("Your part", value: Money.format(b.share))
                } footer: { if let error { Text(error).foregroundStyle(Theme.bad) } }
                if b.left > 0 {
                    Section {
                        AmountRow(title: "Amount", text: $amount)
                        Toggle("Paid in cash", isOn: $cash)
                        Button("I paid back \(Money.format(value))") { run("PATCH", ["amount": value, "cash": cash], "\(Money.format(value)) paid back") }
                            .fontWeight(.semibold).disabled(busy || value <= 0 || value > b.left + 0.001)
                    } header: { Text("Pay back") } footer: {
                        Text(cash ? "Takes the cash out of your wallet." : "When the transfer shows up in Transactions, set its category to Friends so it doesn't count as spending twice.")
                    }
                }
                Section { Button("Remove", role: .destructive) { confirm = true }.disabled(busy) }
            }
            .navigationTitle("A friend paid").navigationBarTitleDisplayMode(.inline)
            .keyboardDone()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { Button("Edit") { edit = true } }
            }
            .sheet(isPresented: $edit) { FriendBuySheet(open: [], editing: b) { dismiss() } }
            .confirmationDialog("Remove this purchase?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Remove", role: .destructive) { run("DELETE", nil, "Removed") }
            } message: { Text("It no longer counts as your spending, and anything it took off a bill is owed to you again.") }
            .scrollDismissesKeyboard(.interactively)
            .onAppear { amount = String(format: "%.2f", b.left) }
        }
    }

    private func run(_ method: String, _ body: [String: Any]?, _ done: String) {
        busy = true
        Task {
            defer { busy = false }
            do {
                let _: OK = try await model.api.send(method, "api/borrows/\(b.id)", body: body)
                model.message = done
                await model.refresh()
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}

// MARK: Store names the moment you pay

/// Run by a Wallet automation in Shortcuts: passes on the store and amount of an Apple Pay payment straight away.
struct LogCardPaymentIntent: AppIntent {
    static var title: LocalizedStringResource = "Log card payment"
    static var description = IntentDescription("Shows an Apple Pay payment in Sprout right away, with its store. The bank's version replaces it later.")
    @Parameter(title: "Store") var store: String
    @Parameter(title: "Amount") var amount: String
    static var parameterSummary: some ParameterSummary { Summary("Log \(\.$amount) at \(\.$store)") }

    func perform() async throws -> some IntentResult {
        // Wallet sometimes sends nothing: then the payment simply arrives with the next bank sync.
        guard let v = Self.value(amount), v > 0, !store.trimmingCharacters(in: .whitespaces).isEmpty else { return .result() }
        try await SharedEngine.engine.addCardNote(store: store, amount: v)
        await MainActor.run { NotificationCenter.default.post(name: .sproutDataChanged, object: nil) }
        return .result()
    }

    /// "€4.99", "4,99 €", "1.234,56" and "EUR 12" all work.
    static func value(_ s: String) -> Double? {
        var t = s.filter { $0.isNumber || $0 == "." || $0 == "," }
        if let i = t.lastIndex(where: { $0 == "." || $0 == "," }), t.distance(from: i, to: t.endIndex) <= 3 {
            let cents = t[t.index(after: i)...]
            t = t[..<i].filter(\.isNumber) + "." + cents
        } else { t = t.filter(\.isNumber) }
        return Double(t)
    }
}

struct InstantStoresGuide: View {
    @Environment(\.openURL) private var openURL
    private let steps = [
        ("wallet.pass.fill", "Run it when you pay", "In the Shortcuts app, tap +, then Edit, then Automation. Choose Wallet and pick your bank card."),
        ("plus.circle.fill", "Add Sprout", "Search for “Log card payment” and add it."),
        ("text.cursor", "Fill in the two blanks", "Tap Store, choose Shortcut Input, then Merchant. Tap Amount, choose Shortcut Input, then Amount."),
    ]
    var body: some View {
        List {
            Section {
                ForEach(steps, id: \.1) { icon, title, text in
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: icon).foregroundStyle(Theme.accent).frame(width: 34, height: 34).background(Theme.accent.opacity(0.16), in: Circle())
                        VStack(alignment: .leading, spacing: 3) {
                            Text(title).font(.subheadline.weight(.semibold))
                            Text(text).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Text("Your bank sends a store's name days after you pay. Apple Pay knows it right away.").textCase(nil)
            } footer: { Text("Works for Apple Pay payments. For others, tap the payment in Sprout and choose the store yourself.") }
            Button("Open Shortcuts") { openURL(URL(string: "shortcuts://")!) }
        }
        .navigationTitle("Instant store names").navigationBarTitleDisplayMode(.inline)
        .screenBackground()
    }
}
#endif
