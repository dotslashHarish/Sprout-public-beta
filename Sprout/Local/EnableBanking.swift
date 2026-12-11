import Foundation
import Security
#if canImport(Darwin)
import Darwin
#endif

/// Headers that tell the bank you're using the app right now (you pulled to refresh), so its limit of
/// about 4 automatic updates a day doesn't apply. Only sent for syncs you start yourself.
enum PSU {
    static func headers() -> [String: String] {
        var h = ["Psu-User-Agent": "Sprout/1.0 (iPhone; iOS)", "Psu-Accept-Language": "en"]
        if let ip = deviceIP() { h["Psu-Ip-Address"] = ip }
        return h
    }

    /// This device's own address on its current network (Wi-Fi first, then mobile data).
    static func deviceIP() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var found: [String: String] = [:]
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = p.pointee
            guard let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: ifa.ifa_name)
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                found[name] = String(cString: host)
            }
        }
        return found["en0"] ?? found["pdp_ip0"] ?? found.first { !$0.key.hasPrefix("lo") }?.value
    }
}

/// Enable Banking (PSD2 open banking), called straight from the phone. Port of enablebanking.py.
/// Flow: POST /auth gives a bank login URL -> you log in at your bank inside Sprout -> the bank sends the
/// page to the redirect URL with ?code=... (Sprout catches it) -> POST /sessions -> read transactions.
enum EB {
    static let api = URL(string: "https://api.enablebanking.com")!
    /// Must match the redirect URL registered for your app in the Enable Banking control panel.
    static let redirect = "https://localhost:5173/api/enablebanking/callback"
    static let keyItem = "enablebankingKey"   // Keychain: RSA private key (PKCS#1 DER, base64)

    /// "Expected" (XPCD) first: it already takes off card payments that are still pending, like your banking
    /// app does. "Interim available" (ITAV) only drops once the payment is booked a day or two later.
    static let balanceOrder = ["XPCD", "ITAV", "CLAV", "FWAV", "OPAV", "ITBD", "CLBD", "OPBD", "PRCD", "VALU", "INFO", "OTHR"]
    static let availableTypes: Set<String> = ["ITAV", "CLAV", "XPCD", "FWAV", "OPAV"]

    static func isCallback(_ u: URL) -> Bool {
        (u.host == "localhost" || u.host == "127.0.0.1") && u.path.hasSuffix("/api/enablebanking/callback")
    }

    /// True when an access end like "2027-05-19T08:00:00.000000+00:00" is in the past.
    static func expired(_ validUntil: String?) -> Bool {
        guard let v = validUntil, !v.isEmpty else { return false }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let g = ISO8601DateFormatter()
        if let d = f.date(from: v) ?? g.date(from: v) ?? g.date(from: String(v.prefix(19)) + "Z") { return d < Date() }
        return v < Day.utcStamp()
    }
}

extension LocalEngine {
    var ebConfigured: Bool { (data.settings.ebAppId ?? "").isEmpty == false && Keychain.get(EB.keyItem) != nil }

    private func b64url(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// A short-lived RS256 token signed with your Enable Banking key, which never leaves this phone's Keychain.
    private func jwt() throws -> String {
        if let (t, exp) = tokenCacheValue, exp > Date().addingTimeInterval(60) { return t }
        guard let appId = data.settings.ebAppId, let b64 = Keychain.get(EB.keyItem), let der = Data(base64Encoded: b64) else {
            throw APIError(message: "Bank sync isn't set up on this iPhone yet. Move your data from your Mac in Settings.")
        }
        let attrs: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeRSA, kSecAttrKeyClass as String: kSecAttrKeyClassPrivate]
        var err: Unmanaged<CFError>?
        guard let key = SecKeyCreateWithData(der as CFData, attrs as CFDictionary, &err) else {
            throw APIError(message: "The Enable Banking key on this iPhone couldn't be read. Move your data from your Mac again.")
        }
        let now = Int(Date().timeIntervalSince1970)
        let header = try JSONSerialization.data(withJSONObject: ["typ": "JWT", "alg": "RS256", "kid": appId], options: [.sortedKeys])
        let claims = try JSONSerialization.data(withJSONObject: ["iss": "enablebanking.com", "aud": "api.enablebanking.com",
                                                                 "iat": now, "exp": now + 3600], options: [.sortedKeys])
        let input = b64url(header) + "." + b64url(claims)
        guard let sig = SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, Data(input.utf8) as CFData, &err) as Data? else {
            throw APIError(message: "Couldn't sign the request to Enable Banking.")
        }
        let tok = input + "." + b64url(sig)
        tokenCacheValue = (tok, Date().addingTimeInterval(3600))
        return tok
    }

    private func call(_ method: String, _ path: String, query: [String: String] = [:], body: J? = nil, extra: [String: String] = [:]) async throws -> J {
        var comps = URLComponents(url: EB.api.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { comps.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var req = URLRequest(url: comps.url!, timeoutInterval: 60)
        req.httpMethod = method
        req.setValue("Bearer \(try jwt())", forHTTPHeaderField: "Authorization")
        for (k, v) in extra { req.setValue(v, forHTTPHeaderField: k) }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, resp) = try await Self.send(req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? J ?? [:]
        if (200..<300).contains(status) { return obj }
        let msg = (obj["message"] ?? obj["detail"]).map { "\($0)" } ?? String(decoding: data.prefix(200), as: UTF8.self)
        let code = (obj["error"] ?? obj["code"]).map { "\($0)" } ?? ""
        if status == 403 && msg.lowercased().contains("not active") {
            throw APIError(message: "Your Enable Banking app isn't active. Check it in the Enable Banking control panel.")
        }
        if code == "ASPSP_RATE_LIMIT_EXCEEDED" || status == 429 {
            throw APIError(message: "Your bank only allows a few automatic updates per day. Sprout will try again later.")
        }
        if status == 401 { throw APIError(message: "Enable Banking rejected the key. Set up bank access again in Settings.") }
        if code.hasPrefix("PSU_HEADER") { throw PSUHeaderError() }
        throw APIError(message: "Enable Banking error (\(status)): \(msg)")
    }

    /// Sends a request, trying again up to twice when the connection drops or is slow (mobile data, switching
    /// Wi-Fi). Errors say what actually went wrong instead of always blaming the internet connection.
    private static func send(_ req: URLRequest) async throws -> (Data, URLResponse) {
        let retry: Set<URLError.Code> = [.timedOut, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost,
                                         .dnsLookupFailed, .secureConnectionFailed, .notConnectedToInternet]
        var attempt = 0
        while true {
            do { return try await session.data(for: req) }
            catch let e as URLError {
                attempt += 1
                if retry.contains(e.code) && attempt < 3 {
                    try? await Task.sleep(for: .seconds(Double(attempt) * 1.5))
                    continue
                }
                switch e.code {
                case .notConnectedToInternet, .dataNotAllowed:
                    throw APIError(message: "No internet connection. Sprout will sync when you're back online.")
                case .timedOut:
                    throw APIError(message: "Enable Banking took too long to answer. Pull down to try again.")
                case .cancelled, .networkConnectionLost:
                    throw APIError(message: "The sync was interrupted. Pull down to try again.")
                default:
                    throw APIError(message: "Couldn't reach Enable Banking (\(e.code.rawValue)). Pull down to try again.")
                }
            }
        }
    }

    /// Waits for a connection instead of failing at once when the phone is between networks.
    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.waitsForConnectivity = true
        c.timeoutIntervalForResource = 120
        return URLSession(configuration: c)
    }()

    func banks(_ country: String = "DE") async throws -> [J] {
        let res = try await call("GET", "/aspsps", query: ["country": country, "psu_type": "personal", "service": "AIS"])
        let list = (res["aspsps"] as? [J]) ?? []
        return list.compactMap { a -> J? in
            guard let name = a["name"] as? String else { return nil }
            let secs = (a["maximum_consent_validity"] as? NSNumber)?.intValue ?? 0
            return ["name": name, "country": a["country"] as? String ?? country, "max_days": secs / 86400]
        }.sorted { ($0["name"] as! String).lowercased() < ($1["name"] as! String).lowercased() }
    }

    /// Begin a bank login. Returns the URL to open inside Sprout.
    func startLogin(_ bank: String, _ country: String = "DE") async throws -> String {
        guard let info = try await banks(country).first(where: { ($0["name"] as! String) == bank }) else {
            throw APIError(message: "That bank isn't in Enable Banking's list for Germany.")
        }
        let maxDays = (info["max_days"] as? Int) ?? 0
        let days = min(maxDays > 0 ? maxDays : 90, 180)
        let validUntil = Day.utcStamp(Date().addingTimeInterval(Double(days) * 86400 - 300))
        let state = UUID().uuidString
        data.settings.ebPending = EBPending(state: state, bank: bank, country: country)
        try commit()
        let res = try await call("POST", "/auth", body: [
            "access": ["valid_until": validUntil], "aspsp": ["name": bank, "country": country], "state": state,
            "redirect_url": EB.redirect, "psu_type": "personal", "language": "en"])
        guard let url = res["url"] as? String else { throw APIError(message: "Enable Banking didn't return a login page.") }
        return url
    }

    /// Finish the login with the address the bank redirected to.
    func finishLogin(_ callback: String) async throws -> J {
        let comps = URLComponents(string: callback)
        let q = Dictionary((comps?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        if let e = q["error"] { throw APIError(message: "The bank login was not completed: \(q["error_description"] ?? e)") }
        guard let code = q["code"], !code.isEmpty else { throw APIError(message: "The bank didn't send back a login code. Try again.") }
        let pending = data.settings.ebPending
        if let s = q["state"], let p = pending, s != p.state {
            throw APIError(message: "That login belongs to an older attempt. Start the connection again.")
        }
        let s = try await call("POST", "/sessions", body: ["code": code])
        let bank = ((s["aspsp"] as? J)?["name"] as? String) ?? pending?.bank ?? "Bank"
        let validUntil = (s["access"] as? J)?["valid_until"] as? String
        let sessionId = s["session_id"] as? String ?? ""
        let accounts = (s["accounts"] as? [J]) ?? []
        for a in accounts {
            guard let uid = a["uid"] as? String else { continue }
            let name = (a["name"] as? String) ?? (a["product"] as? String) ?? "Account"
            let iban = (a["account_id"] as? J)?["iban"] as? String
            if let i = data.ebAccounts.firstIndex(where: { $0.uid == uid }) {
                data.ebAccounts[i].sessionId = sessionId
                data.ebAccounts[i].validUntil = validUntil
                data.ebAccounts[i].lastError = nil
            } else {
                data.ebAccounts.append(EBAccount(uid: uid, sessionId: sessionId, bank: bank, name: name, iban: iban,
                                                 currency: a["currency"] as? String ?? "EUR", validUntil: validUntil))
            }
        }
        data.settings.ebPending = nil
        try commit()
        let sync = await syncAll(first: true)
        return ["bank": bank, "accounts": accounts.count, "sync": sync]
    }

    func removeAccount(_ uid: String) throws {
        data.ebAccounts.removeAll { $0.uid == uid }
        try commit()
    }

    /// Saves one bank transaction; returns its id when it's new.
    private func store(_ uid: String, _ t: J) -> String? {
        let status = t["status"] as? String
        if let s = status, s != "BOOK" && s != "PDNG" { return nil }  // cancelled, rejected, scheduled
        let amtObj = (t["transaction_amount"] as? J) ?? [:]
        let amt = abs(Double("\(amtObj["amount"] ?? "0")") ?? 0)
        if amt == 0 { return nil }
        let out = (t["credit_debit_indicator"] as? String) == "DBIT"
        let amount = out ? -amt : amt
        let party = ((out ? t["creditor"] : t["debtor"]) as? J) ?? [:]
        let name = ((party["name"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
        let purpose = ((t["remittance_information"] as? [Any]) ?? []).compactMap { $0 as? String }.filter { !$0.isEmpty }
            .joined(separator: " ").trimmingCharacters(in: .whitespaces)
        var raw = [name, purpose].filter { !$0.isEmpty }.joined(separator: " ")
        // Card payments that are still pending come with no store and no text, only a code like "PMNT".
        // Name them plainly; the bank sends the store (e.g. "ABRECHNUNG KARTE LIDL") once it's booked.
        var hint: String? = Categorize.looksLikeStore(name) ? name : nil
        if raw.isEmpty {
            raw = status == "PDNG" ? "Card payment" : "Bank transfer"
            // About the amount of a subscription (card fees add a few cents once booked) and a month since you last
            // paid it: show it under that name until the bank books it with the real text.
            let day = (t["booking_date"] as? String) ?? Day.today
            if out, let sub = recurring().first(where: { s in
                guard (s["category"] as? String) == "subs", let m = s["monthly"] as? Double, let last = s["last"] as? String else { return false }
                return abs(m - amt) <= 0.02 * m && day >= Day.add(last, days: 25) && day <= Day.add(last, days: 37)
            }) {
                hint = sub["merchant"] as? String
            }
        }
        // The day you paid when the bank says so; otherwise the booking day (add() then reads the
        // card payment's own timestamp from the text).
        let d = (t["transaction_date"] as? String) ?? (t["booking_date"] as? String) ?? (t["value_date"] as? String) ?? Day.today
        let ref = (t["entry_reference"] as? String) ?? "\(d)|\(String(format: "%.2f", amount))|\(raw.prefix(40))"
        let id = "eb:\(uid):\(ref)"
        return add(d, amount, raw, "enablebanking", hint: hint, txId: id,
                   currency: (amtObj["currency"] as? String) ?? "EUR", accountId: uid, pending: status == "PDNG") ? id : nil
    }

    private func fetchBalance(_ i: Int, psu: [String: String]) async throws {
        let uid = data.ebAccounts[i].uid
        let res = try await call("GET", "/accounts/\(uid)/balances", extra: psu)
        let bals = ((res["balances"] as? [J]) ?? []).filter { b in
            let a = (b["balance_amount"] as? J)?["amount"]; return a != nil && "\(a!)" != ""
        }
        guard let best = bals.min(by: { a, b in
            (EB.balanceOrder.firstIndex(of: a["balance_type"] as? String ?? "") ?? 99) < (EB.balanceOrder.firstIndex(of: b["balance_type"] as? String ?? "") ?? 99)
        }), let amount = Double("\((best["balance_amount"] as! J)["amount"]!)") else { return }
        guard let j = data.ebAccounts.firstIndex(where: { $0.uid == uid }) else { return }
        data.ebAccounts[j].balance = amount
        data.ebAccounts[j].balanceType = best["balance_type"] as? String
        data.ebAccounts[j].balanceAt = Day.nowStamp()
    }

    /// Pull transactions for every connected account. Banks allow only a few unattended pulls a day (PSD2).
    /// userPresent: you started this sync (pull to refresh, Sync now), so the bank is told you're here.
    func syncAll(first: Bool = false, userPresent: Bool = false) async -> J {
        guard ebConfigured, !syncInFlight else { return ["added": 0, "errors": [String]()] }
        syncInFlight = true
        defer { syncInFlight = false }
        var added = 0
        var errors: [String] = []
        for uid in data.ebAccounts.map(\.uid) {
            guard let i = data.ebAccounts.firstIndex(where: { $0.uid == uid }) else { continue }
            let a = data.ebAccounts[i]
            let bank = a.bank ?? "Bank"
            if EB.expired(a.validUntil) { errors.append("\(bank): access expired. Reconnect in Settings to keep syncing."); continue }
            let start = (!first && a.syncedUntil != nil) ? Day.add(a.syncedUntil!, days: -7) : Day.add(Day.today, days: first ? -365 : -90)
            do {
                var fetched: [J] = []
                var params = ["date_from": start]
                var psu = (userPresent || first) ? PSU.headers() : [:]
                while true {
                    let res: J
                    do { res = try await call("GET", "/accounts/\(uid)/transactions", query: params, extra: psu) }
                    catch is PSUHeaderError where !psu.isEmpty {
                        psu = [:]  // this bank wants different "you're here" details: fall back to a normal sync
                        continue
                    }
                    fetched += (res["transactions"] as? [J]) ?? []
                    guard let key = res["continuation_key"] as? String, !key.isEmpty else { break }
                    params = ["date_from": start, "continuation_key": key]
                }
                // Pending items get a new reference once booked, so replace them with what the bank lists now. Only
                // after everything arrived: a failed sync keeps the ones you have.
                let isPending: (StoredTx) -> Bool = { $0.source == "enablebanking" && $0.accountId == uid && $0.pending }
                let before = Set(data.transactions.filter(isPending).map(\.id))
                data.transactions.removeAll(where: isPending)
                for t in fetched {
                    guard let id = store(uid, t) else { continue }
                    let stillPending = data.transactions.last(where: { $0.id == id })?.pending == true
                    if stillPending && before.contains(id) { continue }  // you've already seen this one
                    added += 1
                    // No alert for a pending payment with no store yet: you get one with the real store name
                    // when the bank books it.
                    let nameless = data.transactions.last(where: { $0.id == id })?.rawName == "Card payment"
                    if !first && !nameless { data.settings.unalertedTx = (data.settings.unalertedTx ?? []) + [id] }
                }
                relinkSplits()
                relinkPicks()
                do {
                    do { try await fetchBalance(i, psu: psu) }
                    catch is PSUHeaderError where !psu.isEmpty { try await fetchBalance(i, psu: [:]) }
                } catch { errors.append("\(bank): balance not updated (\(error.localizedDescription))") }
                if let j = data.ebAccounts.firstIndex(where: { $0.uid == uid }) {
                    data.ebAccounts[j].lastSync = Day.nowStamp()
                    data.ebAccounts[j].lastError = nil
                    data.ebAccounts[j].syncedUntil = Day.today
                }
            } catch {
                errors.append("\(bank): \(error.localizedDescription)")
                if let j = data.ebAccounts.firstIndex(where: { $0.uid == uid }) { data.ebAccounts[j].lastError = error.localizedDescription }
            }
        }
        data.settings.lastAutoRun = Day.nowStamp()
        try? commit()
        return ["added": added, "errors": errors]
    }

    func ebAccountsJSON() -> [J] {
        data.ebAccounts.sorted { (($0.bank ?? ""), ($0.name ?? "")) < (($1.bank ?? ""), ($1.name ?? "")) }.map { a in
            ["uid": a.uid, "bank": a.bank ?? NSNull(), "name": a.name ?? NSNull(), "valid_until": a.validUntil ?? NSNull(),
             "last_sync": a.lastSync ?? NSNull(), "last_error": a.lastError ?? NSNull(), "expired": EB.expired(a.validUntil),
             "iban_end": String((a.iban ?? "").suffix(4))]
        }
    }

    /// Latest known balance per connected account and the total.
    func balancesJSON() -> J {
        let accts: [J] = data.ebAccounts.filter { $0.balance != nil }
            .sorted { (($0.bank ?? ""), ($0.name ?? "")) < (($1.bank ?? ""), ($1.name ?? "")) }.map { a in
                ["bank": a.bank ?? NSNull(), "name": a.name ?? NSNull(), "iban_end": String((a.iban ?? "").suffix(4)),
                 "amount": r2(a.balance!), "kind": EB.availableTypes.contains(a.balanceType ?? "") ? "available" : "booked",
                 "as_of": a.balanceAt ?? NSNull()]
            }
        let total = data.ebAccounts.compactMap(\.balance).reduce(0, +)
        let asOf = data.ebAccounts.filter { $0.balance != nil }.compactMap(\.balanceAt).max()
        return ["total": accts.isEmpty ? NSNull() : r2(total) as Any, "accounts": accts, "as_of": asOf ?? NSNull()]
    }
}

// MARK: Setting up bank access on the phone itself (no Mac needed)

struct PSUHeaderError: Error {}

enum PEMKey {
    /// Reads an RSA private key from a .pem file (PKCS#8 "BEGIN PRIVATE KEY" or PKCS#1 "BEGIN RSA PRIVATE KEY")
    /// and returns it as PKCS#1 DER, the form iOS's Security framework reads.
    static func pkcs1DER(fromPEM text: String) throws -> Data {
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        let isPKCS8 = lines.contains("-----BEGIN PRIVATE KEY-----")
        let isPKCS1 = lines.contains("-----BEGIN RSA PRIVATE KEY-----")
        guard isPKCS8 || isPKCS1 else { throw APIError(message: "That file isn't a private key. Choose the .pem file Enable Banking gave you.") }
        let body = lines.filter { !$0.hasPrefix("-----") && !$0.isEmpty }.joined()
        guard let der = Data(base64Encoded: body) else { throw APIError(message: "The key file looks damaged.") }
        return isPKCS1 ? der : try unwrapPKCS8(der)
    }

    /// PrivateKeyInfo ::= SEQUENCE { INTEGER version, SEQUENCE algorithm, OCTET STRING privateKey }
    private static func unwrapPKCS8(_ d: Data) throws -> Data {
        let b = [UInt8](d)
        var i = 0
        func header(_ tag: UInt8) throws -> Int {
            guard i < b.count, b[i] == tag else { throw APIError(message: "The key file isn't an RSA key Sprout can read.") }
            i += 1
            guard i < b.count else { throw APIError(message: "The key file looks damaged.") }
            var len = Int(b[i]); i += 1
            if len & 0x80 != 0 {
                let n = len & 0x7f
                guard n <= 4, i + n <= b.count else { throw APIError(message: "The key file looks damaged.") }
                len = 0
                for _ in 0..<n { len = (len << 8) | Int(b[i]); i += 1 }
            }
            return len
        }
        _ = try header(0x30)                    // PrivateKeyInfo
        let vlen = try header(0x02); i += vlen  // version
        let alen = try header(0x30); i += alen  // algorithm (rsaEncryption)
        let klen = try header(0x04)             // privateKey
        guard i + klen <= b.count else { throw APIError(message: "The key file looks damaged.") }
        return Data(b[i..<(i + klen)])
    }
}

extension LocalEngine {
    /// Save your Enable Banking app ID and private key on this phone (key in the Keychain), after checking
    /// that Enable Banking accepts them.
    func setBankAccess(appId: String, pem: String) async throws -> Int {
        let id = appId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard UUID(uuidString: id) != nil else { throw APIError(message: "The application ID should look like 45ea7f7f-2556-…") }
        let der = try PEMKey.pkcs1DER(fromPEM: pem)
        let attrs: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeRSA, kSecAttrKeyClass as String: kSecAttrKeyClassPrivate]
        guard SecKeyCreateWithData(der as CFData, attrs as CFDictionary, nil) != nil else {
            throw APIError(message: "iOS couldn't read that key. Choose the .pem file Enable Banking gave you.")
        }
        let oldId = data.settings.ebAppId, oldKey = Keychain.get(EB.keyItem)
        data.settings.ebAppId = id
        Keychain.set(der.base64EncodedString(), for: EB.keyItem)
        tokenCacheValue = nil
        do {
            let n = try await banks("DE").count  // proves the key and ID work together
            try commit()
            return n
        } catch {
            data.settings.ebAppId = oldId
            Keychain.set(oldKey, for: EB.keyItem)
            tokenCacheValue = nil
            throw error
        }
    }
}
