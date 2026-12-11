#if os(iOS)
import AuthenticationServices
import CryptoKit
import SwiftUI

/// Your Firebase project's details, from the GoogleService-Info.plist you add to Sprout/Setup.
struct FirebaseConfig {
    let apiKey: String, projectId: String, clientId: String, redirectScheme: String
    static let current: FirebaseConfig? = {
        guard let url = Bundle.main.url(forResource: "GoogleService-Info", withExtension: "plist"),
              let p = NSDictionary(contentsOf: url) as? [String: Any],
              let key = p["API_KEY"] as? String, let project = p["PROJECT_ID"] as? String,
              let client = p["CLIENT_ID"] as? String, let scheme = p["REVERSED_CLIENT_ID"] as? String else { return nil }
        return FirebaseConfig(apiKey: key, projectId: project, clientId: client, redirectScheme: scheme)
    }()
}

/// Signs in with Google and keeps an encrypted copy of your data in your own Firebase project, so you can sign in on
/// another iPhone and get it back. Talks to Google's web APIs directly: no Google code is added to the app.
@MainActor
final class GoogleSync: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = GoogleSync()

    @Published private(set) var email: String? = UserDefaults.standard.string(forKey: "google.email")
    @Published private(set) var lastSaved: Date? = UserDefaults.standard.object(forKey: "google.lastSaved") as? Date
    @Published private(set) var hasPassword = Keychain.get("sync.key") != nil
    @Published var busy = false
    @Published var error: String?

    private var uid: String? { UserDefaults.standard.string(forKey: "google.uid") }
    private var idToken: (String, Date)?
    var signedIn: Bool { email != nil && Keychain.get("google.refresh") != nil }
    private let bundleId = Bundle.main.bundleIdentifier ?? ""

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let w = scenes.compactMap(\.keyWindow).first { return w }
        return ASPresentationAnchor(windowScene: scenes[0])
    }

    // MARK: Signing in

    /// Google's own sign-in page, then Firebase. Returns whether a saved copy is waiting in your account.
    func signIn() async -> Bool {
        guard let c = FirebaseConfig.current else { error = "Add your Firebase file first (see the steps below)."; return false }
        busy = true; defer { busy = false }
        do {
            let verifier = Data((0..<32).map { _ in UInt8.random(in: 0...255) }).base64URL
            let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
            let redirect = "\(c.redirectScheme):/oauth"
            var auth = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
            auth.queryItems = [.init(name: "client_id", value: c.clientId), .init(name: "redirect_uri", value: redirect),
                               .init(name: "response_type", value: "code"), .init(name: "scope", value: "openid email profile"),
                               .init(name: "code_challenge", value: challenge), .init(name: "code_challenge_method", value: "S256"),
                               .init(name: "prompt", value: "select_account")]
            let back = try await webLogin(auth.url!, scheme: c.redirectScheme)
            guard let code = URLComponents(url: back, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "code" })?.value else {
                throw APIError(message: "Google didn't sign you in.")
            }
            let google = try await post("https://oauth2.googleapis.com/token", form: [
                "client_id": c.clientId, "code": code, "code_verifier": verifier, "redirect_uri": redirect, "grant_type": "authorization_code"])
            guard let googleToken = google["id_token"] as? String else { throw APIError(message: "Google didn't sign you in.") }
            let fb = try await post("https://identitytoolkit.googleapis.com/v1/accounts:signInWithIdp?key=\(c.apiKey)", json: [
                "postBody": "id_token=\(googleToken)&providerId=google.com", "requestUri": "http://localhost",
                "returnSecureToken": true, "returnIdpCredential": true])
            guard let token = fb["idToken"] as? String, let refresh = fb["refreshToken"] as? String, let id = fb["localId"] as? String else {
                throw APIError(message: "Firebase didn't accept the sign-in. Is Google turned on under Authentication in your Firebase project?")
            }
            Keychain.set(refresh, for: "google.refresh")
            UserDefaults.standard.set(id, forKey: "google.uid")
            UserDefaults.standard.set(fb["email"] as? String ?? "Google account", forKey: "google.email")
            email = fb["email"] as? String ?? "Google account"
            idToken = (token, Date().addingTimeInterval((Double("\(fb["expiresIn"] ?? "3600")") ?? 3600) - 60))
            error = nil
            return (try? await fetch()) != nil
        } catch {
            if (error as? ASWebAuthenticationSessionError)?.code != .canceledLogin { self.error = error.localizedDescription }
            return false
        }
    }

    func signOut() {
        Keychain.set(nil, for: "google.refresh"); Keychain.set(nil, for: "sync.key")
        for k in ["google.uid", "google.email", "google.lastSaved", "sync.salt"] { UserDefaults.standard.removeObject(forKey: k) }
        email = nil; lastSaved = nil; idToken = nil; hasPassword = false
    }

    private func webLogin(_ url: URL, scheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { cont in
            let s = ASWebAuthenticationSession(url: url, callback: .customScheme(scheme)) { u, e in
                if let u { cont.resume(returning: u) } else { cont.resume(throwing: e ?? APIError(message: "Google didn't sign you in.")) }
            }
            s.presentationContextProvider = self
            s.prefersEphemeralWebBrowserSession = false
            s.start()
        }
    }

    /// A fresh Firebase token; they last an hour.
    private func token() async throws -> String {
        if let (t, until) = idToken, until > Date() { return t }
        guard let c = FirebaseConfig.current, let refresh = Keychain.get("google.refresh") else { throw APIError(message: "Sign in with Google again.") }
        let r = try await post("https://securetoken.googleapis.com/v1/token?key=\(c.apiKey)", form: ["grant_type": "refresh_token", "refresh_token": refresh])
        guard let t = r["id_token"] as? String else { throw APIError(message: "Sign in with Google again.") }
        if let newRefresh = r["refresh_token"] as? String { Keychain.set(newRefresh, for: "google.refresh") }
        idToken = (t, Date().addingTimeInterval((Double("\(r["expires_in"] ?? "3600")") ?? 3600) - 60))
        return t
    }

    // MARK: Your sync password

    /// Sets the password on this iPhone. With a saved copy in your account, the password must open it.
    func setPassword(_ password: String) async throws {
        let salt: Data
        if let saved = try? await fetch() {
            salt = saved.salt
            guard let key = CloudCrypto.key(password: password, salt: salt) else { throw APIError(message: "Enter your sync password.") }
            _ = try CloudCrypto.open(saved.data, key: key)      // wrong password: stops here
        } else {
            guard password.count >= 8 else { throw APIError(message: "Use at least 8 characters.") }
            salt = UserDefaults.standard.data(forKey: "sync.salt") ?? CloudCrypto.newSalt()
        }
        guard let key = CloudCrypto.key(password: password, salt: salt) else { throw APIError(message: "Enter your sync password.") }
        UserDefaults.standard.set(salt, forKey: "sync.salt")
        Keychain.set(key.withUnsafeBytes { Data($0) }.base64EncodedString(), for: "sync.key")
        hasPassword = true
    }

    private var key: SymmetricKey? { Keychain.get("sync.key").flatMap { Data(base64Encoded: $0) }.map { SymmetricKey(data: $0) } }

    // MARK: Saving and getting back

    private func docURL() throws -> URL {
        guard let c = FirebaseConfig.current, let uid else { throw APIError(message: "Sign in with Google first.") }
        return URL(string: "https://firestore.googleapis.com/v1/projects/\(c.projectId)/databases/(default)/documents/users/\(uid)/sprout/backup")!
    }

    /// Saves an encrypted copy. Called when you leave the app and after a bank sync.
    func save(engine: LocalEngine?) async {
        guard signedIn, let key, let salt = UserDefaults.standard.data(forKey: "sync.salt"), let engine,
              let plain = try? await engine.exportBackup() else { return }
        do {
            let sealed = try CloudCrypto.seal(plain, key: key)
            guard sealed.count < 950_000 else { throw APIError(message: "Your data is too big for one save. Ask for this to be split up.") }
            var req = URLRequest(url: try docURL()); req.httpMethod = "PATCH"
            req.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(bundleId, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
            let now = ISO8601DateFormatter().string(from: Date())
            req.httpBody = try JSONSerialization.data(withJSONObject: ["fields": [
                "data": ["bytesValue": sealed.base64EncodedString()], "salt": ["bytesValue": salt.base64EncodedString()],
                "savedAt": ["timestampValue": now], "device": ["stringValue": UIDevice.current.name], "version": ["integerValue": "1"]]])
            _ = try await send(req)
            lastSaved = Date(); error = nil
            UserDefaults.standard.set(lastSaved, forKey: "google.lastSaved")
        } catch { self.error = error.localizedDescription }
    }

    struct Saved { let data: Data; let salt: Data; let savedAt: Date? }

    /// The copy in your account, still encrypted. Nil when there isn't one yet.
    func fetch() async throws -> Saved? {
        var req = URLRequest(url: try docURL())
        req.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
        req.setValue(bundleId, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
        let (body, code) = try await raw(req)
        if code == 404 { return nil }
        guard code < 300, let j = try JSONSerialization.jsonObject(with: body) as? [String: Any], let f = j["fields"] as? [String: Any],
              let d = ((f["data"] as? [String: Any])?["bytesValue"] as? String).flatMap({ Data(base64Encoded: $0) }),
              let s = ((f["salt"] as? [String: Any])?["bytesValue"] as? String).flatMap({ Data(base64Encoded: $0) }) else {
            throw APIError(message: Self.message(body, code))
        }
        let at = ((f["savedAt"] as? [String: Any])?["timestampValue"] as? String).flatMap { ISO8601DateFormatter.fractional($0) }
        return Saved(data: d, salt: s, savedAt: at)
    }

    /// Decrypts the copy in your account, ready to put in place.
    func download() async throws -> (LocalData, Date?) {
        guard let saved = try await fetch() else { throw APIError(message: "There's nothing saved in your Google account yet.") }
        guard let key else { throw APIError(message: "Enter your sync password first.") }
        let plain = try CloudCrypto.open(saved.data, key: key)
        guard let d = try? JSONDecoder().decode(LocalData.self, from: plain) else { throw APIError(message: "That saved copy is damaged.") }
        return (d, saved.savedAt)
    }

    // MARK: HTTP

    private func post(_ url: String, form: [String: String]) async throws -> [String: Any] {
        var req = URLRequest(url: URL(string: url)!); req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue(bundleId, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
        var c = URLComponents(); c.queryItems = form.map { URLQueryItem(name: $0.key, value: $0.value) }
        req.httpBody = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        return try await send(req)
    }

    private func post(_ url: String, json: [String: Any]) async throws -> [String: Any] {
        var req = URLRequest(url: URL(string: url)!); req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(bundleId, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
        req.httpBody = try JSONSerialization.data(withJSONObject: json)
        return try await send(req)
    }

    private func send(_ req: URLRequest) async throws -> [String: Any] {
        let (body, code) = try await raw(req)
        guard code < 300 else { throw APIError(message: Self.message(body, code)) }
        return (try? JSONSerialization.jsonObject(with: body) as? [String: Any]) ?? [:]
    }

    private func raw(_ req: URLRequest) async throws -> (Data, Int) {
        do {
            let (d, r) = try await URLSession.shared.data(for: req)
            return (d, (r as? HTTPURLResponse)?.statusCode ?? 0)
        } catch { throw APIError(message: "Couldn't reach Google. Check your internet connection.") }
    }

    /// Google's error, in words you can act on.
    static func message(_ body: Data, _ code: Int) -> String {
        let j = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        let e = j?["error"] as? [String: Any]
        let m = (e?["message"] as? String) ?? (j?["error_description"] as? String) ?? (j?["error"] as? String) ?? ""
        if code == 403 || m.contains("PERMISSION_DENIED") { return "Firebase refused. Check the security rules in your Firestore database (see the steps)." }
        if m.contains("CONFIGURATION_NOT_FOUND") || m.contains("OPERATION_NOT_ALLOWED") { return "Turn on Google under Authentication → Sign-in method in your Firebase project." }
        if m.contains("NOT_FOUND") || code == 404 { return "Create the Firestore database in your Firebase project first." }
        return m.isEmpty ? "Google answered with an error (\(code))." : "Google: \(m)"
    }
}

extension Data {
    var base64URL: String { base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
}

extension ISO8601DateFormatter {
    static func fractional(_ s: String) -> Date? {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s) ?? ISO8601DateFormatter().date(from: s)
    }
}
#endif
