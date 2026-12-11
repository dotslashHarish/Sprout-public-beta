package local.sprout.budget.data

import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min

// Weekly reports, advice, challenges, alerts and the month recap: plain rules on your own numbers.
// Port of Insights.swift and Alerts.swift.

private fun round5(v: Double, up: Boolean = false) = if (up) ceil(v / 5) * 5 else round0(v / 5) * 5
private fun mean(xs: List<Double>) = if (xs.isEmpty()) 0.0 else xs.sum() / xs.size

fun Engine.kind(t: Tx): String = Categorize.kindOfStore[t.merchant].orEmpty().ifEmpty { Categorize.kindOf(t.rawName, t.amount) }

private class KindStat { var count = 0; var total = 0.0; val stores = sortedSetOf<String>() }

private fun Engine.kindStats(rows: List<Tx>): Map<String, KindStat> {
    val out = mutableMapOf<String, KindStat>()
    for (t in rows) {
        if (t.amount >= 0) continue
        val k = kind(t).ifEmpty { null } ?: continue
        out.getOrPut(k) { KindStat() }.apply { count++; total += -t.amount; stores += t.merchant }
    }
    return out
}

/** Stores you pay roughly the same amount every month (subscriptions, contracts). */
fun Engine.recurring(today: String = Day.today): List<Recurring> {
    val cats = setOf("housing", "phone", "subs", "insurance", "health", "uni", "other")
    return listTx(Day.add(today, -100), today)
        .filter { it.paid < 0 && !it.pending && it.merchant != "Card payment" && (it.category in cats || Categorize.kindOfStore[it.merchant] == "sub") }
        .groupBy { it.merchant }
        .mapNotNull { (store, ts) ->
            if (store.contains("fee", ignoreCase = true)) return@mapNotNull null   // bank fees repeat, but aren't subscriptions
            val months = ts.map { it.month }.toSet().size
            val amts = ts.map { -it.paid }
            val avg = mean(amts)
            val steady = amts.max() - amts.min() <= max(1.0, 0.15 * avg)
            val sub = Categorize.kindOfStore[store] == "sub"
            if ((months >= 2 && steady && ts.size <= months + 1) || (sub && steady)) Recurring(store, r2(avg), ts[0].category, ts.maxOf { it.date }) else null
        }.sortedByDescending { it.monthly }
}

/** Specific, numbers-first tips for one week, plus month-to-date pace. */
fun Engine.advice(start: String, end: String, today: String = Day.today): List<Tip> {
    val b = budgets()
    val kinds = kindStats(listTx(start, end))
    val tips = mutableListOf<Tip>()
    fun add(level: String, title: String, detail: String, saving: Double = 0.0) { tips += Tip(level, title, detail, r2(saving)) }

    val month = today.take(7)
    val split = monthSplit(month)
    val (ms, me) = Day.monthBounds(month)
    val dim = Day.day(me).toDouble()
    val dayN = Day.day(today).toDouble()
    val pace = if (dayN > 0) split.everyday / dayN * dim else split.everyday
    if (split.everydayBudget > 0 && split.everyday > 0) {
        val left = split.everydayBudget - split.everyday
        if (pace > split.everydayBudget * 1.1) {
            val perDay = if (left > 0) left / max(1.0, dim - dayN + 1) else 0.0
            add("warn", "Everyday spending on pace for ${eur(pace)}",
                "${eur(split.everyday)} on everyday things by day ${dayN.toInt()} of ${dim.toInt()}, against ${eur(split.everydayBudget)} for the month. " +
                    if (left > 0) "Keeping to about ${eur(perDay)} a day from here lands you on budget." else "It's ${eur(-left)} over already; bills like rent aren't part of this.")
        } else {
            add("good", "Everyday spending on track",
                "${eur(split.everyday)} of ${eur(split.everydayBudget)} used, with ${(dim - dayN).toInt()} days to go. Rent and other bills are counted separately.")
        }
    }
    kinds["delivery"]?.takeIf { it.count >= 2 }?.let { d ->
        add("tip", "Delivery ${d.count}× for ${eur(d.total)}",
            "From ${d.stores.joinToString(", ")}. Cooking even half of those at home would save about ${eur(d.total / 2 * 52 / 12)} a month. Batch-cooking on Sunday makes the weeknight version easy.",
            d.total / 2 * 52 / 12)
    }
    kinds["coffee"]?.takeIf { it.count >= 4 }?.let { c ->
        val avg = c.total / c.count
        add("tip", "Coffee out ${c.count}× (${eur(c.total)})",
            "Averaging ${eur(avg)} a cup. Bringing a thermos three days a week saves about ${eur(avg * 3 * 52 / 12)} a month, and coffee at the university cafeteria is usually far cheaper.",
            avg * 3 * 52 / 12)
    }
    val fullT = kinds["grocery_full"]?.total ?: 0.0
    val discT = kinds["grocery_discount"]?.total ?: 0.0
    if (fullT > 25 && fullT > 0.6 * (fullT + discT)) {
        val est = fullT * 0.15 * 52 / 12
        add("tip", "${eur(fullT)} at ${kinds["grocery_full"]!!.stores.joinToString(", ")}",
            "Most of your groceries came from full-range supermarkets. Buying staples (pasta, rice, dairy, frozen veg) at Aldi, Lidl, Penny or Netto and keeping REWE/EDEKA for the extras could save roughly ${eur(est)} a month (rough estimate).", est)
    }
    kinds["kiosk"]?.takeIf { it.count >= 3 }?.let { k ->
        add("tip", "Late-night shops ${k.count}× (${eur(k.total)})",
            "Late-night shop prices add up fast. Keeping drinks and snacks at home from the supermarket usually costs half as much.", k.total * 0.5 * 52 / 12)
    }
    kinds["grocery_delivery"]?.takeIf { it.count >= 2 }?.let { g ->
        add("tip", "Grocery delivery ${g.count}× (${eur(g.total)})",
            "Delivery apps charge fees and higher prices. One planned supermarket trip a week avoids both.", g.total * 0.25 * 52 / 12)
    }
    val taxi = (kinds["taxi"]?.total ?: 0.0) + (kinds["scooter"]?.total ?: 0.0)
    if (taxi > 15) add("tip", "${eur(taxi)} on Uber, Bolt and e-scooters",
        "Short rides are convenient but pricey. A used bike often pays for itself within a couple of months.", taxi * 0.5 * 52 / 12)

    val k30 = kindStats(listTx(Day.add(today, -30), today))
    val singles = k30["single_ticket"]?.total ?: 0.0
    val price = data.settings.dticketPrice
    if (singles > price && k30["dticket"] == null) {
        add("tip", "A monthly ticket would be cheaper",
            "You spent ${eur(singles)} on single tickets in 30 days. A Germany Ticket costs about ${eur(price)} a month for all local transport." +
                if (!data.settings.hasSemesterticket) " First check whether your semester ticket already covers it, or offers an upgrade." else "", singles - price)
    }
    val unlogged = cashWallet(start, end).unlogged30d
    if (unlogged >= 20) add("info", "${eur(unlogged)} of cash not logged yet",
        "You withdrew more cash in the last 30 days than you've logged spending. Add your cash purchases (kebabs, late-night shops, flea markets…) with the quick-add on the Overview so they count toward your budget.")

    // Month-to-date pace for 'wants' categories.
    val frac = dayN / dim
    for ((cat, spent) in summarize(ms, minOf(me, today)).byCat.entries.sortedByDescending { it.value }) {
        val bc = b[cat] ?: 0.0
        if (Categorize.group(cat) != "wants" || bc <= 0) continue
        val p = if (frac > 0) spent / frac else spent
        if (spent > bc * 0.5 && p > bc * 1.15) {
            val left = bc - spent
            add("warn", "${Categorize.label(cat)} on pace for ${eur(p)}",
                "${eur(spent)} spent by day ${dayN.toInt()} of ${dim.toInt()}, against a ${eur(bc)} monthly budget. " +
                    if (left > 1) "Keeping it to ${eur(left / max(1.0, dim - dayN) * 7)} a week from here gets you back on track."
                    else "It's already ${eur(-left)} over. Pausing it until the 1st stops it growing, or raise the budget if it was unrealistic.")
        }
    }
    val subs = recurring(today).filter { it.category == "subs" || it.category == "phone" }
    val subsTotal = subs.sumOf { it.monthly }
    if (subsTotal >= 25) add("info", "${eur(subsTotal)} a month in subscriptions and contracts",
        "${subs.joinToString(", ") { it.merchant }}. Cancel anything you haven't used this month, and check for student prices (Spotify, Apple Music, Amazon Prime and many phone plans have them).")
    data.goals.firstOrNull { it.saved < it.target }?.let { g ->
        if (split.everydayBudget > 0 && pace < split.everydayBudget * 0.9) {
            val spare = split.everydayBudget - pace
            add("good", "About ${eur(spare)} spare this month for “${g.name}”",
                "At this pace your everyday spending ends the month under budget. Moving it now gets you to ${eur(g.saved + spare)} of ${eur(g.target)}.")
        }
    }
    val order = listOf("warn", "tip", "good", "info")
    return tips.sortedWith(compareBy<Tip> { order.indexOf(it.level) }.thenByDescending { it.savingMonth })
}

fun Engine.buildWeek(day: String, today: String = Day.today): Report {
    val (start, end) = Day.week(day)
    val s = summarize(start, end)
    val biggest = listTx(start, end).filter { it.amount < 0 && it.category != "savings" }.minByOrNull { it.amount }
    return Report(
        week = Day.isoWeek(start), start = start, end = end, complete = end < today, spent = r2(s.spent),
        prevSpent = r2(summarize(Day.add(start, -7), Day.add(start, -1)).spent),
        everydaySpent = r2(s.byCat.filterKeys(Categorize::isEveryday).values.sum()),
        billsSpent = r2(s.byCat.filterKeys(Categorize::isBill).values.sum()),
        categories = s.byCat.entries.sortedByDescending { it.value }.map { ReportCategory(it.key, Categorize.label(it.key), r2(it.value)) },
        stores = s.stores.take(8), biggest = biggest?.let { Biggest(it.merchant, -it.amount, it.date) },
        advice = advice(start, end, if (end < today) minOf(today, Day.add(end, 1)) else today),
        challenges = planProgress(start, today),
    )
}

/** Finished weeks, newest first (since your first transaction, up to half a year). */
fun Engine.listReports(today: String = Day.today): List<ReportSummary> {
    val first = data.transactions.minOfOrNull { it.date } ?: return emptyList()
    val monday = Day.week(today).first
    var wk = maxOf(Day.week(first).first, Day.add(monday, -7 * 26))
    val out = mutableListOf<ReportSummary>()
    while (wk < monday) {
        val end = Day.add(wk, 6)
        out += ReportSummary(Day.isoWeek(wk), wk, end, r2(summarize(wk, end).spent))
        wk = Day.add(wk, 7)
    }
    return out.reversed()
}

/** Compare each budget with what you've really spent over the last 12 weeks and propose a better number. */
fun Engine.budgetSuggestions(today: String = Day.today): List<BudgetSuggestion> {
    val first = data.transactions.minOfOrNull { it.date } ?: return emptyList()
    val start = maxOf(first, Day.add(today, -84))
    val days = Day.between(start, today) + 1.0
    if (days < 28) return emptyList()
    val b = budgets()
    val usual = mutableMapOf<String, Double>()
    for (t in listTx(start, today)) {
        if (!Categorize.isSpending(t.category)) continue
        if (-t.amount <= max(300.0, 4 * (b[t.category] ?: 0.0))) usual[t.category] = (usual[t.category] ?: 0.0) - t.amount   // one-offs don't count
    }
    val out = mutableListOf<BudgetSuggestion>()
    var freed = 0.0
    for (c in Categorize.categories) {
        if (!Categorize.isSpending(c.id)) continue
        val budget = b[c.id] ?: continue
        val avg = max(0.0, usual[c.id] ?: 0.0) * 30.44 / days
        if (budget > 0 && avg > 0 && days >= 56 && avg < budget * 0.75 && budget - avg >= 10) {
            val new = max(5.0, round5(avg * 1.1, up = true))
            if (new < budget) {
                freed += budget - new
                out += BudgetSuggestion(c.id, c.label, budget, new, r2(avg),
                    "You've averaged ${eur(avg)} a month. Trimming the budget to ${eur(new)} frees ${eur(budget - new)} for savings.")
            }
        } else if (avg > budget * 1.15 && avg - budget >= 10) {
            val new = round5((avg + budget) / 2, up = true)
            out += BudgetSuggestion(c.id, c.label, budget, new, r2(avg),
                "You've averaged ${eur(avg)} a month, well over ${eur(budget)}. ${eur(new)} is a realistic next step; lower it again once you hit it.")
        }
    }
    if (freed >= 10) {
        val cur = b["savings"] ?: 0.0
        out += BudgetSuggestion("savings", Categorize.label("savings"), cur, round5(cur + freed),
            r2((summarize(start, today).byCat["savings"] ?: 0.0) * 30.44 / days), "Send the ${eur(freed)} freed up above straight to savings each month.")
    }
    return out
}

// ---- Weekly challenges: three concrete habits, picked from last week ----

fun Engine.metric(key: String, start: String, end: String): Double {
    val out = listTx(start, end).filter { it.amount < 0 }
    fun sum(f: (Tx) -> Boolean) = r2(out.filter(f).sumOf { -it.amount })
    return when (key) {
        "delivery", "coffee", "kiosk" -> out.count { kind(it) == key }.toDouble()
        "rides" -> sum { kind(it) == "taxi" || kind(it) == "scooter" }
        "spent" -> summarize(start, end).spent
        "everyday" -> sum { Categorize.isEveryday(it.category) }
        "saved" -> sum { it.category == "savings" }
        "cashlog" -> out.count { it.source == "cash" }.toDouble()
        "nospend" -> {
            val noBills = setOf("housing", "phone", "insurance", "health", "subs")
            val spendDays = out.filter { Categorize.isSpending(it.category) && it.category !in noBills }.map { it.date }.toSet()
            val n = Day.between(start, minOf(end, Day.today))
            if (n < 0) 0.0 else (0..n).count { Day.add(start, it) !in spendDays }.toDouble()
        }
        else -> if (key.startsWith("cat:")) sum { it.category == key.drop(4) } else 0.0
    }
}

private fun Engine.pickChallenges(weekStart: String): List<ChallengeDef> {
    val ps = Day.add(weekStart, -7)
    val pe = Day.add(weekStart, -1)
    val b = budgets()
    val c = mutableListOf<ChallengeDef>()
    fun cand(key: String, type: String, target: Double, unit: String, last: Double, title: String, detail: String) {
        if (c.size < 3) c += ChallengeDef("$key-${c.size}", key, type, target, unit, r2(last), title, detail)
    }
    val everydayWeek = b.filterKeys(Categorize::isEveryday).values.sum() * 12 / 52
    val everyday = metric("everyday", ps, pe)
    if (everydayWeek > 0 && everyday > everydayWeek * 1.15) cand("everyday", "max", round0(everydayWeek), "eur", everyday,
        "Keep everyday spending under ${eur(round0(everydayWeek))}", "Last week: ${eur(everyday)} on groceries, eating out, shopping and the like (bills not included).")
    val d = metric("delivery", ps, pe)
    if (d >= 2) {
        val t = (d / 2).toInt()
        cand("delivery", "max", t.toDouble(), "count", d, if (t > 0) "Order delivery at most $t time${if (t != 1) "s" else ""}" else "No delivery orders this week",
            "Last week: ${d.toInt()} orders. Cook a big batch on Sunday so there's always something ready.")
    }
    val diningWb = (b["dining"] ?: 0.0) * 12 / 52
    val dining = metric("cat:dining", ps, pe)
    if (dining > diningWb * 1.2 && diningWb > 0) cand("cat:dining", "max", round0(diningWb), "eur", dining,
        "Spend under ${eur(round0(diningWb))} eating out", "Last week: ${eur(dining)}. Pack lunch two days, or eat at the university cafeteria.")
    val co = metric("coffee", ps, pe)
    if (co >= 4) cand("coffee", "max", co - 2, "count", co, "Buy coffee out at most ${(co - 2).toInt()} times",
        "Last week: ${co.toInt()} coffees. Bring a thermos on your longest uni days.")
    val k = metric("kiosk", ps, pe)
    if (k >= 3) cand("kiosk", "max", 1.0, "count", k, "Late-night shop at most once", "Last week: ${k.toInt()} visits. Stock drinks and snacks from the supermarket instead.")
    val r = metric("rides", ps, pe)
    if (r > 15) cand("rides", "max", round0(r / 2), "eur", r, "Keep rides and scooters under ${eur(round0(r / 2))}",
        "Last week: ${eur(r)}. Walk or take the bus for trips under 2 km.")
    if (cashWallet(ps, pe).unlogged30d >= 20) cand("cashlog", "min", 3.0, "count", metric("cashlog", ps, pe), "Log every cash purchase (at least 3)",
        "Some of your withdrawn cash isn't tracked yet. Use “Log cash” on the Overview right after paying.")
    val goal = data.goals.filter { it.saved < it.target }.minByOrNull { it.due ?: "9999" }
    val save = max(10.0, round5(weeklyAllowance(b) * 0.1))
    cand("saved", "min", save, "eur", metric("saved", ps, pe), "Move ${eur(save)} to savings" + (goal?.let { " for “${it.name}”" } ?: ""),
        "Transfer it early in the week, before it gets spent. Small, regular amounts add up fastest.")
    cand("nospend", "min", 2.0, "days", metric("nospend", ps, pe), "Have 2 no-spend days",
        "Days where you buy nothing beyond your bills. Plan them for days you're home or on campus all day.")
    return c
}

/** A week's challenges, fixed on first look so targets don't move during the week. */
fun Engine.planProgress(weekStart: String, today: String = Day.today): PlanWeek {
    val (start, end) = Day.week(weekStart)
    val wk = Day.isoWeek(start)
    val plan = data.plans[wk] ?: if (today in start..end && data.transactions.any { it.date < start }) {
        pickChallenges(start).also { data.plans[wk] = it; commit() }
    } else emptyList()
    val done = end < today
    return PlanWeek(wk, start, end, done, plan.map { ch ->
        val v = metric(ch.key, start, end)
        val status = if (ch.type == "max") { if (v > ch.target) (if (done) "missed" else "over") else (if (done) "met" else "on_track") }
        else if (v >= ch.target) "met" else if (done) "missed" else "in_progress"
        Challenge(ch.id, ch.key, ch.type, ch.target, ch.unit, ch.last, ch.title, ch.detail, r2(v), status)
    })
}

// ---- Alerts and the month recap ----

/** New purchases since the last sync, and budgets that just passed 80% or 100%. Each alert is handed out once. */
fun Engine.takeAlerts(newPurchases: Boolean, budgetWarnings: Boolean): List<Alert> {
    val out = mutableListOf<Alert>()
    val st = data.settings
    val ids = st.unalertedTx.orEmpty().toSet()
    st.unalertedTx = null
    val seen = st.alertedKeys.orEmpty().toMutableList()
    if (newPurchases && ids.isNotEmpty()) {
        fun key(t: Tx) = "${t.date}|${cents(t.amount)}|${t.merchant}"
        val fresh = allTx().filter { it.id in ids && it.amount < 0 && it.date >= Day.add(Day.today, -3) && key(it) !in seen }
        seen += fresh.map(::key)
        if (fresh.size > 3) out += Alert("batch-${Day.nowStamp()}", "${fresh.size} new purchases · ${eur(fresh.sumOf { -it.amount })}",
            "At ${fresh.map { it.merchant }.toSortedSet().take(3).joinToString(", ")} and more.")
        else fresh.forEach { out += Alert("tx-${it.id}", "${eur(-it.amount)} at ${it.merchant}", Categorize.label(it.category) + if (it.pending) " · pending" else "") }
    }
    st.alertedKeys = seen.takeLast(400)
    if (budgetWarnings) {
        val month = Day.thisMonth
        val (s, e) = Day.monthBounds(month)
        val by = summarize(s, e).byCat
        val b = budgets()
        val sent = st.budgetAlerts.orEmpty().toMutableSet()
        for (c in Categorize.categories) {
            val limit = b[c.id] ?: 0.0
            val used = by[c.id] ?: 0.0
            if (!Categorize.isSpending(c.id) || limit <= 0) continue
            val level = if (used >= limit) 100 else if (used >= limit * 0.8) 80 else continue
            if (!sent.add("$month:${c.id}:$level")) continue
            if (level == 100) sent += "$month:${c.id}:80"   // dropping back under 100% later isn't news
            out += if (level == 100) Alert("budget-$month:${c.id}:100", "${c.label} budget used up", "${eur(used)} of ${eur(limit)} this month, ${eur(used - limit)} over.")
            else Alert("budget-$month:${c.id}:80", "${c.label}: 80% of budget used", "${eur(used)} of ${eur(limit)} this month, ${eur(limit - used)} left.")
        }
        st.budgetAlerts = sent.filter { it.startsWith(month) }.sorted()
    }
    commit()
    return out
}

fun Engine.recap(month: String): Recap {
    val (s, e) = Day.monthBounds(month)
    val summ = summarize(s, e)
    val prevMonth = Day.lastMonth(month)
    val prev = Day.monthBounds(prevMonth).let { summarize(it.first, it.second) }
    val b = budgets()
    val budgeted = Categorize.categories.filter { Categorize.isSpending(it.id) && (b[it.id] ?: 0.0) > 0 }
    val over = budgeted.filter { (summ.byCat[it.id] ?: 0.0) > b.getValue(it.id) }
    val rows = listTx(s, e).filter { it.amount < 0 && Categorize.isSpending(it.category) }
    val days = rows.map { it.date }.toSet().size
    val split = monthSplit(month)
    return Recap(
        month, r2(summ.spent), r2(summ.income), r2(summ.saved), prevMonth, r2(prev.spent), r2(split.bills), r2(split.everyday),
        budgeted.size - over.size, budgeted.size, over.map { it.label to r2(summ.byCat.getValue(it.id) - b.getValue(it.id)) },
        summ.byCat.filter { Categorize.isSpending(it.key) && it.value > 0 }.entries.sortedByDescending { it.value }.take(5)
            .map { RecapCat(it.key, Categorize.label(it.key), it.value) },
        rows.size, days, max(0, Day.day(e) - days), Day.day(e), summ.stores.size, summ.stores.firstOrNull(),
        rows.minByOrNull { it.amount }?.let { Biggest(it.merchant, r2(-it.amount), it.date) },
    )
}
