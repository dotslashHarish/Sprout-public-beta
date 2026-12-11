import SwiftUI

struct StoreName: Codable, Identifiable, Hashable {
    var id: String { name }
    let name: String
    let category: String
    let yours: Bool
}

/// Choose a store: the ones you use are on top, then every store Sprout knows. Or type any other name.
struct StorePicker: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    /// The store's name, and its usual category when Sprout knows it.
    let onPick: (String, String?) -> Void
    @State private var stores: [StoreName] = []
    @State private var search = ""

    private var typed: String { search.trimmingCharacters(in: .whitespaces) }
    private var shown: [StoreName] { typed.isEmpty ? stores : stores.filter { $0.name.localizedCaseInsensitiveContains(typed) } }

    var body: some View {
        List {
            if !typed.isEmpty && !stores.contains(where: { $0.name.lowercased() == typed.lowercased() }) {
                Button { pick(typed, nil) } label: { Label("Use “\(typed)”", systemImage: "plus.circle.fill") }
            }
            group("Your stores", shown.filter(\.yours))
            group("Other stores", shown.filter { !$0.yours })
        }
        .searchable(text: $search, prompt: "Search or type a store")
        .navigationTitle("Store")
        .screenBackground()
        .task { stores = (try? await model.api.get("api/store_names")) ?? [] }
    }

    @ViewBuilder private func group(_ title: String, _ list: [StoreName]) -> some View {
        if !list.isEmpty {
            Section(title) {
                ForEach(list) { s in
                    Button { pick(s.name, s.category) } label: {
                        HStack(spacing: 12) {
                            StoreMark(store: s.name, category: s.category, size: 32)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(s.name).font(.subheadline.weight(.medium)).lineLimit(1)
                                Text(model.state?.label(for: s.category) ?? s.category).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func pick(_ name: String, _ category: String?) {
        onPick(name, category)
        dismiss()
    }
}
