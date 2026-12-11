package local.sprout.budget.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Help
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import local.sprout.budget.data.*
import java.time.Duration
import java.time.LocalDateTime
import kotlin.math.abs
import kotlin.math.roundToInt

// The five tabs: Overview, Transactions, Insights, Budget, Cash.

private fun ago(stamp: String): String {
    val min = Duration.between(Day.parseStamp(stamp) ?: return "", LocalDateTime.now()).toMinutes()
    fun n(v: Long, unit: String) = "$v $unit${if (v == 1L) "" else "s"} ago"
    return if (min < 1) "just now" else if (min < 60) n(min, "minute") else if (min < 1440) n(min / 60, "hour") else n(min / 1440, "day")
}

@Composable
fun OverviewTab() {
    val m = LocalModel.current
    val s = m.state
    val plans = rememberData { Day.week(Day.today).first.let { planProgress(it) to planProgress(Day.add(it, -7)) } }
    val advice = rememberData { buildWeek(Day.today).advice.take(3) }
    val latest = rememberData { allTx().take(5) }
    Page("Overview", refresh = true, action = { IconButton({ m.open(Screen.Settings) }) { Icon(Icons.Default.Settings, "Settings") } }) {
        if (s == null) { item { Box(Modifier.fillMaxWidth().height(300.dp), Alignment.Center) { CircularProgressIndicator() } }; return@Page }
        val last = s.accounts.mapNotNull { it.lastSync }.maxOrNull()
        if (last != null) item { Small(if (m.syncing) "Syncing…" else "Bank synced ${ago(last)} · pull down to sync") }
        item { BalanceCard(s) }
        val ended = s.ebConfigured && s.accounts.any { it.expired }
        if (s.accounts.isEmpty() || !s.ebConfigured || ended) item {
            SCard(modifier = Modifier.press { m.open(Screen.Guide) }) {
                RowItem(if (ended) "Connect your bank again" else "Connect your bank", if (ended) "Its access has ended. Your history stays." else "A step-by-step guide, about 10 minutes", icon = { TintIcon(Icons.Default.AccountBalance, pal.accent, 40.dp) }, end = { Chevron() })
            }
        }
        item { QuickStats(s) }
        item { SpendLineCard() }
        item {
            val t = s.owedToYou
            SCard(modifier = Modifier.press { m.open(Screen.Friends) }, padding = 14.dp) {
                RowItem(if (t < 0) "You owe" else "Owed to you", if (t != 0.0) "Tap to settle up or change it" else "Split costs with friends",
                    icon = { TintIcon(Icons.Default.Group, pal.accent, 36.dp) }, end = {
                        T(Money.format(abs(t)), size = 17.sp, weight = FontWeight.SemiBold, color = if (t > 0) pal.accent else if (t < 0) pal.orange else pal.text); Chevron()
                    })
            }
        }
        plans?.let { (now, before) -> item { ChallengesCard(now, before) } }
        item {
            SCard("Latest", padding = 0.dp, modifier = Modifier.padding(0.dp)) {
                if (latest.isNullOrEmpty()) Small("Your payments appear here after a bank sync.", Modifier.padding(18.dp))
                else Column(Modifier.padding(bottom = 8.dp)) { latest.forEach { TxLine(it) } }
            }
        }
        if (!advice.isNullOrEmpty()) item { SCard("Insights") { Tips(advice) } }
    }
}

@Composable
private fun BalanceCard(s: AppState) = SCard {
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        T("Bank balance", color = pal.second, weight = FontWeight.Medium)
        val total = s.balanceTotal
        if (total == null) {
            T("–", size = 44.sp, weight = FontWeight.Bold)
            Small("Connect your bank to see your balance here.")
        } else {
            RollingMoney(total, 44.sp)
            T("With ${Money.format(s.cash.balance)} cash: ${Money.format(total + s.cash.balance)} in total", size = 14.sp, color = pal.second)
            if (s.owedToYou < 0) T("− ${Money.format(-s.owedToYou)} you owe", size = 14.sp, weight = FontWeight.Medium, color = pal.orange)
            if (s.owedToYou > 0) T("+ ${Money.format(s.owedToYou)} owed to you", size = 14.sp, weight = FontWeight.Medium, color = pal.accent)
            if (s.balances.size > 1) s.balances.forEach { Small("${it.bank ?: "Bank"} ··${it.ibanEnd}: ${Money.format(it.amount)}") }
        }
    }
}

@Composable
private fun QuickStats(s: AppState) {
    val income = s.incomeForMonth
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Stat("Left this month", s.remaining, pal.accent, Icons.Default.AccountBalanceWallet, "of ${Money.format(s.spendBudget, true)} budget", s.remaining < 0,
                if (s.spendBudget > 0) s.remaining / s.spendBudget else 0.0)
            Stat("Spent", s.summary.spent, pal.orange, Icons.Default.NorthEast, if (income > 0) "of ${Money.format(income, true)} income" else "${s.daysLeft} days to go", false,
                s.summary.spent / maxOf(1.0, if (income > 0) income else s.spendBudget))
        }
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            val left = s.everydayBudget - s.everydaySpent
            Stat("Everyday left", left, pal.pink, Icons.Default.ShoppingCart, "groceries, food…", left < 0, if (s.everydayBudget > 0) left / s.everydayBudget else 0.0)
            Stat("Bills paid", s.billsSpent, pal.violet, Icons.Default.Home, "of ${Money.format(s.billsBudget, true)}: rent…", false, if (s.billsBudget > 0) s.billsSpent / s.billsBudget else 0.0)
        }
    }
}

@Composable
private fun RowScope.Stat(label: String, v: Double, color: Color, icon: ImageVector, sub: String, bad: Boolean, part: Double) =
    Column(Modifier.weight(1f).clip(CardShape).background(pal.card).padding(16.dp), Arrangement.spacedBy(6.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(icon, null, Modifier.size(16.dp), tint = color)
            T(label, size = 14.sp, color = pal.second, lines = 1)
        }
        RollingMoney(v, 27.sp, true, if (bad) pal.red else pal.text)
        Meter(part, if (bad) pal.red else color)
        Small(sub, lines = 1)
    }

@Composable
private fun ChallengesCard(now: PlanWeek, before: PlanWeek) = SCard("This week's challenges", "${Dates.short(now.start)} – ${Dates.short(now.end)}") {
    if (now.challenges.isEmpty()) Small("Your first challenges appear once Sprout has a week of your transactions.")
    Challenges(now.challenges)
    if (before.challenges.isNotEmpty()) Small("Last week you met ${before.met} of ${before.challenges.size} challenges.")
}

@Composable
fun Challenges(list: List<Challenge>) = list.forEach { c ->
    val f = if (c.target > 0) c.value / c.target else if (c.value > 0) 1.0 else 0.0
    val bad = c.status == "over" || c.status == "missed"
    fun fmt(v: Double) = when (c.unit) { "eur" -> Money.format(v, true); "days" -> "${v.toInt()} day${if (v.toInt() == 1) "" else "s"}"; else -> "${v.toInt()}×" }
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            T(c.title, Modifier.weight(1f), weight = FontWeight.SemiBold)
            Pill(when (c.status) { "met" -> "Done ✓"; "over" -> "Over"; "missed" -> "Missed"; "in_progress" -> "In progress"; else -> "On track" }, bad)
        }
        Meter(f, if (bad) pal.red else if (c.type == "max" && f >= 0.8 && c.status != "met") pal.amber else pal.accent)
        Small("${c.detail} ${fmt(c.value)} of ${fmt(c.target)}${if (c.type == "max") " max" else ""}.")
    }
}

@Composable
fun Tips(tips: List<Tip>) = tips.forEach { t ->
    val (icon, color) = when (t.level) {
        "warn" -> Icons.Default.PriorityHigh to pal.orange
        "good" -> Icons.Default.Check to pal.accent
        "tip" -> Icons.Default.Lightbulb to pal.amber
        else -> Icons.Default.Info to pal.sky
    }
    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        TintIcon(icon, color, 32.dp)
        Column(Modifier.weight(1f), Arrangement.spacedBy(3.dp)) {
            T(t.title, weight = FontWeight.SemiBold)
            Small(t.detail)
            if (t.savingMonth >= 5) Pill("save ~${Money.format(t.savingMonth, true)}/mo")
        }
    }
}

// ---- Transactions ----

@Composable
fun TxLine(t: Tx) {
    val m = LocalModel.current
    Row(Modifier.fillMaxWidth().press { m.open(Screen.TxDetail(t.id)) }.padding(horizontal = 16.dp, vertical = 10.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        StoreMark(t.merchant, t.category, 36.dp, t.rawName)
        Column(Modifier.weight(1f)) {
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                T(t.merchant, Modifier.weight(1f, false), weight = FontWeight.Medium, lines = 1)
                if (t.source == "cash") Pill("cash")
                if (t.source == "friend") Pill("friend paid")
                if (t.pending && t.category != "pending") Pill("pending")
            }
            Small(Categorize.label(t.category) + (t.people?.let { " · your part of ${Money.format(-t.paid)}" } ?: ""), lines = 1)
        }
        T(Money.format(t.amount), color = if (t.amount > 0) pal.accent else pal.text, lines = 1)
    }
}

/** Transactions grouped by day, newest first. */
fun LazyListScope.dayList(items: List<Tx>) = items.groupBy { it.date }.forEach { (day, txs) ->
    item(key = day) {
        Column {
            T(Dates.long(day), Modifier.padding(start = 4.dp, bottom = 6.dp), 13.sp, FontWeight.SemiBold, pal.second)
            Column(Modifier.clip(CardShape).background(pal.card)) {
                txs.forEachIndexed { i, t -> TxLine(t); if (i < txs.size - 1) Line(64.dp) }
            }
        }
    }
}

/** ‹ November 2026 › limited to months you have data for. Opens on the newest month with spending. */
@Composable
private fun rememberMonth(): Pair<List<MonthTotal>, MutableState<String>> {
    val months = rememberData { monthTotals() } ?: emptyList()
    val month = remember { mutableStateOf(Day.thisMonth) }
    var chosen by remember { mutableStateOf(false) }
    LaunchedEffect(months) {
        if (!chosen && months.isNotEmpty()) {
            chosen = months.any { it.spent > 0 }
            if (months.last().spent == 0.0) months.lastOrNull { it.spent > 0 }?.let { month.value = it.month }
        }
    }
    return months to month
}

@Composable
private fun MonthSwitcher(months: List<MonthTotal>, month: MutableState<String>) {
    val i = months.indexOfFirst { it.month == month.value }
    Row(Modifier.fillMaxWidth().clip(CircleShape).background(pal.card).padding(horizontal = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        IconButton({ month.value = months[i - 1].month }, enabled = i > 0) { Icon(Icons.AutoMirrored.Filled.KeyboardArrowLeft, "Previous month") }
        T(Dates.month(month.value), Modifier.weight(1f), 17.sp, FontWeight.SemiBold, align = TextAlign.Center)
        IconButton({ month.value = months[i + 1].month }, enabled = i >= 0 && i < months.size - 1) { Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, "Next month") }
    }
}

@Composable
fun TransactionsTab() {
    val m = LocalModel.current
    val (months, month) = rememberMonth()
    val items = rememberData(month.value) { monthTx(month.value) } ?: emptyList()
    var search by remember { mutableStateOf("") }
    val shown = items.filter { search.isBlank() || it.merchant.contains(search.trim(), true) || it.rawName.contains(search.trim(), true) }
    Page("Transactions", refresh = true, action = { IconButton({ m.open(Screen.AddTx) }) { Icon(Icons.Default.Add, "Add a transaction") } }) {
        item { MonthSwitcher(months, month) }
        item {
            SCard("Spending by month", months.firstOrNull { it.month == month.value }?.let { Money.format(it.spent, true) }) {
                if (months.all { it.spent == 0.0 }) Small("No spending recorded yet.") else MonthBars(months, month.value) { month.value = it }
            }
        }
        item {
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                listOf("Money out" to Money.format(items.filter { it.amount < 0 }.sumOf { -it.amount }), "Money in" to Money.format(items.filter { it.amount > 0 }.sumOf { it.amount }),
                    "Payments" to "${items.size}").forEach { (l, v) ->
                    Column(Modifier.weight(1f).clip(RoundedCornerShape(18.dp)).background(pal.card).padding(12.dp)) { Small(l, lines = 1); T(v, weight = FontWeight.SemiBold, lines = 1) }
                }
            }
        }
        item { SearchField(search, { search = it }, "Search stores") }
        if (shown.isEmpty()) item {
            T(if (search.isBlank()) "No transactions in ${Dates.month(month.value)}." else "Nothing matches “$search”.", Modifier.fillMaxWidth().padding(20.dp), color = pal.second, align = TextAlign.Center)
        }
        dayList(shown)
        item { Small("Tap a transaction to split it, change its category, or see everything from that store.") }
    }
}

@Composable
fun SearchField(value: String, onChange: (String) -> Unit, hint: String) =
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(pal.card).padding(horizontal = 14.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
        Icon(Icons.Default.Search, null, tint = pal.second)
        Field(value, onChange, hint, Modifier.weight(1f).padding(vertical = 14.dp))
        if (value.isNotEmpty()) IconButton({ onChange("") }, Modifier.size(32.dp)) { Icon(Icons.Default.Close, "Clear", tint = pal.second) }
    }

// ---- Insights ----

@Composable
fun InsightsTab() {
    val m = LocalModel.current
    val (months, month) = rememberMonth()
    val s = rememberData(month.value) { state(month.value) }
    val advice = rememberData { buildWeek(Day.today).advice }
    val recurring = rememberData { recurring() }
    Page("Insights", refresh = true) {
        item { MonthSwitcher(months, month) }
        if (s != null) {
            item { key(s.month) { CategoryCard(s) } }
            item { key(s.month) { StoreCard(s) } }
        }
        if (!advice.isNullOrEmpty()) item { SCard("Your insights") { Tips(advice) } }
        if (!recurring.isNullOrEmpty()) item {
            SCard("Regular payments", "${Money.format(recurring.sumOf { it.monthly }, true)}/mo") {
                recurring.forEach { r ->
                    RowItem(r.merchant, Categorize.label(r.category), Modifier.press { m.open(Screen.Filtered(r.merchant, month.value, r.category, r.merchant)) },
                        { StoreMark(r.merchant, r.category, 30.dp) }) { T("${Money.format(r.monthly)}/mo", color = pal.second) }
                }
            }
        }
        if (month.value < Day.thisMonth) item {
            SCard(modifier = Modifier.press { m.open(Screen.Recap(month.value)) }, padding = 16.dp) { RowItem("${Dates.month(month.value)} recap", icon = { Icon(Icons.Default.AutoAwesome, null, tint = pal.accent) }, end = { Chevron() }) }
        }
        item { SCard(modifier = Modifier.press { m.open(Screen.Reports) }, padding = 16.dp) { RowItem("Weekly reports", icon = { Icon(Icons.Default.CalendarMonth, null, tint = pal.accent) }, end = { Chevron() }) } }
    }
}

@Composable
private fun DonutMiddle(amount: Double, label: String) = Column(horizontalAlignment = Alignment.CenterHorizontally) {
    T(Money.format(amount, true), size = 21.sp, weight = FontWeight.Bold); Small(label)
}

@Composable
private fun CategoryCard(s: AppState) {
    val m = LocalModel.current
    val cats = s.summary.byCat.filter { Categorize.isSpending(it.key) && it.value > 0 }.entries.sortedByDescending { it.value }
    val total = cats.sumOf { it.value }
    fun open(id: String) = m.open(Screen.Filtered(Categorize.label(id), s.month, id, null))
    SCard("Spent by category", if (total > 0) Money.format(total, true) else null) {
        if (cats.isEmpty()) { Small("No spending in ${Dates.month(s.month)}."); return@SCard }
        Box(Modifier.fillMaxWidth(), Alignment.Center) {
            Donut(cats.map { Slice(it.key, it.value, pal.style(it.key).first) }, 210.dp, 30.dp, cats.joinToString { "${Categorize.label(it.key)} ${(it.value / total * 100).roundToInt()} percent" }, ::open) { DonutMiddle(total, "spent") }
        }
        Column {
            cats.forEach { (id, v) ->
                Row(Modifier.fillMaxWidth().press { open(id) }.padding(vertical = 8.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
                    CategoryIcon(id, 28.dp)
                    T(Categorize.label(id), Modifier.weight(1f), lines = 1)
                    T(Money.format(v))
                    Small("${(v / total * 100).roundToInt()}%", Modifier.width(34.dp), align = TextAlign.End)
                }
            }
        }
    }
}

@Composable
private fun StoreCard(s: AppState) {
    val m = LocalModel.current
    var showAll by remember { mutableStateOf(false) }
    val all = s.summary.stores.filter { it.total > 0 }
    val shops = all.filter { it.category != "housing" && it.category != "insurance" }       // rent would dwarf the rest of the chart
    val k = pal.slots.size
    val colors = shops.mapIndexed { i, x -> x.merchant to pal.slots[if (i == shops.size - 1 && i > 0 && i % k == 0) 2 else i % k] }.toMap()
    fun open(x: StoreStat) = m.open(Screen.Filtered(x.merchant, s.month, x.category, x.merchant))
    SCard("Spent by store", if (all.isEmpty()) null else "${all.size} store${if (all.size == 1) "" else "s"}") {
        if (all.isEmpty()) { Small("No purchases in ${Dates.month(s.month)}."); return@SCard }
        if (shops.isNotEmpty()) Box(Modifier.fillMaxWidth().height(260.dp), Alignment.Center) {
            val total = shops.sumOf { it.total }
            Donut(shops.map { Slice(it.merchant, it.total, colors.getValue(it.merchant)) }, 186.dp, 28.dp, "Spending by store", { id -> open(shops.first { it.merchant == id }) }) { DonutMiddle(total, "in stores") }
            // Each store's logo sits beside its slice; one that would overlap another is left out.
            val spots = mutableListOf<Pair<StoreStat, Double>>()
            var at = 0.0
            shops.forEach { x ->
                val mid = at + x.total / total / 2
                at += x.total / total
                if (spots.all { val d = abs(it.second - mid); minOf(d, 1 - d) > 0.05 }) spots += x to mid
            }
            spots.forEach { (x, turn) ->
                val a = turn * 2 * Math.PI
                Box(Modifier.offset((kotlin.math.sin(a) * 114).dp, (-kotlin.math.cos(a) * 114).dp)) { StoreMark(x.merchant, x.category, 28.dp) }
            }
        }
        if (shops.size < all.size) Small("The chart leaves out rent and insurance.")
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            (if (showAll) all else all.take(8)).forEach { x ->
                Column(Modifier.press { open(x) }.padding(vertical = 2.dp), Arrangement.spacedBy(6.dp)) {
                    RowItem(x.merchant, "${x.count} purchase${if (x.count == 1) "" else "s"} · ${Categorize.label(x.category)}", icon = { StoreMark(x.merchant, x.category, 30.dp) }) { T(Money.format(x.total)) }
                    Meter(x.total / all[0].total, colors[x.merchant] ?: Color.Gray)
                }
            }
        }
        if (all.size > 8) TextButton({ showAll = !showAll }) { T(if (showAll) "Show top 8" else "Show all ${all.size} stores", color = pal.accent) }
    }
}

// ---- Budget ----

@Composable
fun BudgetTab() {
    val m = LocalModel.current
    val s = m.state
    val focus = LocalFocusManager.current
    val typed = remember { mutableStateMapOf<String, String>() }       // only what you've changed
    val suggestions = rememberData { budgetSuggestions() }
    var saved by remember { mutableStateOf(false) }
    LaunchedEffect(saved) { if (saved) { delay(1600); saved = false } }
    fun plain(v: Double) = if (v == v.toInt().toDouble()) "${v.toInt()}" else cents(v)
    fun value(id: String) = typed[id]?.let { parseEuro(it) ?: 0.0 } ?: s?.budgets?.get(id) ?: 0.0
    Page("Budget", action = {
        if (saved) Icon(Icons.Default.CheckCircle, "Saved", Modifier.padding(12.dp), tint = pal.accent)
        else SaveAction("Save", typed.isNotEmpty()) {
            focus.clearFocus()
            val b = typed.keys.associateWith { value(it) }
            m.act { saveBudgets(b) }
            typed.clear()
            saved = true
        }
    }) {
        if (s == null) return@Page
        val cats = Categorize.choices.filter { Categorize.isSpending(it.id) }
        val total = cats.sumOf { value(it.id) }
        val left = total - s.summary.spent
        item {
            SCard {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f), Arrangement.spacedBy(8.dp)) {
                        T("Left this month", color = pal.second, weight = FontWeight.Medium)
                        RollingMoney(left, 32.sp, color = if (left < 0) pal.red else pal.text)
                        Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                            listOf("Needs" to pal.accent, "Wants" to pal.pink).forEach { (n, c) ->
                                Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) { Box(Modifier.size(9.dp).clip(CircleShape).background(c)); Small(n) }
                            }
                        }
                    }
                    BudgetRings(listOf(Triple("Needs", "needs", pal.accent), Triple("Wants", "wants", pal.pink)).map { (n, g, c) ->
                        val used = s.summary.byCat.filterKeys { Categorize.group(it) == g }.values.sum()
                        val b = cats.filter { it.group == g }.sumOf { value(it.id) }
                        Triple(n, if (b > 0) used / b else if (used > 0) 1.1 else 0.0, c)
                    })
                }
                Small("${Money.format(s.summary.spent, true)} spent of ${Money.format(total, true)} budget in ${Dates.month(s.month)}.")
            }
        }
        listOf("Needs" to "needs", "Wants" to "wants", "Saving" to "save").forEach { (title, group) ->
            val list = Categorize.choices.filter { it.group == group }
            item(key = title) {
                SCard(title, Money.format(list.sumOf { value(it.id) }, true) + "/mo") {
                    list.forEachIndexed { i, c ->
                        val used = s.summary.byCat[c.id] ?: 0.0
                        val b = value(c.id)
                        val over = used > b && group != "save"
                        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                                CategoryIcon(c.id, 32.dp)
                                T(c.label, Modifier.weight(1f), weight = FontWeight.Medium)
                                Row(Modifier.clip(RoundedCornerShape(10.dp)).background(pal.faint).padding(horizontal = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                                    T("€", color = pal.second)
                                    Field(typed[c.id] ?: plain(s.budgets[c.id] ?: 0.0), { typed[c.id] = it }, "0", Modifier.width(66.dp).padding(vertical = 11.dp), number = true, end = true)
                                }
                            }
                            Meter(if (b > 0) used / b else if (used > 0) 1.0 else 0.0, if (over) pal.red else if (used >= b * 0.8 && group != "save") pal.amber else pal.style(c.id).first)
                            Small("${Money.format(used, true)} ${if (group == "save") "saved" else "spent"} · " + if (b <= 0) "no budget set" else if (over) "${Money.format(used - b, true)} over" else if (used > b) "goal reached" else "${Money.format(b - used, true)} left",
                                color = if (over) pal.red else pal.second)
                        }
                        if (i < list.size - 1) Line()
                    }
                    if (group == "save") Small("Saving doesn't count as spending, so it doesn't change what's left this month.")
                }
            }
        }
        if (!suggestions.isNullOrEmpty()) item {
            SCard("Suggestions from your spending") {
                suggestions.forEach { x ->
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) { T("${x.label}: ${Money.format(x.current, true)} → ${Money.format(x.suggested, true)}", weight = FontWeight.Medium); Small(x.reason) }
                        TextButton({ typed[x.category] = plain(x.suggested) }) { T("Use", color = pal.accent, weight = FontWeight.SemiBold) }
                    }
                }
            }
        }
    }
}

// ---- Cash ----

@Composable
fun CashTab() {
    val m = LocalModel.current
    val c = m.state?.cash
    val history = rememberData { monthTx(Day.thisMonth).filter { it.source == "cash" || it.category == "cashout" } }
    var deleting by remember { mutableStateOf<Tx?>(null) }
    Page("Cash") {
        if (c == null) return@Page
        item {
            SCard {
                T(if (c.set) "In your wallet" else "In your wallet · not counted yet", color = pal.second, weight = FontWeight.Medium)
                RollingMoney(c.balance, 44.sp)
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    listOf(Triple("Withdrawn", c.withdrawn, pal.sky to Icons.Default.ArrowCircleDown), Triple("Spent in cash", c.spent, pal.orange to Icons.Default.ShoppingCart)).forEach { (l, v, st) ->
                        Row(Modifier.weight(1f).clip(RoundedCornerShape(14.dp)).background(pal.raised).padding(10.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
                            Icon(st.second, null, tint = st.first)
                            Column { Small(l, lines = 1); T(Money.format(v, true), weight = FontWeight.SemiBold) }
                        }
                    }
                }
                Small("This month · ATM withdrawals add to your wallet, cash you log takes from it.")
            }
        }
        item {
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                listOf(Triple("Spent", Icons.Default.RemoveCircle to pal.orange, Screen.QuickCash), Triple("Got cash", Icons.Default.AddCircle to pal.accent, Screen.CashIn),
                    Triple("Count it", Icons.Default.Calculate to pal.violet, Screen.CashCount)).forEach { (l, st, screen) ->
                    Column(Modifier.weight(1f).clip(RoundedCornerShape(18.dp)).background(pal.card).press { m.open(screen) }.padding(vertical = 16.dp), Arrangement.spacedBy(8.dp), Alignment.CenterHorizontally) {
                        Icon(st.first, null, Modifier.size(28.dp), tint = st.second); T(l, weight = FontWeight.Medium)
                    }
                }
            }
        }
        if (c.unlogged30d >= 5) item {
            Box(Modifier.clip(CardShape).background(pal.amber.copy(alpha = 0.12f)).press { m.open(Screen.QuickCash) }.padding(14.dp)) {
                RowItem("${Money.format(c.unlogged30d, true)} of cash isn't logged yet", "Log what you spent it on so it counts in your budget.", icon = { Icon(Icons.AutoMirrored.Filled.Help, null, tint = pal.amber) }, end = { Chevron() })
            }
        }
        item {
            SCard("Cash this month") {
                if (history.isNullOrEmpty()) Small("Nothing yet. Tap Spent when you pay with cash.")
                history?.forEach { t ->
                    val atm = t.category == "cashout"
                    val plus = t.amount > 0 || (atm && t.source != "cash")
                    val color = if (atm) pal.sky else if (plus) pal.accent else pal.orange
                    RowItem(if (atm) (if (t.amount < 0) "ATM withdrawal" else "Cash deposit") else t.merchant, "${Dates.short(t.date)} · ${if (atm) (if (t.amount < 0) "into your wallet" else "out of your wallet") else Categorize.label(t.category)}",
                        icon = { TintIcon(if (atm) Icons.Default.AccountBalance else if (plus) Icons.Default.Add else Icons.Default.Payments, color) }) {
                        val into = if (atm) t.amount < 0 else t.amount > 0
                        T((if (into) "+" else "−") + Money.format(abs(t.amount)), weight = FontWeight.SemiBold, color = if (into) pal.accent else pal.text)
                        if (t.source == "cash") IconButton({ deleting = t }, Modifier.size(36.dp)) { Icon(Icons.Default.DeleteOutline, "Delete ${t.merchant}", tint = pal.second) }
                    }
                }
            }
        }
    }
    deleting?.let { t -> Confirm("Delete this entry?", "${t.merchant}, ${Money.format(abs(t.amount))}. Your wallet is corrected.", "Delete", { deleting = null }) { m.act("Deleted") { deleteTx(t.id) } } }
}
