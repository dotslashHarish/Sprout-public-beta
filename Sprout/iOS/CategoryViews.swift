#if os(iOS)
import SwiftUI

/// Settings: Sprout's categories, and the ones you made yourself.
struct CategoriesView: View {
    @EnvironmentObject var model: AppModel
    @State private var editing: Category?
    @State private var adding = false

    private var mine: [Category] { (model.state?.categories ?? []).filter { $0.custom == true } }
    private var builtIn: [Category] { (model.state?.choices ?? []).filter { $0.custom != true && ["needs", "wants"].contains($0.group) } }

    var body: some View {
        List {
            Section {
                ForEach(mine) { c in
                    Button { editing = c } label: { row(c, chevron: true) }.buttonStyle(.plain)
                }
                Button { adding = true } label: { Label("New category", systemImage: "plus.circle.fill") }
            } header: { Text("Yours") } footer: { Text("Your categories work like Sprout's: give them a budget, pick them for payments, and see them in Insights.") }
            Section("Sprout's") { ForEach(builtIn) { row($0, chevron: false) } }
        }
        .navigationTitle("Categories")
        .screenBackground()
        .sheet(item: $editing) { CategoryEditor(editing: $0) }
        .sheet(isPresented: $adding) { CategoryEditor() }
    }

    private func row(_ c: Category, chevron: Bool) -> some View {
        HStack(spacing: 12) {
            CategoryIcon(category: c.id, size: 32)
            Text(c.label).font(.subheadline.weight(.medium))
            Spacer()
            Text(c.group == "needs" ? "Need" : "Want").font(.caption).foregroundStyle(.secondary)
            if chevron { Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary) }
        }
        .contentShape(Rectangle())
    }
}

/// Make a category, or change or remove one of yours.
struct CategoryEditor: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    var editing: Category?
    var onSaved: (String) -> Void = { _ in }
    @State private var name = ""
    @State private var group = "wants"
    @State private var icon = "tag.fill"
    @State private var color = "30D158"
    @State private var error: String?
    @State private var busy = false
    @State private var confirm = false

    static let icons = ["tag.fill", "gift.fill", "cup.and.saucer.fill", "pawprint.fill", "dumbbell.fill", "airplane", "car.fill", "bicycle",
                        "gamecontroller.fill", "book.fill", "tshirt.fill", "scissors", "sparkles", "heart.fill", "leaf.fill", "house.fill",
                        "graduationcap.fill", "music.note", "film.fill", "camera.fill", "wrench.and.screwdriver.fill", "creditcard.fill",
                        "fork.knife", "wineglass.fill", "pills.fill", "figure.walk", "laptopcomputer", "phone.fill", "cart.fill", "star.fill"]
    static let colors = ["30D158", "0A84FF", "FF9F0A", "F0379B", "A34DFF", "2CC9D9", "FFDE3B", "FF4B42", "8B6CF5", "6DC8A0", "BD8E57", "8E8E93"]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        Image(systemName: icon).font(.title3.weight(.semibold)).foregroundStyle(Color(hex: UInt32(color, radix: 16) ?? 0))
                            .frame(width: 48, height: 48)
                            .background(Color(hex: UInt32(color, radix: 16) ?? 0).opacity(0.16), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        TextField("Name, e.g. Gifts", text: $name).font(.headline)
                    }
                    Picker("Counts as", selection: $group) { Text("Need").tag("needs"); Text("Want").tag("wants") }.pickerStyle(.segmented)
                } footer: { if let error { Text(error).foregroundStyle(Theme.bad) } }
                Section("Colour") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 12) {
                        ForEach(Self.colors, id: \.self) { c in
                            Button { color = c } label: {
                                Circle().fill(Color(hex: UInt32(c, radix: 16)!)).frame(width: 34, height: 34)
                                    .overlay(Circle().strokeBorder(Color.primary, lineWidth: color == c ? 3 : 0).padding(-4))
                            }
                            .buttonStyle(.plain).accessibilityLabel("Colour \(c)")
                        }
                    }
                    .padding(.vertical, 6)
                }
                Section("Icon") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 12) {
                        ForEach(Self.icons, id: \.self) { i in
                            Button { icon = i } label: {
                                Image(systemName: i).font(.body.weight(.semibold)).frame(width: 40, height: 40)
                                    .foregroundStyle(icon == i ? Color(hex: UInt32(color, radix: 16) ?? 0) : .secondary)
                                    .background(icon == i ? Color(hex: UInt32(color, radix: 16) ?? 0).opacity(0.18) : Color.primary.opacity(0.05), in: Circle())
                            }
                            .buttonStyle(.plain).accessibilityLabel(i)
                        }
                    }
                    .padding(.vertical, 6)
                }
                if editing != nil {
                    Section { Button("Remove category", role: .destructive) { confirm = true }.disabled(busy) }
                }
            }
            .navigationTitle(editing == nil ? "New category" : "Category").navigationBarTitleDisplayMode(.inline)
            .keyboardDone()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(editing == nil ? "Add" : "Save") { save() }.disabled(busy || name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .confirmationDialog("Remove \(editing?.label ?? "this category")?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Remove", role: .destructive) { remove() }
            } message: { Text("Its payments go back to the category Sprout would give them, and its budget is removed.") }
            .onAppear {
                guard let e = editing, name.isEmpty else { return }
                name = e.label; group = e.group; icon = e.icon ?? icon; color = e.color ?? color
            }
        }
    }

    private func save() {
        busy = true
        Task {
            defer { busy = false }
            let body: [String: Any] = ["label": name, "group": group, "icon": icon, "color": color]
            do {
                if let e = editing {
                    let _: OK = try await model.api.send("PATCH", "api/categories/\(e.id)", body: body)
                    await model.refresh(); dismiss(); onSaved(e.id)
                } else {
                    let r: NewID = try await model.api.send("POST", "api/categories", body: body)
                    model.message = "\(name.trimmingCharacters(in: .whitespaces)) added"
                    await model.refresh(); dismiss(); onSaved(r.id)
                }
            } catch { self.error = error.localizedDescription }
        }
    }

    private func remove() {
        guard let e = editing else { return }
        Task {
            await model.perform("\(e.label) removed") { let _: OK = try await model.api.send("DELETE", "api/categories/\(e.id)") }
            dismiss()
        }
    }
}

struct NewID: Codable { let id: String }
#endif
