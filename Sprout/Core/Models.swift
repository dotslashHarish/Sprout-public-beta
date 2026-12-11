import Foundation

// Shapes of the JSON the Sprout server returns. Keys arrive in snake_case and are
// converted by the decoder (by_cat -> byCat, safe_per_day -> safePerDay, ...).

struct Category: Codable, Identifiable, Hashable {
    let id: String
    let label: String
    let group: String
    var icon: String?       // your own categories only
    var color: String?
    var custom: Bool?
}

struct StoreStat: Codable, Identifiable, Hashable {
    var id: String { merchant }
    let merchant: String
    let category: String
    let total: Double
    let count: Int
    let avg: Double?
    let share: Double?
}

struct Summary: Codable {
    let income: Double
    let spent: Double
    let saved: Double
    let withdrawn: Double?
    let byCat: [String: Double]
    let stores: [StoreStat]
}

struct WeekInfo: Codable {
    let start: String
    let end: String
    let spent: Double
    let allowance: Double
}

struct Goal: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let target: Double
    let saved: Double
    let due: String?
}

struct BankAccount: Codable, Identifiable, Hashable {
    var id: String { uid }
    let uid: String
    let bank: String?
    let name: String?
    let ibanEnd: String?
    let validUntil: String?
    let lastSync: String?
    let lastError: String?
    let expired: Bool?
}

struct CashWallet: Codable {
    let balance: Double
    let withdrawn: Double
    let spent: Double
    let unlogged30d: Double
    let set: Bool

    // The decoder turns "unlogged_30d" into "unlogged30D" (it capitalises the "d" after the digits), so map
    // that spelling explicitly. Missing this one key used to make the whole Overview fail to load.
    enum CodingKeys: String, CodingKey {
        case balance, withdrawn, spent, set
        case unlogged30d = "unlogged30D"
    }
}

struct BalanceAccount: Codable, Hashable {
    let bank: String?
    let name: String?
    let ibanEnd: String?
    let amount: Double
    let kind: String?
    let asOf: String?
}

struct Balance: Codable {
    let total: Double?
    let accounts: [BalanceAccount]
    let asOf: String?
}

struct AppState: Codable {
    let demo: Bool
    let month: String
    let today: String
    let categories: [Category]
    let summary: Summary
    let budgets: [String: Double]
    let spendBudget: Double
    let daysLeft: Int
    let safePerDay: Double?
    let remaining: Double
    let week: WeekInfo
    let goals: [Goal]
    let ebConfigured: Bool?
    let ebAccounts: [BankAccount]?
    let cash: CashWallet
    let balance: Balance?
    let hasData: Bool
    // Bills (rent, phone, insurance, subscriptions, uni) vs everyday spending, this month.
    let billsSpent: Double?
    let everydaySpent: Double?
    let billsBudget: Double?
    let everydayBudget: Double?
    let owedToYou: Double?      // your friends' part of bills you split
    let incomeForMonth: Double? // money for this month, counting the last 10 days of the month before

    /// Categories you can pick or budget for (Pending is set by Sprout until the bank books a payment).
    var choices: [Category] { categories.filter { $0.id != "pending" } }
    func label(for category: String) -> String {
        categories.first { $0.id == category }?.label ?? category.capitalized
    }
}

struct Challenge: Codable, Identifiable, Hashable {
    let id: String
    let key: String
    let type: String      // "max" or "min"
    let target: Double
    let unit: String      // "eur", "count", "days"
    let last: Double
    let title: String
    let detail: String
    let value: Double?
    let status: String?   // on_track, in_progress, over, met, missed
}

struct PlanWeek: Codable {
    let week: String
    let start: String
    let end: String
    let complete: Bool?
    let challenges: [Challenge]
    let met: Int?
}

struct Plan: Codable {
    let current: PlanWeek
    let last: PlanWeek
}

struct Transaction: Codable, Identifiable, Hashable {
    let id: String
    let date: String
    let amount: Double
    let rawName: String
    let merchant: String
    let source: String
    let pending: Int
    let category: String
    var fullAmount: Double?     // what you paid, when `amount` is only your part of a split bill
    var splitPeople: Int?
}

/// A bill you paid for several people.
struct SplitBill: Codable, Identifiable, Hashable {
    let id: String
    let txId: String
    let merchant: String
    let category: String
    let date: String
    let total: Double
    let people: Int
    let owed: Double
    let paidBack: Double
    let left: Double
    let with: String?
    var manual: Bool?       // added by hand, not part of a payment
    var note: String?
    var lentCash: Bool?
}
struct SplitList: Codable { let total: Double; let splits: [SplitBill]; var borrows: [FriendBuy]? }

/// Something a friend paid for you.
struct FriendBuy: Codable, Identifiable, Hashable {
    let id: String
    let merchant: String
    let category: String
    let date: String
    let total: Double
    let people: Int
    let share: Double
    let left: Double
    let with: String?
}

struct Tip: Codable, Hashable {
    let level: String
    let title: String
    let detail: String
    let savingMonth: Double
}

struct ReportCategory: Codable, Hashable {
    let category: String
    let label: String
    let spent: Double
    let weeklyBudget: Double
}

struct Biggest: Codable, Hashable {
    let merchant: String
    let amount: Double
    let date: String
}

struct Report: Codable {
    let week: String
    let start: String
    let end: String
    let complete: Bool
    let spent: Double
    let allowance: Double
    let prevSpent: Double
    let everydaySpent: Double?
    let billsSpent: Double?
    let avg4Spent: Double?
    let categories: [ReportCategory]
    let stores: [StoreStat]
    let biggest: Biggest?
    let newStores: [String]
    let txCount: Int
    let advice: [Tip]
    let challenges: PlanWeek?
    let coach: String?
}

struct ReportSummary: Codable, Identifiable, Hashable {
    var id: String { week }
    let week: String
    let start: String
    let end: String
    let spent: Double
    let allowance: Double
    let hasCoach: Bool
}

struct Recurring: Codable, Identifiable, Hashable {
    var id: String { merchant }
    let merchant: String
    let monthly: Double
    let category: String
    let last: String
}

struct StoresResponse: Codable {
    let start: String
    let end: String
    let spent: Double
    let stores: [StoreStat]
}

struct BankOption: Codable, Identifiable, Hashable {
    var id: String { name }
    let name: String
    let country: String
    let maxDays: Int?
}

struct PairStatus: Codable {
    let open: Bool
    let code: String?
    let expiresIn: Int?
    let devices: [PairedDevice]
    let lan: Bool
}

struct PairedDevice: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let paired: String
}

struct OK: Codable { let ok: Bool? }
struct URLResponseBody: Codable { let url: String }
struct TokenResponse: Codable { let token: String }
struct SyncResult: Codable { let added: Int; let errors: [String] }
struct FinishResult: Codable { let bank: String; let accounts: Int; let sync: SyncResult }
struct CoachResult: Codable { let coach: String }

struct MonthTotal: Codable, Identifiable, Hashable {
    var id: String { month }
    let month: String
    let spent: Double
    let income: Double
    let saved: Double
    let count: Int
}

struct BudgetSuggestion: Codable, Identifiable, Hashable {
    var id: String { category }
    let category: String
    let label: String
    let current: Double
    let suggested: Double
    let avg: Double
    let reason: String
}
