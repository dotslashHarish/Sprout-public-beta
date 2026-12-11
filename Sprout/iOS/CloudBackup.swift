#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers

/// Keeps a copy of your data in a folder you choose, usually in iCloud Drive, and brings it back on any iPhone.
/// Real iCloud sync needs a paid Apple developer account; a free one can still write to a folder you picked.
/// The bank's access key stays in this iPhone's Keychain and is never in the backup.
@MainActor
final class CloudBackup: ObservableObject {
    static let shared = CloudBackup()
    private let bookmarkKey = "backupFolderBookmark"
    static let fileName = "Sprout backup.json"

    @Published private(set) var folderName: String?
    @Published private(set) var lastBackup: Date? = UserDefaults.standard.object(forKey: "lastCloudBackup") as? Date
    @Published private(set) var error: String?

    init() { folderName = resolve().map(Self.name) }

    /// The name Files shows for a folder ("On My iPhone", "Sprout"), not its name on disk.
    static func name(_ url: URL) -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let n = (try? url.resourceValues(forKeys: [.localizedNameKey]))?.localizedName ?? url.lastPathComponent
        return n == "File Provider Storage" ? "On My iPhone" : n
    }

    private func resolve() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale) else { return nil }
        if stale, let fresh = try? url.bookmarkData() { UserDefaults.standard.set(fresh, forKey: bookmarkKey) }
        return url
    }

    /// You picked a folder: remember it and back up straight away.
    func choose(_ url: URL, engine: LocalEngine?) async {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            UserDefaults.standard.set(try url.bookmarkData(), forKey: bookmarkKey)
            folderName = Self.name(url)
            await backUp(engine: engine)
        } catch { self.error = "Sprout can't use that folder. Choose one in iCloud Drive." }
    }

    func stop() {
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        folderName = nil
    }

    /// Writes the latest copy. Called when you leave the app and after a bank sync.
    func backUp(engine: LocalEngine?) async {
        guard let engine, let folder = resolve(), let data = try? await engine.exportBackup() else { return }
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        var failure: NSError?, written = false
        // iCloud Drive files are shared with the system, so write through a file coordinator.
        NSFileCoordinator().coordinate(writingItemAt: folder.appendingPathComponent(Self.fileName), options: .forReplacing, error: &failure) { url in
            written = (try? data.write(to: url, options: .atomic)) != nil
        }
        if written {
            lastBackup = Date(); error = nil
            UserDefaults.standard.set(lastBackup, forKey: "lastCloudBackup")
        } else {
            error = "Couldn't save the backup. Check that iCloud Drive is on, or choose the folder again."
        }
    }

    /// Reads a backup file and checks it's really Sprout's, without changing anything yet.
    static func read(_ url: URL) throws -> (LocalData, Date?) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var failure: NSError?, bytes: Data?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &failure) { bytes = try? Data(contentsOf: $0) }
        guard let bytes, let d = try? JSONDecoder().decode(LocalData.self, from: bytes), !d.transactions.isEmpty else {
            throw APIError(message: "That isn't a Sprout backup.")
        }
        let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        return (d, date)
    }
}

/// Settings section: where the backup goes, when it last happened, and restoring.
struct CloudBackupSection: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var backup = CloudBackup.shared
    @State private var choosingFolder = false
    @State private var choosingFile = false
    @State private var pending: (LocalData, Date?)?
    @State private var confirm = false

    var body: some View {
        Section {
            if let folder = backup.folderName {
                LabeledContent("Saving to", value: folder)
                LabeledContent("Last backup", value: backup.lastBackup.map { $0.formatted(.relative(presentation: .named)) } ?? "Not yet")
                Button("Back up now") { Task { await backup.backUp(engine: model.engine); model.message = backup.error ?? "Backed up" } }
                Button("Change folder") { choosingFolder = true }
                Button("Stop backing up", role: .destructive) { backup.stop() }
            } else {
                Button { choosingFolder = true } label: { Label("Back up to iCloud Drive", systemImage: "icloud.and.arrow.up") }
            }
            Button { choosingFile = true } label: { Label("Restore from a backup", systemImage: "icloud.and.arrow.down") }
        } header: { Text("iCloud Drive backup") } footer: {
            Text(backup.error ?? "Choose a folder in iCloud Drive and Sprout saves a copy there every time you leave the app. On a new iPhone, restore it here. Your bank access key isn't in the backup: set up bank access again after restoring.")
        }
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { r in
            if case .success(let url) = r { Task { await backup.choose(url, engine: model.engine); model.message = backup.error ?? "Sprout backs up to \(CloudBackup.name(url)) now" } }
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.json]) { r in
            guard case .success(let url) = r else { return }
            do { pending = try CloudBackup.read(url); confirm = true } catch { model.message = error.localizedDescription }
        }
        .confirmationDialog("Replace everything on this iPhone with this backup?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Replace with backup", role: .destructive) {
                guard let p = pending else { return }
                Task { await model.restore(p.0) }
            }
        } message: {
            if let p = pending {
                Text("The backup has \(p.0.transactions.count) transactions\(p.1.map { ", saved \($0.formatted(date: .abbreviated, time: .shortened))" } ?? ""). What's on this iPhone now is replaced and can't be brought back.")
            }
        }
    }
}
#endif
