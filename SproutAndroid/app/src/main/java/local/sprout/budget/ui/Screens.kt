package local.sprout.budget.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Backspace
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import local.sprout.budget.data.*
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** Everything that opens on top of the tabs. */
sealed interface Screen {
    data object Settings : Screen
    data object Guide : Screen
    data object Banks : Screen
    data class BankLogin(val url: String, val onCallback: (String) -> Unit) : Screen
    data object Friends : Screen
    data object AddTx : Screen
    data class TxDetail(val id: String) : Screen
    data class Filtered(val title: String, val month: String, val category: String, val store: String?) : Screen
    data object Reports : Screen
    data class ReportDetail(val start: String) : Screen
    data class Stores(val onPick: (StoreName) -> Unit) : Screen
    data class SplitEdit(val txId: String) : Screen
    data class Settle(val id: String) : Screen
    data class FriendPaid(val fromSplit: String? = null, val amount: Double? = null) : Screen
    data class PayBack(val id: String) : Screen
    data object Owed : Screen
    data object QuickCash : Screen
    data object CashIn : Screen
    data object CashCount : Screen
    data class Recap(val month: String) : Screen
}

@Composable
fun Show(s: Screen) {
    val m = LocalModel.current
    val close = { m.close(s) }
    when (s) {
        Screen.Settings -> SettingsScreen(close)
        Screen.Guide -> GuideScreen(close)
        Screen.Banks -> BanksScreen(close)
        is Screen.BankLogin -> BankLoginScreen(s, close)
        Screen.Friends -> FriendsScreen(close)
        Screen.AddTx -> AddTxScreen(close)
        is Screen.TxDetail -> TxDetailScreen(s.id, close)
        is Screen.Filtered -> FilteredScreen(s, close)
        Screen.Reports -> ReportsScreen(close)
        is Screen.ReportDetail -> ReportScreen(s.start, close)
        is Screen.Stores -> StoresScreen(s, close)
        is Screen.SplitEdit -> SplitScreen(s.txId, close)
        is Screen.Settle -> SettleScreen(s.id, close)
        is Screen.FriendPaid -> FriendPaidScreen(s, close)
        is Screen.PayBack -> PayBackScreen(s.id, close)
        Screen.Owed -> OwedScreen(close)
        Screen.QuickCash -> QuickCashScreen(close)
        Screen.CashIn -> CashInScreen(close)
        Screen.CashCount -> CashCountScreen(close)
        is Screen.Recap -> RecapScreen(s.month, close)
    }
}

/** Saves from a form: closes it when it worked, otherwise shows why not. */
@Composable
private fun rememberSubmit(close: () -> Unit): Submit {
    val m = LocalModel.current
    val scope = rememberCoroutineScope()
    val s = remember { Submit() }
    s.run = { done, after, work ->
        if (!s.busy) scope.launch {
            s.busy = true
            s.error = m.attempt(done, work)
            s.busy = false
            if (s.error == null) { close(); after() }
        }
    }
    return s
}
private class Submit {
    var busy by mutableStateOf(false)
    var error by mutableStateOf<String?>(null)
    lateinit var run: (String, () -> Unit, suspend Engine.() -> Unit) -> Unit
    operator fun invoke(done: String, after: () -> Unit = {}, work: suspend Engine.() -> Unit) = run(done, after, work)
}

// ---- Transactions ----

@Composable
private fun AddTxScreen(close: () -> Unit) {
    val submit = rememberSubmit(close)
    var desc by remember { mutableStateOf("") }
    var amount by remember { mutableStateOf("") }
    var date by remember { mutableStateOf(Day.today) }
    var paid by remember { mutableStateOf("cash") }
    var type by remember { mutableStateOf("out") }
    var cat by remember { mutableStateOf("") }
    val v = parseEuro(amount) ?: 0.0
    Page("Add transaction", close, action = {
        SaveAction("Add", v > 0 && !submit.busy) { submit("Added ${desc.ifBlank { "transaction" }}") { addManual(desc, v, date, type == "in", paid == "cash", cat.ifEmpty { null }) } }
    }) {
        item { Group(error = submit.error) { TextRow(desc, { desc = it }, "Store or description"); AmountRow("Amount", amount) { amount = it }; DateRow(date) { date = it } } }
        item {
            Group {
                PickRow("Paid with", listOf("cash" to "Cash", "card" to "Card / other"), paid) { paid = it }
                PickRow("Type", listOf("out" to "Money out", "in" to "Money in"), type) { type = it }
                PickRow("Category", listOf("" to "Auto (from the store)") + allChoices, cat) { cat = it }
            }
        }
    }
}

@Composable
private fun TxDetailScreen(id: String, close: () -> Unit) {
    val m = LocalModel.current
    val t = rememberData(id) { listOf(allTx().firstOrNull { it.id == id }) }?.let { it[0] ?: run { LaunchedEffect(Unit) { close() }; return } } ?: return Page("Transaction", close) {}
    var cat by remember { mutableStateOf(t.category) }
    var whole by remember { mutableStateOf(false) }
    var deleting by remember { mutableStateOf(false) }
    val submit = rememberSubmit(close)
    val spending = Categorize.isSpending(t.category)
    Page("Transaction", close, action = {
        SaveAction("Save", (cat != t.category || whole) && cat != "pending" && !submit.busy) {
            submit(if (whole) "Every purchase at ${t.merchant} now counts as ${Categorize.label(cat)}" else "Category changed") { if (whole) setStoreRule(t.merchant, cat) else setCategory(t.id, cat) }
        }
    }) {
        item {
            Group(error = submit.error) {
                RowItem(t.merchant, Money.format(t.amount), Modifier.padding(16.dp), { StoreMark(t.merchant, t.category, 44.dp, t.rawName) })
                FormRow("Store", t.merchant, chevron = true, onClick = { m.open(Screen.Stores { s -> m.act("Store changed to ${s.name}") { pickStore(t.id, s.name) } }) })
                FormRow("Date", Dates.long(t.date))
                Small(t.rawName, Modifier.padding(horizontal = 16.dp, vertical = 8.dp), lines = 3)
            }
        }
        if (t.people != null) item { Group { FormRow("Split by ${t.people} people", icon = Icons.Default.Group, chevron = true, onClick = { m.open(Screen.Friends) }) } }
        else if (t.amount < 0 && t.source != "friend" && spending) item { Group { FormRow("Split this bill", icon = Icons.Default.Group, chevron = true, onClick = { m.open(Screen.SplitEdit(t.id)) }) } }
        item {
            if (t.category == "pending") Group(footer = "Your bank hasn't booked this payment yet, and often doesn't say which store it was. Choose the store above if you like. Once it's booked, it moves to the right category.") {
                FormRow("Pending", icon = Icons.Default.Schedule, color = pal.amber)
            } else Group(footer = if (whole) "Past and future purchases at ${t.merchant} use this category." else "Only this transaction changes.") {
                PickRow("Category", allChoices, cat) { cat = it }
                ToggleRow("Every purchase at ${t.merchant}", whole) { whole = it }
            }
        }
        item {
            Group("See all transactions") {
                FormRow(t.merchant, icon = Icons.Default.Storefront, chevron = true, onClick = { m.open(Screen.Filtered(t.merchant, t.month, t.category, t.merchant)) })
                FormRow(Categorize.label(t.category), icon = pal.style(t.category).second, chevron = true, onClick = { m.open(Screen.Filtered(Categorize.label(t.category), t.month, t.category, null)) })
            }
        }
        if (t.source == "cash" || t.source == "manual") item { Group { FormRow("Delete", icon = Icons.Default.Delete, color = pal.red, onClick = { deleting = true }) } }
    }
    if (deleting) Confirm("Delete this transaction?", "${t.merchant}, ${Money.format(t.amount)}. This can't be undone.", "Delete", { deleting = false }) { submit("Deleted") { deleteTx(t.id) } }
}

@Composable
private fun FilteredScreen(f: Screen.Filtered, close: () -> Unit) {
    var all by remember { mutableStateOf("month") }
    val spendingOnly = Categorize.isSpending(f.category)
    val items = rememberData(all) {
        (if (all == "all") allTx() else monthTx(f.month)).filter {
            (if (f.store != null) it.merchant == f.store else it.category == f.category) && (!spendingOnly || Categorize.isSpending(it.category))
        }
    }
    Page(f.title, close) {
        val list = items ?: return@Page
        val total = abs(list.sumOf { it.amount })
        item {
            SCard(padding = 16.dp) {
                Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
                    if (f.store != null) StoreMark(f.store, f.category, 52.dp) else CategoryIcon(f.category, 52.dp)
                    Column {
                        RollingMoney(total, 30.sp)
                        Small("${list.size} transaction${if (list.size == 1) "" else "s"}" + if (list.size > 1) " · about ${Money.format(total / list.size)} each" else "")
                    }
                }
            }
        }
        item { Segmented(listOf("month" to Dates.month(f.month), "all" to "All time"), all) { all = it } }
        if (list.isEmpty()) item { T("No transactions here.", Modifier.fillMaxWidth().padding(20.dp), color = pal.second, align = TextAlign.Center) }
        dayList(list)
    }
}

@Composable
private fun StoresScreen(s: Screen.Stores, close: () -> Unit) {
    val stores = rememberData { storeNames() } ?: emptyList()
    var search by remember { mutableStateOf("") }
    val q = search.trim()
    val shown = stores.filter { q.isEmpty() || it.name.contains(q, true) }
    fun pick(x: StoreName) { close(); s.onPick(x) }
    Page("Store", close) {
        item { SearchField(search, { search = it }, "Search or type a store") }
        if (q.isNotEmpty() && stores.none { it.name.equals(q, true) }) item { Group { FormRow("Use “$q”", icon = Icons.Default.AddCircle, onClick = { pick(StoreName(q, "", false)) }) } }
        listOf("Your stores" to true, "Other stores" to false).forEach { (title, yours) ->
            val list = shown.filter { it.yours == yours }
            if (list.isNotEmpty()) item(key = title) {
                Group(title) { list.forEach { x -> RowItem(x.name, Categorize.label(x.category), Modifier.press { pick(x) }.padding(horizontal = 16.dp, vertical = 8.dp), { StoreMark(x.name, x.category, 32.dp) }) } }
            }
        }
    }
}

// ---- Weekly reports ----

@Composable
private fun ReportsScreen(close: () -> Unit) {
    val m = LocalModel.current
    val weeks = rememberData { listReports() } ?: emptyList()
    Page("Weekly reports", close) {
        item { Group { FormRow("This week so far", icon = Icons.Default.CalendarMonth, chevron = true, onClick = { m.open(Screen.ReportDetail(Day.week(Day.today).first)) }) } }
        item {
            Group("Past weeks") {
                if (weeks.isEmpty()) FormRow("Reports appear after your first full week.", color = pal.second)
                weeks.forEach { w -> FormRow("${Dates.short(w.start)} – ${Dates.short(w.end)}", Money.format(w.spent, true), chevron = true, onClick = { m.open(Screen.ReportDetail(w.start)) }) }
            }
        }
    }
}

@Composable
private fun ReportScreen(start: String, close: () -> Unit) {
    val r = rememberData { buildWeek(start) }
    Page(if (r?.complete == false) "This week" else "Week of ${Dates.short(start)}", close) {
        if (r == null) return@Page
        item {
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                val change = if (r.prevSpent > 0) "%+d%%".format(((r.spent - r.prevSpent) / r.prevSpent * 100).roundToInt()) else "–"
                listOf("Everyday" to Money.format(r.everydaySpent, true), "Bills" to Money.format(r.billsSpent, true), "vs week before" to change).forEach { (l, v) ->
                    Column(Modifier.weight(1f).clip(CardShape).background(pal.card).padding(14.dp)) { Small(l, lines = 1); T(v, size = 17.sp, weight = FontWeight.SemiBold, lines = 1) }
                }
            }
        }
        if (r.challenges.challenges.isNotEmpty()) item { SCard("Challenges", if (r.complete) "${r.challenges.met} of ${r.challenges.challenges.size} met" else null) { Challenges(r.challenges.challenges) } }
        if (r.advice.isNotEmpty()) item { SCard("Advice") { Tips(r.advice) } }
        if (r.stores.isNotEmpty()) item { SCard("Stores") { r.stores.forEach { s -> RowItem(s.merchant, "${s.count}×", icon = { StoreMark(s.merchant, s.category, 30.dp) }) { T(Money.format(s.total)) } } } }
        val cats = r.categories.filter { it.category != "savings" && it.spent > 0 }
        if (cats.isNotEmpty()) item {
            SCard("Categories") {
                cats.forEach { c ->
                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Row { T(c.label, Modifier.weight(1f)); T(Money.format(c.spent, true)) }
                        Meter(c.spent / cats[0].spent, pal.style(c.category).first)
                    }
                }
            }
        }
        r.biggest?.let { b -> item { T("Biggest purchase: ${b.merchant}, ${Money.format(b.amount)} on ${Dates.short(b.date)}.") } }
    }
}

// ---- Friends ----

@Composable private fun Settled() = Icon(Icons.Default.CheckCircle, "Settled", tint = pal.accent)

@Composable
private fun SplitRow(s: BillSplit, modifier: Modifier = Modifier) = RowItem(s.merchant,
    if (s.manual) listOfNotNull(s.note, Dates.short(s.date)).joinToString(" · ") else listOfNotNull(s.with, "${Money.format(s.total)} between ${s.people}", Dates.short(s.date)).joinToString(" · "),
    modifier.padding(horizontal = 16.dp, vertical = 10.dp), { if (s.manual) TintIcon(Icons.Default.Person, pal.accent, 36.dp) else StoreMark(s.merchant, s.category) }) {
    if (s.left > 0) T(Money.format(s.left), weight = FontWeight.SemiBold) else Settled()
}

@Composable
private fun BuyRow(b: FriendBuy, modifier: Modifier = Modifier) = RowItem(b.merchant, "${b.with ?: "A friend"} paid · ${Dates.short(b.date)}", modifier.padding(horizontal = 16.dp, vertical = 10.dp),
    { StoreMark(b.merchant, b.category) }) { if (b.left > 0) T(Money.format(b.left), weight = FontWeight.SemiBold, color = pal.orange) else Settled() }

@Composable
private fun FriendsScreen(close: () -> Unit) {
    val m = LocalModel.current
    val splits = rememberData { splits() } ?: emptyList()
    val buys = rememberData { borrows() } ?: emptyList()
    val recent = rememberData {
        val done = data.splits.map { it.txId }.toSet()
        listTx(Day.monthBounds(Day.lastMonth()).first, Day.today).filter { it.amount < 0 && it.source != "friend" && Categorize.isSpending(it.category) && it.id !in done }.take(12)
    } ?: emptyList()
    val total = m.state?.owedToYou ?: 0.0
    Page("Friends", close) {
        item {
            Group(footer = "Only your own part counts as your spending.") {
                Column(Modifier.padding(16.dp)) {
                    T(if (total < 0) "You owe" else "Owed to you", color = pal.second, weight = FontWeight.Medium)
                    RollingMoney(abs(total), 38.sp, color = if (total > 0) pal.accent else if (total < 0) pal.orange else pal.text)
                }
                FormRow("Someone owes me", icon = Icons.Default.AddCircle, onClick = { m.open(Screen.Owed) })
                FormRow("A friend paid for me", icon = Icons.Default.CardGiftcard, onClick = { m.open(Screen.FriendPaid()) })
            }
        }
        val owe = buys.filter { it.left > 0 }
        if (owe.isNotEmpty()) item { Group("You owe") { owe.forEach { b -> BuyRow(b, Modifier.press { m.open(Screen.PayBack(b.id)) }) } } }
        val open = splits.filter { it.left > 0 }
        if (open.isNotEmpty()) item { Group("To settle") { open.forEach { s -> SplitRow(s, Modifier.press { m.open(Screen.Settle(s.id)) }) } } }
        item {
            Group("Split a recent payment") {
                if (recent.isEmpty()) FormRow("No recent payments to split.", color = pal.second)
                recent.forEach { t ->
                    RowItem(t.merchant, Dates.short(t.date), Modifier.press { m.open(Screen.SplitEdit(t.id)) }.padding(horizontal = 16.dp, vertical = 8.dp), { StoreMark(t.merchant, t.category, 32.dp, t.rawName) }) { T(Money.format(-t.amount)) }
                }
            }
        }
        val done = splits.filter { it.left <= 0 }
        val paid = buys.filter { it.left <= 0 }
        if (done.size + paid.size > 0) item {
            Group("Settled") {
                paid.forEach { b -> BuyRow(b, Modifier.press { m.open(Screen.PayBack(b.id)) }) }
                done.forEach { s -> SplitRow(s, Modifier.press { m.open(Screen.Settle(s.id)) }) }
            }
        }
    }
}

@Composable
private fun SplitScreen(txId: String, close: () -> Unit) {
    val t = rememberData { allTx().firstOrNull { it.id == txId } } ?: return Page("Split bill", close) {}
    val total = -t.paid
    var people by remember { mutableIntStateOf(2) }
    var owed by remember { mutableStateOf(cents(BillSplit.othersShare(total, 2))) }
    var with by remember { mutableStateOf("") }
    val submit = rememberSubmit(close)
    val v = parseEuro(owed) ?: 0.0
    val ok = v > 0 && v <= total + 0.001
    Page("Split bill", close, action = { SaveAction("Split", ok && !submit.busy) { submit("You're owed ${Money.format(v)} for ${t.merchant}") { saveSplit(txId, people, v, with.trim().ifEmpty { null }) } } }) {
        item {
            Group(footer = "Count yourself too.") {
                FormRow(t.merchant, Money.format(total))
                StepRow("$people people", people, 2..50) { people = it; owed = cents(BillSplit.othersShare(total, it)) }
                FormRow("Split evenly, each pays", Money.format(total / people))
            }
        }
        item {
            Group(error = submit.error, footer = if (ok) "Change the amount if it wasn't an even split." else "Enter an amount up to ${Money.format(total)}.") {
                AmountRow("Others owe you", owed) { owed = it }
                FormRow("Your part", Money.format(max(0.0, total - v)))
                TextRow(with, { with = it }, "Who with? (optional)")
            }
        }
    }
}

@Composable
private fun SettleScreen(id: String, close: () -> Unit) {
    val m = LocalModel.current
    val s = rememberData { splits().firstOrNull { it.id == id } } ?: return Page("Settle up", close) {}
    var amount by remember { mutableStateOf(cents(s.left)) }
    var left by remember { mutableStateOf(cents(s.left)) }
    var cash by remember { mutableStateOf(false) }
    var removing by remember { mutableStateOf(false) }
    val submit = rememberSubmit(close)
    val v = parseEuro(amount) ?: 0.0
    val l = parseEuro(left)
    val takenOff = if (s.manual) 0.0 else r2(BillSplit.othersShare(s.total, s.people) - s.owed)
    Page("Settle up", close) {
        item { Group(error = submit.error) { SplitRow(s); FormRow("Paid back", "${Money.format(s.paidBack)} of ${Money.format(s.owed)}") } }
        if (takenOff >= 0.01) item {
            Group(footer = "You took ${Money.format(takenOff)} off this bill. Add the store and category, so it counts as what it was.") {
                FormRow("They bought me something for ${Money.format(takenOff)}", icon = Icons.Default.CardGiftcard, onClick = { close(); m.open(Screen.FriendPaid(s.id, takenOff)) })
            }
        }
        if (s.left > 0) item {
            Group("Settle up", if (cash) "Adds the cash to your wallet." else "When the transfer arrives, set its category to Friends so it doesn't count as income.") {
                AmountRow("Amount", amount) { amount = it }
                val each = min(s.left, r2(s.owed / max(s.people - 1, 1)))
                if (s.people > 2 && each < s.left) FormRow("One person paid: ${Money.format(each)}", color = pal.accent, onClick = { amount = cents(each) })
                ToggleRow("Paid in cash", cash) { cash = it }
                InkButton("Settle ${Money.format(v)}", Modifier.fillMaxWidth().padding(16.dp, 8.dp), v > 0 && v <= s.left + 0.001 && !submit.busy) {
                    submit("${Money.format(v)} paid back", { if (v >= s.left - 0.005) m.celebrations++ }) { settleSplit(id, v, cash) }
                }
            }
        }
        item {
            Group("Change what you're owed", if (s.manual) null else "Whatever they don't owe counts as your own spending.") {
                AmountRow("Still owed", left) { left = it }
                val can = l != null && l != s.left && !submit.busy
                FormRow("Save new amount", color = pal.accent, enabled = can, onClick = { submit("Now owed ${Money.format(l!!)}") { setOwed(id, l) } })
            }
        }
        item {
            Group {
                if (s.paidBack > 0) FormRow("Undo last payment", color = pal.accent, onClick = { submit("Payment undone") { undoSettle(id) } })
                FormRow(if (s.manual) "Remove" else "Remove split", color = pal.red, onClick = { removing = true })
            }
        }
    }
    if (removing) Confirm(if (s.manual) "Remove this?" else "Remove this split?", if (s.manual) "${s.merchant} no longer owes you this money." else "The full ${Money.format(s.total)} counts as your spending again.",
        "Remove", { removing = false }) { submit("Removed") { removeSplit(id) } }
}

@Composable
private fun FriendPaidScreen(f: Screen.FriendPaid, close: () -> Unit) {
    val m = LocalModel.current
    val splits = rememberData { splits() } ?: return Page("A friend paid", close) {}
    val from = splits.firstOrNull { it.id == f.fromSplit }
    val open = if (from == null) splits.filter { it.left > 0 } else emptyList()
    var store by remember { mutableStateOf("") }
    var cat by remember { mutableStateOf("groceries") }
    var paid by remember { mutableStateOf(f.amount?.let(::cents) ?: "") }
    var people by remember { mutableIntStateOf(1) }
    var with by remember { mutableStateOf(from?.with ?: "") }
    var date by remember { mutableStateOf(Day.today) }
    var off by remember { mutableStateOf(from?.id ?: open.firstOrNull()?.id ?: "") }
    val submit = rememberSubmit(close)
    val total = parseEuro(paid) ?: 0.0
    val part = r2(total / people)
    Page("A friend paid", close, action = {
        SaveAction("Add", store.isNotEmpty() && part > 0 && !submit.busy) {
            submit("${Money.format(part)} at $store added") { addBorrow(store, cat, total, people, date, with.trim().ifEmpty { null }, off.ifEmpty { null }, from != null) }
        }
    }) {
        item {
            Group {
                RowItem(store.ifEmpty { "Choose the store" }, null, Modifier.press { m.open(Screen.Stores { s -> store = s.name; if (Categorize.isSpending(s.category)) cat = s.category }) }.padding(16.dp, 12.dp),
                    { if (store.isEmpty()) TintIcon(Icons.Default.Storefront, pal.accent, 36.dp, false) else StoreMark(store, cat) }, { Chevron() })
                PickRow("Category", spendingChoices, cat) { cat = it }
            }
        }
        item {
            Group(footer = "Your part counts as your spending.") {
                AmountRow("They paid", paid) { paid = it }
                if (from == null) StepRow(if (people == 1) "All for you" else "Split between $people", people, 1..50) { people = it }
                FormRow("Your part", Money.format(part))
            }
        }
        item {
            val s = open.firstOrNull { it.id == off }
            Group(error = submit.error, footer = when {
                from != null -> "You already took ${Money.format(f.amount ?: 0.0)} off the ${from.merchant} bill, so what they owe you stays the same."
                s == null -> "You'll owe them ${Money.format(part)}."
                part <= s.left -> "They'll owe you ${Money.format(s.left - part)} for that bill."
                else -> "That settles the bill, and you'll owe them ${Money.format(part - s.left)}."
            }) {
                TextRow(with, { with = it }, "Who paid? (optional)")
                DateRow(date) { date = it }
                if (open.isNotEmpty()) PickRow("Take it off", open.map { it.id to "${it.with ?: it.merchant}: ${Money.format(it.left)}" } + ("" to "Nothing, I owe them"), off) { off = it }
            }
        }
    }
}

@Composable
private fun PayBackScreen(id: String, close: () -> Unit) {
    val b = rememberData { borrows().firstOrNull { it.id == id } } ?: return Page("A friend paid", close) {}
    var amount by remember { mutableStateOf(cents(b.left)) }
    var cash by remember { mutableStateOf(true) }
    var removing by remember { mutableStateOf(false) }
    val submit = rememberSubmit(close)
    val v = parseEuro(amount) ?: 0.0
    Page("A friend paid", close) {
        item {
            Group(error = submit.error) {
                BuyRow(b)
                FormRow("Category", Categorize.label(b.category))
                FormRow("They paid", Money.format(b.total) + if (b.people > 1) " for ${b.people}" else "")
                FormRow("Your part", Money.format(b.share))
            }
        }
        if (b.left > 0) item {
            Group("Pay back", if (cash) "Takes the cash out of your wallet." else "When the transfer shows up in Transactions, set its category to Friends so it doesn't count as spending twice.") {
                AmountRow("Amount", amount) { amount = it }
                ToggleRow("Paid in cash", cash) { cash = it }
                InkButton("I paid back ${Money.format(v)}", Modifier.fillMaxWidth().padding(16.dp, 8.dp), v > 0 && v <= b.left + 0.001 && !submit.busy) { submit("${Money.format(v)} paid back") { payBack(id, v, cash) } }
            }
        }
        item { Group { FormRow("Remove", color = pal.red, onClick = { removing = true }) } }
    }
    if (removing) Confirm("Remove this purchase?", "It no longer counts as your spending, and anything it took off a bill is owed to you again.", "Remove", { removing = false }) { submit("Removed") { removeBorrow(id) } }
}

@Composable
private fun OwedScreen(close: () -> Unit) {
    var who by remember { mutableStateOf("") }
    var amount by remember { mutableStateOf("") }
    var note by remember { mutableStateOf("") }
    var date by remember { mutableStateOf(Day.today) }
    var cash by remember { mutableStateOf(false) }
    val submit = rememberSubmit(close)
    val v = parseEuro(amount) ?: 0.0
    Page("Someone owes me", close, action = { SaveAction("Add", v > 0 && who.isNotBlank() && !submit.busy) { submit("$who owes you ${Money.format(v)}") { addOwed(who, v, note.trim().ifEmpty { null }, date, cash) } } }) {
        item { Group(error = submit.error) { TextRow(who, { who = it }, "Who owes you?"); AmountRow("Amount", amount) { amount = it }; TextRow(note, { note = it }, "What for? (optional)"); DateRow(date) { date = it } } }
        item {
            Group(footer = if (cash) "Takes the cash out of your wallet. It doesn't count as spending." else "Did you send it from your bank? Set that transfer's category to Friends so it doesn't count as spending.") {
                ToggleRow("I gave it to them in cash", cash) { cash = it }
            }
        }
    }
}

// ---- Cash keypad ----

/** The amount after pressing a key, or null if that key doesn't fit (at most 5 digits and 2 decimals). */
fun nextAmount(a: String, k: String): String? = when {
    k == "⌫" -> if (a.isEmpty()) null else a.dropLast(1)
    k == "." -> if ('.' in a) null else a.ifEmpty { "0" } + "."
    '.' in a -> if (a.length - a.indexOf('.') > 2) null else a + k
    a == "0" -> if (k == "0") null else k
    else -> if (a.length >= 5) null else a + k
}

@Composable
private fun CashPage(title: String, caption: String, amount: String, onAmount: (String) -> Unit, button: String, enabled: Boolean, close: () -> Unit, onDone: () -> Unit, middle: @Composable ColumnScope.() -> Unit) {
    val haptic = LocalHapticFeedback.current
    Page(title, close) {
        item {
            Column(Modifier.fillMaxWidth(), Arrangement.spacedBy(14.dp), Alignment.CenterHorizontally) {
                T(caption, color = pal.second, weight = FontWeight.Medium)
                T("€ " + amount.ifEmpty { "0" }, size = 54.sp, weight = FontWeight.Bold, color = if (amount.isEmpty()) pal.second else pal.text, lines = 1)
                middle()
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    listOf("123", "456", "789", ".0⌫").forEach { row ->
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            row.map { it.toString() }.forEach { k ->
                                Box(Modifier.weight(1f).height(54.dp).clip(RoundedCornerShape(14.dp)).background(pal.raised).press(if (k == "⌫") "Delete" else null) {
                                    nextAmount(amount, k)?.let { haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove); onAmount(it) }
                                }, Alignment.Center) { if (k == "⌫") Icon(Icons.AutoMirrored.Filled.Backspace, "Delete") else T(k, size = 25.sp, weight = FontWeight.Medium) }
                            }
                        }
                    }
                }
                InkButton(button, Modifier.fillMaxWidth(), enabled, onDone)
            }
        }
    }
}

@Composable
private fun NoteField(value: String, onChange: (String) -> Unit, hint: String) =
    Box(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(pal.raised).padding(horizontal = 14.dp)) { Field(value, onChange, hint, Modifier.fillMaxWidth().padding(vertical = 14.dp)) }

@Composable
private fun QuickCashScreen(close: () -> Unit) {
    val m = LocalModel.current
    var amount by remember { mutableStateOf("") }
    var note by remember { mutableStateOf("") }
    var cat by remember { mutableStateOf<String?>(null) }
    val submit = rememberSubmit(close)
    val v = parseEuro(amount) ?: 0.0
    CashPage("Log cash", "Cash spent", amount, { amount = it }, if (v > 0) "Log ${Money.format(v)}" else "Log cash", v > 0 && !submit.busy, close, {
        submit("Logged ${Money.format(v)} cash") { addManual(note, v, Day.today, false, true, cat) }
    }) {
        m.state?.let { Small("In your wallet: ${Money.format(it.cash.balance)}") }
        NoteField(note, { note = it }, "What for? e.g. kebab")
        listOf(listOf("dining" to "Eating out", "groceries" to "Groceries", "fun" to "Going out"), listOf("transport" to "Transport", "shopping" to "Shopping", "other" to "Other")).forEach { row ->
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                row.forEach { (id, label) ->
                    val on = cat == id
                    Column(Modifier.weight(1f).clip(RoundedCornerShape(14.dp)).background(if (on) pal.text else pal.raised).press { cat = if (on) null else id }.padding(vertical = 10.dp), Arrangement.spacedBy(4.dp), Alignment.CenterHorizontally) {
                        Icon(pal.style(id).second, null, Modifier.size(20.dp), tint = if (on) pal.bg else pal.text)
                        T(label, size = 12.sp, color = if (on) pal.bg else pal.text, lines = 1)
                    }
                }
            }
        }
        submit.error?.let { Small(it, color = pal.red) }
    }
}

@Composable
private fun CashInScreen(close: () -> Unit) {
    var amount by remember { mutableStateOf("") }
    var note by remember { mutableStateOf("") }
    val submit = rememberSubmit(close)
    val v = parseEuro(amount) ?: 0.0
    CashPage("Got cash", "Cash received", amount, { amount = it }, if (v > 0) "Add ${Money.format(v)}" else "Add cash", v > 0 && !submit.busy, close, {
        submit("Added ${Money.format(v)} cash") { addManual(note.ifBlank { "Cash received" }, v, Day.today, true, true, null) }
    }) {
        NoteField(note, { note = it }, "From? e.g. friend paid me back")
        Small(submit.error ?: "Goes into your wallet. It doesn't change your spending budget.")
    }
}

@Composable
private fun CashCountScreen(close: () -> Unit) {
    val current = LocalModel.current.state?.cash?.balance ?: 0.0
    var amount by remember { mutableStateOf("") }
    val submit = rememberSubmit(close)
    val v = parseEuro(amount)
    CashPage("Count your cash", "I have", amount, { amount = it }, "Set wallet to ${v?.let { Money.format(it) } ?: "…"}", v != null && !submit.busy, close, {
        submit("Wallet set to ${Money.format(v!!)}") { setCashOnHand(v); commit() }
    }) {
        Small("Sprout thinks you have ${Money.format(current)}. Count your notes and coins and enter the real amount: the wallet matches it from now on.", align = TextAlign.Center)
        val diff = (v ?: current) - current
        if (abs(diff) >= 0.01) Small(if (diff < 0) "${Money.format(-diff)} less than expected. Maybe something wasn't logged?" else "${Money.format(diff)} more than expected.", color = if (diff < 0) pal.amber else pal.accent)
    }
}

// ---- Month recap ----

@Composable
private fun RecapScreen(month: String, close: () -> Unit) {
    val m = LocalModel.current
    val r = rememberData { recap(month) }
    val pager = rememberPagerState { 5 }
    val scope = rememberCoroutineScope()
    LaunchedEffect(pager.currentPage, r) { if (pager.currentPage == 3 && r != null && r.budgeted > 0 && r.over.isEmpty()) m.celebrations++ }
    CompositionLocalProvider(LocalPalette provides remember { Palette(true) }, LocalContentColor provides Color.White) {
        Column(Modifier.fillMaxSize().background(Color.Black).systemBarsPadding()) {
            IconButton(close, Modifier.align(Alignment.End).padding(8.dp)) { Icon(Icons.Default.Close, "Close recap") }
            if (r != null) HorizontalPager(pager, Modifier.weight(1f)) { p ->
                Column(Modifier.fillMaxSize().padding(28.dp), Arrangement.spacedBy(16.dp, Alignment.CenterVertically)) {
                    T(listOf("Your ${Dates.month(month)}", "Where it went", "Your favourite store", "Budgets", "Habits")[p], size = 17.sp, weight = FontWeight.SemiBold, color = pal.accent)
                    when (p) {
                        0 -> {
                            T("You spent", size = 22.sp, weight = FontWeight.SemiBold)
                            RollingMoney(r.spent, 52.sp, true)
                            val d = r.spent - r.prevSpent
                            if (r.prevSpent > 0) T("${Money.format(abs(d), true)} ${if (d > 0) "more" else "less"} than ${Dates.month(r.prevMonth).substringBefore(' ')}", size = 17.sp, weight = FontWeight.SemiBold, color = if (d > 0) Color.White else BrandLight)
                            Row(horizontalArrangement = Arrangement.spacedBy(24.dp)) {
                                listOf("Bills" to r.bills, "Everyday" to r.everyday).forEach { (l, v) -> Column { Small(l); T(Money.format(v, true), size = 20.sp, weight = FontWeight.SemiBold) } }
                            }
                            if (r.income > 0) T("${Money.format(r.income, true)} came in.", color = pal.second)
                        }
                        1 -> {
                            Box(Modifier.fillMaxWidth(), Alignment.Center) { Donut(r.categories.map { Slice(it.id, it.amount, pal.style(it.id).first) }, 190.dp, 26.dp, "Spending by category") }
                            r.categories.forEach { c ->
                                Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                                    Box(Modifier.size(10.dp).clip(CircleShape).background(pal.style(c.id).first)); T(c.label, Modifier.weight(1f)); T(Money.format(c.amount, true))
                                }
                            }
                        }
                        2 -> {
                            r.topStore?.let { s ->
                                Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) { StoreMark(s.merchant, s.category, 56.dp); T(s.merchant, size = 32.sp, weight = FontWeight.Bold, lines = 2) }
                                T("${Money.format(s.total, true)} over ${s.count} visit${if (s.count == 1) "" else "s"}", size = 20.sp)
                            }
                            r.biggest?.let { Small("Biggest purchase"); T("${Money.format(it.amount)} at ${it.merchant}, ${Dates.short(it.date)}", size = 17.sp, weight = FontWeight.SemiBold) }
                            T("You shopped at ${r.stores} different places.", color = pal.second)
                        }
                        3 -> {
                            T("${r.kept} of ${r.budgeted} kept", size = 44.sp, weight = FontWeight.Bold)
                            Meter(r.kept / max(1.0, r.budgeted.toDouble()), BrandLight, 10.dp)
                            if (r.over.isEmpty()) T("Every category stayed within budget. Brilliant.", size = 17.sp, weight = FontWeight.SemiBold)
                            else { Small("Went over"); r.over.take(4).forEach { (l, v) -> Row { T(l, Modifier.weight(1f)); T("+${Money.format(v, true)}") } } }
                        }
                        else -> {
                            T("${r.noSpendDays} no-spend days", size = 40.sp, weight = FontWeight.Bold)
                            T("${r.purchases} purchases on ${r.spendDays} of ${r.days} days.", size = 20.sp)
                            if (r.saved > 0) T("You moved ${Money.format(r.saved, true)} to savings.", size = 17.sp, weight = FontWeight.SemiBold, color = BrandLight)
                        }
                    }
                }
            }
            InkButton(if (pager.currentPage == 4) "Done" else "Next", Modifier.fillMaxWidth().padding(28.dp, 12.dp)) {
                if (pager.currentPage == 4) close() else scope.launch { pager.animateScrollToPage(pager.currentPage + 1) }
            }
        }
    }
}
