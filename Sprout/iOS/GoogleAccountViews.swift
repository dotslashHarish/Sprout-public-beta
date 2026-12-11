#if os(iOS)
import SwiftUI

/// Settings: your Google account and the encrypted copy of your data in Firebase.
struct GoogleAccountSection: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var sync = GoogleSync.shared
    @State private var askPassword = false
    @State private var cloudCopy = false
    @State private var restore: (LocalData, Date?)?
    @State private var confirmRestore = false
    @State private var confirmSignOut = false

    var body: some View {
        Section {
            if FirebaseConfig.current == nil {
                NavigationLink { FirebaseGuide() } label: { Label("Set up Google sign-in", systemImage: "person.crop.circle.badge.plus") }
            } else if !sync.signedIn {
                Button { Task { cloudCopy = await sync.signIn(); if sync.signedIn { askPassword = true } } } label: {
                    HStack(spacing: 10) {
                        Text("G").font(.system(size: 17, weight: .bold, design: .rounded)).foregroundStyle(.white)
                            .frame(width: 28, height: 28).background(Color(hex: 0x4285F4), in: Circle())
                        Text("Sign in with Google").fontWeight(.semibold).foregroundStyle(Color.primary)
                        Spacer()
                        if sync.busy { ProgressView() }
                    }
                }
                .disabled(sync.busy)
            } else {
                LabeledContent("Signed in as", value: sync.email ?? "")
                if !sync.hasPassword {
                    Button { Task { cloudCopy = (try? await sync.fetch()) != nil; askPassword = true } } label: {
                        Label("Choose your sync password", systemImage: "key.fill")
                    }
                } else {
                    LabeledContent("Last saved", value: sync.lastSaved.map { $0.formatted(.relative(presentation: .named)) } ?? "Not yet")
                    Button("Save now") { Task { await sync.save(engine: model.engine); model.message = sync.error ?? "Saved to your Google account" } }
                    Button("Get my data back from Google") {
                        Task {
                            do { restore = try await sync.download(); confirmRestore = true } catch { model.message = error.localizedDescription }
                        }
                    }
                }
                Button("Sign out", role: .destructive) { confirmSignOut = true }
            }
        } header: { Text("Google account") } footer: {
            Text(sync.error ?? (sync.signedIn
                ? "Sprout saves an encrypted copy every time you leave the app. Sign in on another iPhone with the same Google account and sync password to get it back."
                : "Sign in to keep an encrypted copy of your data in your own Firebase project, and get it back on any iPhone."))
        }
        .sheet(isPresented: $askPassword) {
            SyncPasswordSheet(existing: cloudCopy) {
                guard cloudCopy else { Task { await sync.save(engine: model.engine) }; return }
                Task { if let r = try? await sync.download() { restore = r; confirmRestore = true } }
            }
        }
        .confirmationDialog("Replace what's on this iPhone with your saved data?", isPresented: $confirmRestore, titleVisibility: .visible) {
            Button("Replace with saved data", role: .destructive) { if let r = restore { Task { await model.restore(r.0) } } }
            Button("Keep this iPhone's data") { Task { await sync.save(engine: model.engine) } }
        } message: {
            if let r = restore {
                Text("Your Google account has \(r.0.transactions.count) transactions\(r.1.map { ", saved \($0.formatted(date: .abbreviated, time: .shortened))" } ?? ""). If you keep this iPhone's data instead, it replaces the saved copy.")
            }
        }
        .confirmationDialog("Sign out of Google?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { sync.signOut() }
        } message: { Text("Your data stays on this iPhone and in your Google account. Sprout stops saving new changes there.") }
    }
}

/// Choose the password that encrypts your data, or enter it on a new iPhone.
struct SyncPasswordSheet: View {
    @Environment(\.dismiss) private var dismiss
    let existing: Bool              // your account already has a saved copy
    var onDone: () -> Void
    @State private var password = ""
    @State private var again = ""
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField(existing ? "Your sync password" : "New sync password", text: $password).textContentType(existing ? .password : .newPassword)
                    if !existing { SecureField("Type it again", text: $again).textContentType(.newPassword) }
                } footer: {
                    Text(error ?? (existing
                        ? "Enter the sync password you chose when you first signed in."
                        : "Your data is encrypted with this before it leaves your iPhone, so not even Google can read it. If you forget it, the saved copy can't be opened: keep it in your password manager."))
                        .foregroundStyle(error == nil ? Color.secondary : Theme.bad)
                }
            }
            .navigationTitle("Sync password").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(existing ? "Unlock" : "Save") { save() }.disabled(busy || password.isEmpty || (!existing && again.isEmpty))
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        guard existing || password == again else { error = "Those don't match."; return }
        busy = true
        Task {
            defer { busy = false }
            do { try await GoogleSync.shared.setPassword(password); dismiss(); onDone() } catch { self.error = error.localizedDescription }
        }
    }
}

/// The one-time setup in Firebase's website, done with your own Google account.
struct FirebaseGuide: View {
    static let rules = """
    rules_version = '2';
    service cloud.firestore {
      match /databases/{database}/documents {
        match /users/{uid}/{document=**} {
          allow read, write: if request.auth != null && request.auth.uid == uid;
        }
      }
    }
    """
    @EnvironmentObject var model: AppModel
    private let steps: [(String, String)] = [
        ("Create a project", "On a computer, open console.firebase.google.com, sign in with your Google account and create a project called Sprout. You can turn Google Analytics off."),
        ("Turn on Google sign-in", "Build → Authentication → Get started → Sign-in method → Google → Enable, choose your email as the support email, then Save."),
        ("Create the database", "Build → Firestore Database → Create database. Pick a location in Europe, such as Frankfurt, and start in production mode."),
        ("Lock it to you", "In Firestore, open Rules, replace everything with the rules below, and tap Publish. Only you, signed in, can then read or write your data."),
        ("Add Sprout", "Project settings → Your apps → Add app → iOS. Bundle ID: local.sprout.public. Download GoogleService-Info.plist and skip the other steps."),
        ("Put the file in Sprout", "Copy GoogleService-Info.plist into the Sprout/Setup folder on your Mac (next to sprout-setup.json), then press ▶ in Xcode."),
    ]

    var body: some View {
        List {
            Section {
                ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                    HStack(alignment: .top, spacing: 14) {
                        Text("\(i + 1)").font(.subheadline.weight(.bold)).foregroundStyle(Theme.accent)
                            .frame(width: 28, height: 28).background(Theme.accent.opacity(0.16), in: Circle())
                        VStack(alignment: .leading, spacing: 3) {
                            Text(s.0).font(.subheadline.weight(.semibold))
                            Text(s.1).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
            } header: { Text("About 10 minutes, once").textCase(nil) } footer: {
                Text("Firebase's free plan is plenty for this. Do step 2 before step 5: the file only includes Google sign-in once it's turned on.")
            }
            Section("Security rules") {
                Text(Self.rules).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                Button { UIPasteboard.general.string = Self.rules; model.message = "Rules copied" } label: { Label("Copy rules", systemImage: "doc.on.doc") }
            }
        }
        .navigationTitle("Google sign-in").navigationBarTitleDisplayMode(.inline)
        .screenBackground()
    }
}
#endif
