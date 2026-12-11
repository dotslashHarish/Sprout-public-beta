package local.sprout.budget

import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.*
import local.sprout.budget.data.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File

class MemorySecrets : Secrets {
    private val m = mutableMapOf<String, String>()
    override fun get(name: String) = m[name]
    override fun set(name: String, value: String?) { if (value == null) m.remove(name) else m[name] = value }
}

/** Writes what this engine works out from a transfer file, to compare with the iPhone app's engine. Skipped unless asked for. */
class ParityTest {
    @OptIn(ExperimentalSerializationApi::class)
    @Test fun report() {
        val dir = System.getenv("SPROUT_PARITY")
        assumeTrue(dir != null)
        val e = Engine(LocalStore(File.createTempFile("sprout", ".json").also { it.delete() }), MemorySecrets())
        e.importFile(File(dir, "transfer.json").readBytes())
        val csv = e.importCsv(File(dir, "bank.csv").readBytes())
        val tx = e.allTx().filter { it.id.startsWith("demo") && it.amount < -5 && Categorize.isSpending(it.category) && !it.pending }.sortedBy { it.id }.take(2)
        e.saveSplit(tx[0].id, 3, null, "Mia")
        val s = e.splits().first { it.txId == tx[0].id }
        e.settleSplit(s.id, 1.0, true)
        e.addBorrow("Lidl", "groceries", 7.0, 2, Day.today, "Mia", s.id, false)
        e.addOwed("Tom", 20.0, "rent", Day.today, true)
        e.pickStore(tx[1].id, "REWE")
        val j = Json { namingStrategy = JsonNamingStrategy.SnakeCase }
        val st = e.state()
        val monday = Day.week(Day.today).first
        val lastMonth = e.recap(Day.lastMonth())
        val out = buildJsonObject {
            put("csv", csv.first)
            put("identify", buildJsonArray { File(dir, "raws.txt").readLines().forEach { l -> Categorize.identify(l, -5.0).let { add("$l|${it.first}|${it.second}") } } })
            put("tx", buildJsonArray { e.allTx().forEach { add("${it.date}|${cents(it.amount)}|${it.merchant}|${it.category}") } })
            put("summary", j.encodeToJsonElement(st.summary))
            put("cash", j.encodeToJsonElement(st.cash))
            put("nums", buildJsonArray { listOf(st.spendBudget, st.remaining, st.incomeForMonth, st.owedToYou, st.billsSpent, st.everydaySpent, st.billsBudget, st.everydayBudget).forEach { add(it) } })
            put("months", j.encodeToJsonElement(e.monthTotals()))
            put("recurring", j.encodeToJsonElement(e.recurring()))
            put("current", j.encodeToJsonElement(e.planProgress(monday)))
            put("last", j.encodeToJsonElement(e.planProgress(Day.add(monday, -7))))
            put("advice", j.encodeToJsonElement(e.buildWeek(Day.today).advice))
            put("lastweek", j.encodeToJsonElement(e.buildWeek(Day.add(monday, -7)).advice))
            put("suggestions", j.encodeToJsonElement(e.budgetSuggestions()))
            put("recap", buildJsonArray { lastMonth.run { listOf(spent, income, saved, bills, everyday, kept.toDouble(), budgeted.toDouble(), purchases.toDouble(), noSpendDays.toDouble(), stores.toDouble()) }.forEach { add(it) } })
        }
        File(dir, "kotlin.json").writeText(j.encodeToString(out))
    }
}
