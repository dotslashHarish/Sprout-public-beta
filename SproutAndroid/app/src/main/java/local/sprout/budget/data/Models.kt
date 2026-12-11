package local.sprout.budget.data

import kotlinx.serialization.Serializable
import java.util.Locale
import kotlin.math.abs
import kotlin.math.floor

// ---- What's saved on this phone. Field names match the iPhone app, so its backups open here too. ----

@Serializable
data class StoredTx(
    var id: String,
    var date: String,                    // yyyy-MM-dd
    var amount: Double,                  // negative = money out
    var currency: String = "EUR",
    var rawName: String = "",            // what the bank sent
    var merchant: String = "",           // cleaned store name
    var autoCategory: String = "other",
    var categoryOverride: String? = null,
    var source: String = "manual",       // enablebanking | csv | manual | cash | friend
    var accountId: String? = null,
    var pending: Boolean = false,
    var dedupeKey: String = "",
    var createdAt: String = "",
)

@Serializable
data class StoredGoal(var id: String, var name: String, var target: Double, var saved: Double = 0.0, var due: String? = null)

@Serializable
data class EBAccount(
    var uid: String,
    var sessionId: String = "",
    var bank: String? = null,
    var name: String? = null,
    var iban: String? = null,
    var currency: String? = null,
    var validUntil: String? = null,
    var lastSync: String? = null,
    var lastError: String? = null,
    var syncedUntil: String? = null,
    var balance: Double? = null,
    var balanceType: String? = null,
    var balanceAt: String? = null,
    var identificationHash: String? = null,   // stays the same when you reconnect; the uid doesn't
)

@Serializable
data class EBPending(val state: String, val bank: String, val country: String)

@Serializable
data class ChallengeDef(
    val id: String, val key: String, val type: String, val target: Double, val unit: String,
    val last: Double, val title: String, val detail: String,
)

@Serializable
data class LocalSettings(
    var cashBaseline: Double? = null,
    var dticketPrice: Double = 63.0,
    var hasSemesterticket: Boolean = false,
    var expectedIncome: Double = 0.0,
    var lastAutoRun: String? = null,
    var ebAppId: String? = null,
    var ebPending: EBPending? = null,
    var unalertedTx: List<String>? = null,
    var insuranceMoved: Boolean? = null,
    var budgetAlerts: List<String>? = null,
    var alertedKeys: List<String>? = null,
)

@Serializable
data class SplitPayment(val date: String, val amount: Double, val cash: Boolean, val offset: String? = null)

/** A payment you covered for several people, or money someone owes you. */
@Serializable
data class BillSplit(
    val id: String,
    var txId: String,
    var merchant: String,
    var category: String,
    var date: String,
    var total: Double,
    var people: Int,
    var owed: Double,
    var with: String? = null,
    val payments: MutableList<SplitPayment> = mutableListOf(),
    val createdAt: String,
    val note: String? = null,
    val lentCash: Boolean? = null,
) {
    val manual get() = txId.startsWith("owed:")
    val paidBack get() = r2(payments.sumOf { it.amount })
    val left get() = maxOf(0.0, r2(owed - paidBack))

    companion object {
        fun othersShare(total: Double, people: Int) = r2(total - r2(total / maxOf(people, 1)))
    }
}

/** Something a friend paid for you. The purchase itself is a transaction with source "friend". */
@Serializable
data class Borrow(
    val txId: String,
    val with: String? = null,
    val total: Double,
    val people: Int,
    val payments: MutableList<SplitPayment> = mutableListOf(),
    val createdAt: String,
)

@Serializable
data class LocalData(
    var version: Int = 1,
    val transactions: MutableList<StoredTx> = mutableListOf(),
    val merchantRules: MutableMap<String, String> = mutableMapOf(),
    val budgets: MutableMap<String, Double> = mutableMapOf(),
    val goals: MutableList<StoredGoal> = mutableListOf(),
    val settings: LocalSettings = LocalSettings(),
    val ebAccounts: MutableList<EBAccount> = mutableListOf(),
    val plans: MutableMap<String, List<ChallengeDef>> = mutableMapOf(),
    val splits: MutableList<BillSplit> = mutableListOf(),
    val borrows: MutableList<Borrow> = mutableListOf(),
    val storePicks: MutableMap<String, String> = mutableMapOf(),
)

// ---- What the screens show. ----

data class Tx(
    val id: String, val date: String,
    val amount: Double,                  // your part, when the bill is split
    val rawName: String, val merchant: String, val source: String, val pending: Boolean,
    val category: String, val createdAt: String,
    val paid: Double,                    // what actually left your account or wallet
    val people: Int? = null,
) {
    val month get() = date.take(7)
}

@Serializable
data class StoreStat(
    val merchant: String, val category: String, val total: Double, val count: Int,
    val largest: Double, val avg: Double, val share: Double,
)

@Serializable
data class Summary(
    val income: Double, val spent: Double, val saved: Double, val withdrawn: Double,
    val byCat: Map<String, Double>, val stores: List<StoreStat>, val count: Int,
)

@Serializable
data class CashWallet(val balance: Double, val withdrawn: Double, val spent: Double, val unlogged30d: Double, val set: Boolean)

data class BalanceAccount(val bank: String?, val ibanEnd: String, val amount: Double)

data class BankAccount(
    val uid: String, val bank: String, val name: String, val ibanEnd: String,
    val validUntil: String?, val lastSync: String?, val lastError: String?, val expired: Boolean,
)

data class AppState(
    val month: String, val today: String, val summary: Summary, val budgets: Map<String, Double>,
    val spendBudget: Double, val daysLeft: Int, val remaining: Double,
    val ebConfigured: Boolean, val accounts: List<BankAccount>, val incomeForMonth: Double,
    val owedToYou: Double, val hasData: Boolean, val cash: CashWallet,
    val balanceTotal: Double?, val balances: List<BalanceAccount>,
    val billsSpent: Double, val everydaySpent: Double, val billsBudget: Double, val everydayBudget: Double,
)

@Serializable
data class Challenge(
    val id: String, val key: String, val type: String, val target: Double, val unit: String, val last: Double,
    val title: String, val detail: String, val value: Double, val status: String,
)

@Serializable
data class PlanWeek(val week: String, val start: String, val end: String, val complete: Boolean, val challenges: List<Challenge>) {
    val met get() = challenges.count { it.status == "met" }
}

@Serializable
data class Tip(val level: String, val title: String, val detail: String, val savingMonth: Double)

data class ReportCategory(val category: String, val label: String, val spent: Double)
data class Biggest(val merchant: String, val amount: Double, val date: String)

data class Report(
    val week: String, val start: String, val end: String, val complete: Boolean,
    val spent: Double, val prevSpent: Double, val everydaySpent: Double, val billsSpent: Double,
    val categories: List<ReportCategory>, val stores: List<StoreStat>, val biggest: Biggest?,
    val advice: List<Tip>, val challenges: PlanWeek,
)

data class ReportSummary(val week: String, val start: String, val end: String, val spent: Double)

@Serializable
data class Recurring(val merchant: String, val monthly: Double, val category: String, val last: String)

@Serializable
data class MonthTotal(val month: String, val spent: Double, val income: Double, val saved: Double, val count: Int)

@Serializable
data class BudgetSuggestion(val category: String, val label: String, val current: Double, val suggested: Double, val avg: Double, val reason: String)

data class StoreName(val name: String, val category: String, val yours: Boolean)

data class FriendBuy(
    val id: String, val merchant: String, val category: String, val date: String, val total: Double,
    val people: Int, val share: Double, val left: Double, val with: String?,
)

data class RecapCat(val id: String, val label: String, val amount: Double)
data class Recap(
    val month: String, val spent: Double, val income: Double, val saved: Double, val prevMonth: String, val prevSpent: Double,
    val bills: Double, val everyday: Double, val kept: Int, val budgeted: Int, val over: List<Pair<String, Double>>,
    val categories: List<RecapCat>, val purchases: Int, val spendDays: Int, val noSpendDays: Int, val days: Int,
    val stores: Int, val topStore: StoreStat?, val biggest: Biggest?,
)

data class Alert(val id: String, val title: String, val body: String)
data class BankOption(val name: String, val country: String, val maxDays: Int)
data class SyncResult(val added: Int, val errors: List<String>)
data class FinishResult(val bank: String, val accounts: Int, val sync: SyncResult)
data class ImportResult(val transactions: Int, val bank: Boolean)

/** An error whose message is written for the person using the app. */
class AppError(message: String) : Exception(message)

// ---- Numbers ----

/** Rounds halves away from zero, like the iPhone app. */
fun round0(v: Double): Double = if (v < 0) -floor(-v + 0.5) else floor(v + 0.5)
fun r2(v: Double): Double = round0(v * 100) / 100

/** Amounts inside tips and reports: "€1,234.50", "−€3.00". */
fun eur(v: Double): String = (if (v < 0) "−" else "") + "€" + String.format(Locale.US, "%,.2f", abs(v))

fun cents(v: Double): String = String.format(Locale.US, "%.2f", v)

/** What someone typed: "12,50" and "12.50" both work. */
fun parseEuro(s: String): Double? = s.trim().replace(',', '.').toDoubleOrNull()?.takeIf { it.isFinite() }
