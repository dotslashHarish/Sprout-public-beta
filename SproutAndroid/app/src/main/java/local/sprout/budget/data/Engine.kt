package local.sprout.budget.data

import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.util.UUID
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

val sproutJson = Json { ignoreUnknownKeys = true; explicitNulls = false; coerceInputValues = true; encodeDefaults = true }

/** Where the bank key is kept. On the phone that's encrypted with Android's Keystore; tests use memory. */
interface Secrets {
    fun get(name: String): String?
    fun set(name: String, value: String?)
}

/** Reads and writes Sprout's one file in the app's private folder. */
class LocalStore(val file: File) {
    val exists get() = file.exists()

    fun load(): LocalData {
        if (!file.exists()) return LocalData()
        return try {
            sproutJson.decodeFromString(file.readText())
        } catch (e: Exception) {
            // Never overwrite data that can't be read: keep it beside the new file.
            file.copyTo(File(file.parentFile, "sprout-data.unreadable-${System.currentTimeMillis()}.json"), overwrite = true)
            LocalData()
        }
    }

    fun save(d: LocalData) {
        file.parentFile?.mkdirs()
        val tmp = File(file.parentFile, file.name + ".tmp")
        tmp.outputStream().use { it.write(sproutJson.encodeToString(d).toByteArray()); it.fd.sync() }
        if (!tmp.renameTo(file)) throw AppError("Couldn't save on this phone. Is the storage full?")
    }
}

fun newId(): String = UUID.randomUUID().toString()

/**
 * Sprout's engine: your transactions and everything worked out from them. Port of the iPhone app's LocalEngine.
 * Call it from one thread only (AppModel does).
 */
class Engine(val store: LocalStore, val secrets: Secrets, val http: Http = RealHttp) {
    var data: LocalData = store.load()
        private set
    private var effective: List<Tx>? = null
    internal var syncInFlight = false
    internal var tokenCache: Pair<String, Long>? = null

    fun commit() {
        effective = null
        store.save(data)
    }

    fun replaceAll(d: LocalData) {
        data = d
        commit()
    }

    fun eraseAll() {
        data = LocalData()
        effective = null
        tokenCache = null
        store.file.parentFile?.listFiles { f -> f.name.startsWith("sprout-data") }?.forEach { it.delete() }
        secrets.set(EB.KEY, null)
    }

    // ---- Transactions ----

    private fun dedupeKey(d: String, amount: Double, raw: String) =
        "$d|${cents(amount)}|" + raw.lowercase().filter { it in 'a'..'z' || it in '0'..'9' }.take(32)

    /** Adds or updates one transaction. False when it already existed. */
    fun add(
        day: String, amountIn: Double, raw: String, source: String, hint: String? = null, txId: String? = null,
        currency: String = "EUR", accountId: String? = null, pending: Boolean = false, category: String? = null, fallback: String? = null,
    ): Boolean {
        val amount = r2(amountIn)
        val d = Day.purchase(raw, day)
        var (merchant, auto) = Categorize.identify(raw, amount, hint)
        if (fallback != null && fallback in Categorize.ids && (auto == "other" || auto == "income") &&
            !(auto == "income" && fallback != "income" && amount > 0)) auto = fallback
        val key = dedupeKey(d, amount, raw)
        // Bank feeds carry their own IDs and update in place; files are matched by content.
        if (source == "csv" && data.transactions.any { it.dedupeKey == key }) return false
        effective = null
        data.transactions.firstOrNull { txId != null && it.id == txId }?.let { t ->
            t.date = d; t.amount = amount; t.rawName = raw; t.merchant = merchant; t.autoCategory = auto; t.pending = pending
            return false
        }
        data.transactions += StoredTx(
            id = txId ?: newId(), date = d, amount = amount, currency = currency, rawName = raw, merchant = merchant, autoCategory = auto,
            categoryOverride = category?.takeIf { it in Categorize.ids }, source = source, accountId = accountId, pending = pending,
            dedupeKey = key, createdAt = Day.nowStamp(),
        )
        return true
    }

    /** Every transaction with its effective category: your choice for it, then your rule for the store, then the guess. */
    fun allTx(): List<Tx> {
        effective?.let { return it }
        val splits = data.splits.asReversed().associateBy { it.txId }
        val rows = data.transactions.map { t ->
            var merchant = t.merchant
            var auto = t.autoCategory
            data.storePicks[t.id]?.let { name ->
                merchant = name
                val known = Categorize.identify(name, t.amount).second
                if (known != "other" && known != "income") auto = known
            }
            var cat = t.categoryOverride ?: data.merchantRules[merchant] ?: auto
            // Spending the bank hasn't booked yet waits in Pending, then takes its real category.
            if (t.pending && t.amount < 0 && Categorize.isSpending(cat)) cat = "pending"
            val sp = splits[t.id]
            Tx(t.id, t.date, if (sp != null) min(0.0, r2(t.amount + sp.owed)) else t.amount, t.rawName, merchant, t.source,
                t.pending, cat, t.createdAt, t.amount, sp?.people)
        }.sortedWith(compareByDescending<Tx> { it.date }.thenByDescending { it.createdAt })
        effective = rows
        return rows
    }

    fun listTx(start: String, end: String) = allTx().filter { it.date in start..end }
    fun monthTx(month: String): List<Tx> = Day.monthBounds(month).let { (s, e) -> listTx(s, e) }

    fun addManual(desc: String, amount: Double, date: String, moneyIn: Boolean, cash: Boolean, category: String?) {
        if (amount <= 0) throw AppError("Enter an amount.")
        val name = desc.trim().ifEmpty { if (cash) "Cash" else "Transaction" }
        add(date, if (moneyIn) amount else -amount, name, if (cash) "cash" else "manual", hint = name, txId = newId(), category = category)
        commit()
    }

    fun setCategory(id: String, category: String) {
        if (category !in Categorize.ids) throw AppError("Unknown category.")
        val t = data.transactions.firstOrNull { it.id == id } ?: throw AppError("That transaction is gone.")
        t.categoryOverride = category
        commit()
    }

    /** Every purchase at this store, past and future, uses the category. */
    fun setStoreRule(merchant: String, category: String) {
        if (merchant.isBlank() || category !in Categorize.ids) throw AppError("Pick a store and a category.")
        data.merchantRules[merchant] = category
        val ids = allTx().filter { it.merchant == merchant }.map { it.id }.toSet()
        data.transactions.filter { it.id in ids }.forEach { it.categoryOverride = null }
        commit()
    }

    fun deleteTx(id: String) {
        dropBorrow(id)
        data.transactions.removeAll { it.id == id }
        data.splits.filter { it.txId == id }.forEach { dropSplit(it.id) }
        commit()
    }

    /** You chose the store yourself. */
    fun pickStore(txId: String, store: String) {
        if (allTx().none { it.id == txId }) throw AppError("That transaction is gone. Pull down to refresh.")
        val name = store.trim()
        if (name.isEmpty()) data.storePicks.remove(txId) else data.storePicks[txId] = name
        commit()
    }

    /** Stores to choose from: yours first (most visited on top), then every store Sprout knows. */
    fun storeNames(): List<StoreName> {
        val mine = allTx().filter { Categorize.isSpending(it.category) && it.merchant !in setOf("Card payment", "Cash", "Unknown") }.groupBy { it.merchant }
        val yours = mine.entries.sortedWith(compareByDescending<Map.Entry<String, List<Tx>>> { it.value.size }.thenBy { it.key })
            .map { StoreName(it.key, data.merchantRules[it.key] ?: Categorize.catOfKnown[it.key] ?: it.value.first().category, true) }
        val lower = mine.keys.map { it.lowercase() }.toSet()
        return yours + MERCHANTS.filter { Categorize.isSpending(it.category) && it.name.lowercase() !in lower }
            .map { StoreName(it.name, data.merchantRules[it.name] ?: it.category, false) }.sortedBy { it.name }
    }

    fun summarize(start: String, end: String): Summary {
        class Acc(val merchant: String, val category: String) { var total = 0.0; var count = 0; var largest = 0.0 }
        var income = 0.0; var spent = 0.0; var saved = 0.0; var withdrawn = 0.0
        val byCat = linkedMapOf<String, Double>()
        val stores = linkedMapOf<String, Acc>()
        val rows = listTx(start, end)
        for (t in rows) {
            val c = t.category
            if (c == "income") { income += t.amount; continue }
            val out = -t.amount
            if (Categorize.group(c) == "transfer") { if (c == "cashout") withdrawn += out; continue }   // money moving, not spending
            byCat[c] = (byCat[c] ?: 0.0) + out
            if (c == "savings") { saved += out; continue }
            spent += out
            val st = stores.getOrPut(t.merchant) { Acc(t.merchant, c) }
            st.total += out
            if (out > 0) st.count++
            st.largest = max(st.largest, out)
        }
        return Summary(income, spent, saved, withdrawn, byCat,
            stores.values.sortedByDescending { it.total }.map { s ->
                val total = r2(s.total)
                StoreStat(s.merchant, s.category, total, s.count, r2(s.largest), if (s.count > 0) r2(total / s.count) else 0.0,
                    if (spent > 0) round0(total / spent * 10000) / 10000 else 0.0)
            }, rows.size)
    }

    // ---- Cash wallet ----

    private fun cashTotals(start: String = "0000-01-01", end: String = "9999-12-31"): Triple<Double, Double, Double> {
        var w = 0.0; var s = 0.0; var r = 0.0
        for (t in listTx(start, end)) {
            if (t.category == "cashout") w += -t.paid
            else if (t.source == "cash") { if (t.paid < 0) s += -t.paid else r += t.paid }
        }
        data.splits.flatMap { it.payments }.filter { it.cash && it.date in start..end }.forEach { r += it.amount }   // paid back to you
        data.splits.filter { it.lentCash == true && it.date in start..end }.forEach { s += it.total }               // cash you lent
        data.borrows.flatMap { it.payments }.filter { it.cash && it.date in start..end }.forEach { s += it.amount }  // you paid back
        return Triple(w, s, r)
    }

    fun walletBalance(): Double = cashTotals().let { (w, s, r) -> (data.settings.cashBaseline ?: 0.0) + w + r - s }

    fun cashWallet(start: String, end: String): CashWallet {
        val (pw, ps) = cashTotals(start, end)
        val (w30, s30) = cashTotals(Day.add(Day.today, -30), Day.today)
        return CashWallet(r2(walletBalance()), r2(pw), r2(ps), r2(max(0.0, w30 - s30)), data.settings.cashBaseline != null)
    }

    /** You counted your cash: the wallet matches it from now on. */
    fun setCashOnHand(amount: Double) {
        val (w, s, r) = cashTotals()
        data.settings.cashBaseline = r2(amount - (w + r - s))
    }

    // ---- Budgets and months ----

    fun budgets(): Map<String, Double> = Categorize.defaultBudgets + data.budgets
    fun saveBudgets(b: Map<String, Double>) {
        b.forEach { (k, v) -> if (k in Categorize.ids && k != "income") data.budgets[k] = max(0.0, v) }
        commit()
    }
    fun spendBudgetTotal(b: Map<String, Double>) = b.filterKeys { Categorize.isSpending(it) }.values.sum()
    fun weeklyAllowance(b: Map<String, Double>) = spendBudgetTotal(b) * 12 / 52

    class MonthSplit(val bills: Double, val everyday: Double, val billBudget: Double, val everydayBudget: Double)

    fun monthSplit(month: String): MonthSplit {
        val (s, e) = Day.monthBounds(month)
        val by = summarize(s, e).byCat
        val b = budgets()
        return MonthSplit(by.filterKeys(Categorize::isBill).values.sum(), by.filterKeys(Categorize::isEveryday).values.sum(),
            b.filterKeys(Categorize::isBill).values.sum(), b.filterKeys(Categorize::isEveryday).values.sum())
    }

    fun state(month: String = Day.thisMonth): AppState {
        val today = Day.today
        val cur = Day.thisMonth
        val (start, end) = Day.monthBounds(month)
        val s = summarize(start, end)
        val b = budgets()
        val dim = Day.day(end)
        val daysLeft = if (month == cur) dim - Day.day(today) + 1 else if (month > cur) dim else 0
        val split = monthSplit(month)
        val spendBudget = spendBudgetTotal(b)
        val withBalance = data.ebAccounts.filter { it.balance != null }.sortedBy { (it.bank ?: "") + (it.name ?: "") }
        return AppState(
            month = month, today = today, summary = s, budgets = b, spendBudget = spendBudget, daysLeft = daysLeft,
            remaining = r2(spendBudget - s.spent), ebConfigured = ebConfigured, accounts = bankAccounts(),
            // Money from the last 10 days of a month is for the next one, so it's never counted twice.
            incomeForMonth = r2(summarize(Day.add(start, -10), Day.add(end, -10)).income),
            owedToYou = owedToYou(), hasData = data.transactions.isNotEmpty(), cash = cashWallet(start, end),
            balanceTotal = if (withBalance.isEmpty()) null else r2(withBalance.sumOf { it.balance!! }),
            balances = withBalance.map { BalanceAccount(it.bank, (it.iban ?: "").takeLast(4), r2(it.balance!!)) },
            billsSpent = r2(split.bills), everydaySpent = r2(split.everyday), billsBudget = r2(split.billBudget), everydayBudget = r2(split.everydayBudget),
        )
    }

    /** Every month from your first transaction to this one. */
    fun monthTotals(): List<MonthTotal> {
        val cur = Day.thisMonth
        var m = minOf(data.transactions.minOfOrNull { it.date }?.take(7) ?: cur, cur)
        val out = mutableListOf<MonthTotal>()
        while (m <= cur) {
            val (s, e) = Day.monthBounds(m)
            val x = summarize(s, e)
            out += MonthTotal(m, r2(x.spent), r2(x.income), r2(x.saved), x.count)
            val next = Day.add(e, 1).take(7)
            if (next <= m) break
            m = next
        }
        return out
    }

    // ---- Bills you split, and money someone owes you ----

    fun splits(): List<BillSplit> = data.splits.map { it.copy(payments = it.payments.toMutableList()) }
        .sortedWith(compareByDescending<BillSplit> { it.date }.thenByDescending { it.createdAt })

    /** What friends owe you, minus what you owe them. Below zero means you owe more. */
    fun owedToYou(): Double = r2(data.splits.sumOf { it.left } - r2(data.borrows.sumOf { leftToPay(it) }))

    fun saveSplit(txId: String, people: Int, owed: Double?, with: String?) {
        val t = allTx().firstOrNull { it.id == txId } ?: throw AppError("That transaction is gone. Pull down to refresh.")
        val total = r2(-t.paid)
        if (total <= 0 || !Categorize.isSpending(t.category)) throw AppError("Only money you spent can be split.")
        if (t.source == "friend") throw AppError("A friend already paid for this one.")
        if (people !in 2..50) throw AppError("Split between 2 and 50 people.")
        val o = r2(owed ?: BillSplit.othersShare(total, people))
        if (o <= 0 || o > total) throw AppError("The others can owe at most €${cents(total)}.")
        val old = data.splits.firstOrNull { it.txId == txId }
        if (old != null) { old.people = people; old.owed = o; old.with = with; old.total = total }
        else data.splits += BillSplit(newId(), txId, t.merchant, t.category, t.date, total, people, o, with, createdAt = Day.nowStamp())
        commit()
    }

    private fun checkDate(date: String) {
        if (Day.date(date) == null || date > Day.today) throw AppError("Choose a date that isn't in the future.")
    }

    fun addOwed(who: String, amount: Double, note: String?, date: String, cash: Boolean) {
        val name = who.trim()
        val v = r2(amount)
        if (name.isEmpty()) throw AppError("Enter who owes you.")
        if (v <= 0 || v > 20000) throw AppError("Enter how much they owe you.")
        checkDate(date)
        data.splits += BillSplit(newId(), "owed:" + newId(), name, "friends", date, v, 1, v, name, createdAt = Day.nowStamp(), note = note, lentCash = cash)
        commit()
    }

    private fun split(id: String) = data.splits.firstOrNull { it.id == id } ?: throw AppError("That split is gone.")

    fun settleSplit(id: String, amount: Double, cash: Boolean) {
        val s = split(id)
        val v = r2(amount)
        if (v <= 0 || v > s.left) throw AppError("Enter an amount up to €${cents(s.left)}.")
        s.payments += SplitPayment(Day.today, v, cash)
        commit()
    }

    /** Change what's still owed. What you let go becomes part of your own share. */
    fun setOwed(id: String, left: Double) {
        val s = split(id)
        val owed = r2(left + s.paidBack)
        if (s.manual && left >= 0 && owed <= 20000) { s.owed = owed; s.total = max(s.total, owed); commit(); return }
        if (left < 0 || owed > s.total) throw AppError("They can owe at most €${cents(r2(s.total - s.paidBack))}.")
        s.owed = owed
        commit()
    }

    fun undoSettle(id: String) {
        val s = split(id)
        val last = s.payments.removeLastOrNull2() ?: return
        last.offset?.let { b -> data.borrows.firstOrNull { it.txId == b }?.payments?.removeAll { it.offset == id } }
        commit()
    }

    fun removeSplit(id: String) { dropSplit(id); commit() }

    private fun dropSplit(id: String) {
        data.splits.removeAll { it.id == id }
        data.borrows.forEach { b -> b.payments.removeAll { it.offset == id } }
    }

    /** The bank gives a payment a new ID once it's booked: move its split over to the booked one. */
    fun relinkSplits() {
        val ids = data.transactions.map { it.id }.toSet()
        val taken = data.splits.map { it.txId }.toMutableSet()
        for (s in data.splits) {
            if (s.manual || s.txId in ids) continue
            val from = Day.add(s.date, -7)
            val to = Day.add(s.date, 10)
            val t = data.transactions.filter {
                it.source == "enablebanking" && it.amount < 0 && it.id !in taken && it.createdAt >= s.createdAt &&
                    it.date in from..to && abs(-it.amount - s.total) <= max(0.02, s.total * 0.03)
            }.minByOrNull { abs(-it.amount - s.total) } ?: continue
            val even = abs(s.owed - BillSplit.othersShare(s.total, s.people)) < 0.011
            s.txId = t.id; s.merchant = t.merchant; s.date = t.date
            s.category = t.categoryOverride ?: data.merchantRules[t.merchant] ?: t.autoCategory
            s.total = r2(-t.amount)
            if (even && s.payments.isEmpty()) s.owed = BillSplit.othersShare(s.total, s.people)
            s.owed = min(s.owed, s.total)
            taken += t.id
        }
    }

    // ---- What friends buy for you ----

    private fun leftToPay(b: Borrow): Double {
        val t = data.transactions.firstOrNull { it.id == b.txId } ?: return 0.0
        return max(0.0, r2(-t.amount - b.payments.sumOf { it.amount }))
    }

    fun borrows(): List<FriendBuy> {
        val txs = allTx().associateBy { it.id }
        return data.borrows.mapNotNull { b ->
            val t = txs[b.txId] ?: return@mapNotNull null
            FriendBuy(b.txId, t.merchant, t.category, t.date, b.total, b.people, r2(-t.amount), leftToPay(b), b.with)
        }.sortedByDescending { it.date }
    }

    /**
     * A friend paid. Your part counts as your spending; it comes off what they owe you (splitId), and you owe the rest.
     * restore: you'd already taken this amount off that bill by hand, so put it back first and don't count it twice.
     */
    fun addBorrow(store: String, category: String, total: Double, people: Int, date: String, with: String?, splitId: String?, restore: Boolean) {
        val name = store.trim()
        if (name.isEmpty()) throw AppError("Choose the store.")
        if (!Categorize.isSpending(category) || category == "pending") throw AppError("Choose a category.")
        if (total <= 0 || total > 20000 || people !in 1..50) throw AppError("Enter what they paid.")
        checkDate(date)
        val share = r2(total / people)
        if (share <= 0) throw AppError("Your part is less than a cent.")
        val s = splitId?.let { id -> data.splits.firstOrNull { it.id == id } ?: throw AppError("That split bill is gone.") }
        val id = "friend:" + newId()
        add(date, -share, name, "friend", hint = name, txId = id, category = category)
        if (data.transactions.last().merchant != name) data.storePicks[id] = name
        val b = Borrow(id, with, r2(total), people, createdAt = Day.nowStamp())
        if (s != null) {
            if (restore) s.owed = min(s.total, r2(s.owed + share))
            val off = min(share, s.left)
            if (off > 0) {
                s.payments += SplitPayment(Day.today, off, false, id)
                b.payments += SplitPayment(Day.today, off, false, s.id)
            }
        }
        data.borrows += b
        commit()
    }

    fun payBack(id: String, amount: Double, cash: Boolean) {
        val b = data.borrows.firstOrNull { it.txId == id } ?: throw AppError("That's already gone.")
        val left = leftToPay(b)
        val v = r2(amount)
        if (v <= 0 || v > left) throw AppError("Enter an amount up to €${cents(left)}.")
        b.payments += SplitPayment(Day.today, v, cash)
        commit()
    }

    fun removeBorrow(id: String) { dropBorrow(id); commit() }

    private fun dropBorrow(id: String) {
        if (data.borrows.none { it.txId == id }) return
        data.borrows.removeAll { it.txId == id }
        data.transactions.removeAll { it.id == id }
        data.storePicks.remove(id)
        data.splits.forEach { s -> s.payments.removeAll { it.offset == id } }
    }
}

// List.removeLast() from newer JDKs crashes on older Androids, so use our own.
internal fun <T> MutableList<T>.removeLastOrNull2(): T? = if (isEmpty()) null else removeAt(size - 1)
