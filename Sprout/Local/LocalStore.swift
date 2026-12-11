import Foundation

// Everything Sprout knows, kept in one file on this device. No server, no iCloud, no backups.

struct StoredTx: Codable, Hashable {
    var id: String
    var date: String                // yyyy-MM-dd
    var amount: Double              // negative = money out
    var currency: String
    var rawName: String             // what the bank sent
    var merchant: String            // cleaned store name
    var autoCategory: String
    var categoryOverride: String?   // set when you change one transaction by hand
    var source: String              // enablebanking | csv | manual | cash
    var accountId: String?
    var pending: Bool
    var dedupeKey: String
    var createdAt: String
}

struct StoredGoal: Codable, Hashable {
    var id: String
    var name: String
    var target: Double
    var saved: Double
    var due: String?
}

struct EBAccount: Codable, Hashable {
    var uid: String
    var sessionId: String
    var bank: String?
    var name: String?
    var iban: String?
    var currency: String?
    var validUntil: String?
    var lastSync: String?
    var lastError: String?
    var syncedUntil: String?
    var balance: Double?
    var balanceType: String?
    var balanceAt: String?
}

struct EBPending: Codable, Hashable {
    var state: String
    var bank: String
    var country: String
}

/// A weekly challenge as fixed on the Monday it was created (targets don't move during the week).
struct ChallengeDef: Codable, Hashable {
    var id: String
    var key: String
    var type: String
    var target: Double
    var unit: String
    var last: Double
    var title: String
    var detail: String
}

struct LocalSettings: Codable, Hashable {
    var cashBaseline: Double?
    var dticketPrice: Double = 63
    var hasSemesterticket = false
    var expectedIncome: Double = 0
    var lastAutoRun: String?
    var ebAppId: String?
    var ebPending: EBPending?
    // Optional so data saved by earlier versions still loads.
    var unalertedTx: [String]?      // new bank transactions not yet announced
    var insuranceMoved: Bool?       // insurance got its own category (done once)
    var budgetAlerts: [String]?     // "2026-12:dining:80" warnings already sent
    var alertedKeys: [String]?      // "date|amount|store" of purchases already announced (pending ones come back once booked)
}

struct LocalData: Codable {
    var version = 1
    var transactions: [StoredTx] = []
    var merchantRules: [String: String] = [:]
    var budgets: [String: Double] = [:]
    var goals: [StoredGoal] = []
    var settings = LocalSettings()
    var ebAccounts: [EBAccount] = []
    var plans: [String: [ChallengeDef]] = [:]
    var splits: [BillSplit]?        // optional so data saved by earlier versions still loads
    var borrows: [Borrow]?          // things friends paid for you
    var cardNotes: [CardNote]?      // card payments your iPhone reported before the bank did
    var storePicks: [String: String]?   // transaction id -> the store you chose yourself
    var customCategories: [CustomCategory]?
    var categoryPicks: [String: CategoryPick]?  // categories you chose for payments not booked yet
}

/// Reads and writes Sprout's file in the app's private folder. The file is encrypted by iOS while the
/// phone is locked (after the first unlock, so background refresh can still update it) and is excluded
/// from iCloud and computer backups, so your data stays on this phone only.
final class LocalStore: Sendable {
    let url: URL

    init(folder: URL? = nil) {
        let dir = folder ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Sprout", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent("sprout-data.json")
    }

    var exists: Bool { FileManager.default.fileExists(atPath: url.path) }

    func load() -> LocalData {
        guard let d = try? Data(contentsOf: url), let v = try? JSONDecoder().decode(LocalData.self, from: d) else { return LocalData() }
        return v
    }

    func save(_ data: LocalData) throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        let bytes = try enc.encode(data)
        #if os(iOS)
        try bytes.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try bytes.write(to: url, options: [.atomic])
        #endif
        var u = url
        var rv = URLResourceValues()
        rv.isExcludedFromBackup = true
        try? u.setResourceValues(rv)
    }
}

/// Calendar days as "yyyy-MM-dd" strings, Monday-first weeks (as in Germany), in the phone's time zone.
enum Day {
    static let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2
        c.minimumDaysInFirstWeek = 4  // ISO weeks
        c.timeZone = .current
        return c
    }()
    private static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.calendar = cal; f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func string(_ d: Date) -> String { fmt.string(from: d) }
    static func date(_ s: String) -> Date? { fmt.date(from: String(s.prefix(10))) }
    static var today: String { string(Date()) }

    static func add(_ s: String, days: Int) -> String {
        guard let d = date(s), let n = cal.date(byAdding: .day, value: days, to: d) else { return s }
        return string(n)
    }

    static func between(_ a: String, _ b: String) -> Int {
        guard let x = date(a), let y = date(b) else { return 0 }
        return cal.dateComponents([.day], from: x, to: y).day ?? 0
    }

    /// Monday and Sunday of the week containing s.
    static func week(_ s: String) -> (String, String) {
        guard let d = date(s) else { return (s, s) }
        let wd = cal.component(.weekday, from: d)  // 1 = Sunday
        let back = (wd + 5) % 7
        let start = add(s, days: -back)
        return (start, add(start, days: 6))
    }

    static func isoWeek(_ s: String) -> String {
        guard let d = date(s) else { return s }
        let y = cal.component(.yearForWeekOfYear, from: d), w = cal.component(.weekOfYear, from: d)
        return String(format: "%04d-W%02d", y, w)
    }

    static func monthBounds(_ month: String) -> (String, String) {
        let parts = month.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2, let first = cal.date(from: DateComponents(year: parts[0], month: parts[1], day: 1)),
              let range = cal.range(of: .day, in: .month, for: first) else { return (month + "-01", month + "-28") }
        return (String(format: "%04d-%02d-01", parts[0], parts[1]), String(format: "%04d-%02d-%02d", parts[0], parts[1], range.count))
    }

    static func day(_ s: String) -> Int { Int(s.suffix(2)) ?? 1 }

    private static let stamp = try! NSRegularExpression(pattern: #"\b(?:(\d{2})[-.](\d{2})[-.](\d{4})|(\d{4})-(\d{2})-(\d{2}))T\d{2}:\d{2}"#)

    /// The day you actually paid. Card payments post 1-4 days later ("ABRECHNUNG KARTE Lidl//Berlin/DE
    /// 28-11-2026T15:21:32 ..." booked on 1 Dec); the bank text carries the real time, so use it when it's
    /// plausible (on or up to 14 days before the booking date).
    static func purchase(_ raw: String, booked: String) -> String {
        guard let m = stamp.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)) else { return booked }
        func g(_ i: Int) -> String? { Range(m.range(at: i), in: raw).map { String(raw[$0]) } }
        let d: String
        if let dd = g(1), let mm = g(2), let yy = g(3) { d = "\(yy)-\(mm)-\(dd)" }
        else if let yy = g(4), let mm = g(5), let dd = g(6) { d = "\(yy)-\(mm)-\(dd)" }
        else { return booked }
        guard date(d) != nil, string(date(d)!) == d, date(booked) != nil else { return booked }
        let gap = between(d, booked)
        return (0...14).contains(gap) ? d : booked
    }

    static func nowStamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f.string(from: Date())
    }

    static func utcStamp(_ d: Date = Date()) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: d)
    }
}
