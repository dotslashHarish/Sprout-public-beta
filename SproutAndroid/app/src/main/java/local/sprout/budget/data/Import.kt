package local.sprout.budget.data

import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import java.nio.ByteBuffer
import java.nio.charset.Charset
import java.nio.charset.CodingErrorAction
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.time.format.ResolverStyle
import java.util.Base64
import java.util.Locale
import kotlin.math.abs

/** CSV import for German bank exports and Wise's transaction history. Port of CSVImport.swift. */
object CsvImport {
    class Row(val date: String, val amount: Double, val raw: String, val payee: String?, val id: String? = null, val fallback: String? = null)

    private val dateCols = listOf("^buchungstag$", "^buchung$", "^buchungsdatum$", "^datum$", "^date$", "booking date", "^wertstellung", "^valuta", "date")
    private val payeeCols = listOf("beg[üu]nstigter|zahlungspflichtiger|auftraggeber|empf[äa]nger|^payee$|^partner name$|^name$|counterparty|merchant")
    private val textCols = listOf("verwendungszweck", "payment reference", "^beschreibung$|^description$", "details|memo", "^buchungstext$", "^vorgang|^umsatzart")
    private val amountCols = listOf("""^betrag|^amount|^umsatz|betrag \(eur\)|amount \(eur\)""")
    private val debitCols = listOf("^soll|^debit|^ausgang|^lastschrift")
    private val creditCols = listOf("^haben|^credit|^eingang|^gutschrift")
    private val wiseCat = mapOf("groceries" to "groceries", "shopping" to "shopping", "personal care" to "drugstore", "eating out" to "dining",
        "transport" to "transport", "bills" to "other", "cash" to "cashout", "money added" to "income", "general" to "other", "expenses" to "other")

    private fun decode(d: ByteArray): String = try {
        Charsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT).decode(ByteBuffer.wrap(d)).toString().removePrefix("\uFEFF")
    } catch (e: java.nio.charset.CharacterCodingException) { String(d, Charset.forName("windows-1252")) }

    /** Quoted fields, doubled quotes, newlines inside quotes. */
    fun parse(text: String, delimiter: Char): List<List<String>> {
        val rows = mutableListOf<List<String>>()
        var row = mutableListOf<String>()
        val field = StringBuilder()
        var quoted = false
        var i = 0
        while (i < text.length) {
            val c = text[i]
            when {
                quoted && c == '"' && text.getOrNull(i + 1) == '"' -> { field.append('"'); i++ }
                quoted && c == '"' -> quoted = false
                quoted -> field.append(c)
                c == '"' -> quoted = true
                c == delimiter -> { row += field.toString(); field.clear() }
                c == '\n' -> { row += field.toString(); field.clear(); rows += row; row = mutableListOf() }
                c != '\r' -> field.append(c)
            }
            i++
        }
        if (field.isNotEmpty() || row.isNotEmpty()) { row += field.toString(); rows += row }
        return rows.filter { r -> r.any { it.isNotBlank() } }
    }

    private fun find(header: List<String>, patterns: List<String>, vararg skip: Int): Int {
        for (p in patterns) {
            val re = Regex(p)
            header.forEachIndexed { i, h -> if (i !in skip && re.containsMatchIn(h)) return i }
        }
        return -1
    }

    private val formats = listOf("dd.MM.uuuu", "dd.MM.uu", "uuuu-MM-dd", "dd/MM/uuuu", "MM/dd/uuuu", "dd-MM-uuuu")
        .map { DateTimeFormatter.ofPattern(it, Locale.US).withResolverStyle(ResolverStyle.STRICT) }

    fun parseDate(s: String): String? {
        val t = s.trim()
        return formats.firstNotNullOfOrNull { f -> runCatching { LocalDate.parse(t, f).toString() }.getOrNull() } ?: Day.date(t)?.toString()
    }

    /** "-1.234,56" → -1234.56 ; "1,234.56" → 1234.56 ; "12,50 €" → 12.5 */
    fun parseAmount(text: String): Double? {
        var s = text.replace("€", "").replace("EUR", "").replace(" ", "").replace(" ", "").trim()
        if (s.isEmpty()) return null
        val neg = s.startsWith("-") || s.endsWith("-") || (s.startsWith("(") && s.endsWith(")"))
        s = s.trim('-', '+', '(', ')')
        s = if (',' in s && '.' in s) { if (s.lastIndexOf(',') > s.lastIndexOf('.')) s.replace(".", "").replace(',', '.') else s.replace(",", "") } else s.replace(',', '.')
        return s.toDoubleOrNull()?.let { if (neg) -it else it }
    }

    private fun readWise(rows: List<List<String>>): List<Row> {
        val h = rows[0].map { it.trim().lowercase() }
        val need = listOf("status", "created on", "target name", "category", "source currency", "target currency", "source amount (after fees)",
            "target amount (after fees)", "source fee amount", "id", "reference", "direction")
        if (!h.containsAll(need)) throw AppError("This Wise export is missing some columns.")
        val out = mutableListOf<Row>()
        for (r in rows.drop(1)) {
            fun v(n: String) = r[h.indexOf(n)].trim()
            if (r.size < h.size || v("status").uppercase() != "COMPLETED") continue
            val d = v("created on").take(10)
            val name = v("target name")
            val cat = wiseCat[v("category").lowercase()] ?: "other"
            val id = "wise:" + v("id")
            val src = if (v("source currency") == "EUR") parseAmount(v("source amount (after fees)")) ?: 0.0 else null
            val tgt = if (v("target currency") == "EUR") parseAmount(v("target amount (after fees)")) ?: 0.0 else null
            if (v("direction").uppercase() == "IN") {
                if (tgt != null && tgt != 0.0) out += Row(d, r2(tgt), "Money added to Wise", null, id, "income")
                continue
            }
            val amt = src ?: tgt ?: 0.0
            if (amt == 0.0) continue
            out += if (cat == "cashout") Row(d, -r2(amt), "Cash withdrawal $name", null, id, "cashout")
            else Row(d, -r2(amt), listOf(name, v("reference")).filter { it.isNotEmpty() }.joinToString(" "), name, id, cat)
            val fee = parseAmount(v("source fee amount")) ?: 0.0
            if (fee != 0.0 && src != null) out += Row(d, -r2(fee), "Wise fee", null, "$id:fee", "other")
        }
        if (out.isEmpty()) throw AppError("No completed transactions in this Wise export.")
        return out
    }

    fun read(data: ByteArray): List<Row> {
        val text = decode(data)
        val first = parse(text.take(4000), ',').firstOrNull().orEmpty().map { it.trim().lowercase() }
        if (first.containsAll(listOf("direction", "target name", "status"))) return readWise(parse(text, ','))
        val sample = text.lineSequence().take(40).joinToString("\n")
        val semi = sample.count { it == ';' }
        val comma = sample.count { it == ',' }
        val rows = parse(text, if (semi > comma) ';' else if (sample.count { it == '\t' } > comma) '\t' else ',')
        val headerRe = Regex("buchung|datum|date|valuta", RegexOption.IGNORE_CASE)
        val hi = rows.take(40).indexOfFirst { r -> r.size >= 3 && r.any { headerRe.containsMatchIn(it) } }
        if (hi < 0) throw AppError("Couldn't find a header row with a date column. Is this a transactions export?")
        val header = rows[hi].map { it.trim().lowercase() }
        val di = find(header, dateCols)
        val pi = find(header, payeeCols, di)
        val ti = find(header, textCols, di, pi)
        val ai = find(header, amountCols, di)
        val dbi = find(header, debitCols, di)
        val cri = find(header, creditCols, di)
        if (di < 0 || (pi < 0 && ti < 0) || (ai < 0 && dbi < 0 && cri < 0)) throw AppError("Found a header row but couldn't match the date, payee and amount columns.")
        val out = mutableListOf<Row>()
        for (r in rows.drop(hi + 1)) {
            if (r.size <= maxOf(di, pi, maxOf(ti, ai))) continue
            val d = parseDate(r[di]) ?: continue
            val amt = if (ai >= 0) parseAmount(r[ai]) ?: 0.0
            else abs(r.getOrNull(cri)?.let(::parseAmount) ?: 0.0) - abs(r.getOrNull(dbi)?.let(::parseAmount) ?: 0.0)
            if (amt == 0.0) continue
            val payee = if (pi >= 0) r[pi].trim() else ""
            val purpose = if (ti >= 0) r[ti].trim() else ""
            out += Row(d, r2(amt), "$payee $purpose".trim().replace(Regex("""\s+"""), " ").ifEmpty { "Transaction" }, payee.ifEmpty { null })
        }
        if (out.isEmpty()) throw AppError("No transactions found below the header row.")
        return out
    }
}

/** Imports a CSV file; returns (new, already there). Past ATM withdrawals don't change the cash you counted. */
fun Engine.importCsv(file: ByteArray): Pair<Int, Int> {
    val rows = CsvImport.read(file)
    val wallet = if (data.settings.cashBaseline != null) walletBalance() else null
    val added = rows.count { add(it.date, it.amount, it.raw, "csv", it.payee?.takeIf(Categorize::looksLikeStore), it.id, fallback = it.fallback) }
    if (added > 0 && wallet != null) setCashOnHand(wallet)
    commit()
    return added to rows.size - added
}

/** Everything on this phone as one file. The bank key is never part of it. */
fun Engine.exportBackup(): String = Json(sproutJson) { prettyPrint = true }.encodeToString(data)

/** Opens a Sprout backup (from Android or iPhone), or the transfer file made on the Mac. Replaces what's on the phone. */
fun Engine.importFile(bytes: ByteArray): ImportResult {
    val t = runCatching { sproutJson.parseToJsonElement(bytes.decodeToString().removePrefix("\uFEFF")) as JsonObject }
        .getOrElse { throw AppError("That isn't a Sprout backup or transfer file.") }
    if (t.str("format") == "sprout-transfer-1") return importTransfer(t)
    if (t["transactions"] !is JsonArray || t["settings"] !is JsonObject) throw AppError("That isn't a Sprout backup or transfer file.")
    val d = runCatching { sproutJson.decodeFromJsonElement(LocalData.serializer(), t) }.getOrElse { throw AppError("That backup looks damaged.") }
    d.settings.ebPending = null
    // The key isn't in backups: keep this phone's own bank access.
    if (secrets.get(EB.KEY) != null) d.settings.ebAppId = data.settings.ebAppId
    replaceAll(d)
    return ImportResult(d.transactions.size, ebConfigured)
}

private fun Engine.importTransfer(t: JsonObject): ImportResult {
    val d = LocalData()
    for (r in t.list("transactions")) {
        val raw = r.str("raw_name") ?: ""
        d.transactions += StoredTx(
            id = r.str("id") ?: continue, date = Day.purchase(raw, r.str("date") ?: continue), amount = r.num("amount") ?: continue,
            currency = r.str("currency") ?: "EUR", rawName = raw, merchant = r.str("merchant") ?: "", autoCategory = r.str("auto_category") ?: "other",
            categoryOverride = r.str("category_override"), source = r.str("source") ?: "manual", accountId = r.str("account_id"),
            pending = (r.num("pending") ?: 0.0) != 0.0, dedupeKey = r.str("dedupe_key") ?: "", createdAt = r.str("created_at") ?: "",
        )
    }
    t.obj("merchant_rules")?.let { o -> o.keys.forEach { k -> o.str(k)?.let { d.merchantRules[k] = it } } }
    t.obj("budgets")?.let { o -> o.keys.forEach { k -> o.num(k)?.let { d.budgets[k] = it } } }
    for (g in t.list("goals")) d.goals += StoredGoal(g.str("id") ?: continue, g.str("name") ?: continue, g.num("target") ?: 0.0, g.num("saved") ?: 0.0, g.str("due"))
    t.obj("settings")?.let { s ->
        d.settings.cashBaseline = s.num("cash_baseline")
        d.settings.dticketPrice = s.num("dticket_price") ?: 63.0
        d.settings.hasSemesterticket = s.str("has_semesterticket").let { it == "true" || it == "1" }
        d.settings.expectedIncome = s.num("expected_income") ?: 0.0
        d.settings.lastAutoRun = s.str("last_auto_run")
    }
    for (a in t.list("eb_accounts")) d.ebAccounts += EBAccount(
        uid = a.str("uid") ?: continue, sessionId = a.str("session_id") ?: continue, bank = a.str("bank"), name = a.str("name"), iban = a.str("iban"),
        currency = a.str("currency"), validUntil = a.str("valid_until"), lastSync = a.str("last_sync"), syncedUntil = a.str("synced_until"),
        balance = a.num("balance"), balanceType = a.str("balance_type"), balanceAt = a.str("balance_at"),
    )
    t.obj("plans")?.let { plans ->
        plans.keys.forEach { week ->
            d.plans[week] = plans.list(week).mapNotNull { c ->
                ChallengeDef(c.str("id") ?: return@mapNotNull null, c.str("key") ?: return@mapNotNull null, c.str("type") ?: "max", c.num("target") ?: 0.0,
                    c.str("unit") ?: "eur", c.num("last") ?: 0.0, c.str("title") ?: "", c.str("detail") ?: "")
            }
        }
    }
    val eb = t.obj("enablebanking")
    val appId = eb?.str("app_id")
    val key = eb?.str("key_pkcs1_der_b64")?.let { runCatching { Base64.getDecoder().decode(it) }.getOrNull() }
    if (appId != null && key != null) {
        val der = PemKey.wrapPkcs1(key)
        PemKey.load(der)
        d.settings.ebAppId = appId
        secrets.set(EB.KEY, Base64.getEncoder().encodeToString(der))
    } else if (secrets.get(EB.KEY) != null) d.settings.ebAppId = data.settings.ebAppId
    tokenCache = null
    // Health insurance used to share a category with pharmacies and gyms.
    d.transactions.filter { it.merchant == "Health insurance" }.forEach {
        it.autoCategory = "insurance"
        if (it.categoryOverride == "health") it.categoryOverride = null
    }
    if (d.merchantRules["Health insurance"] == "health") d.merchantRules.remove("Health insurance")
    val h = d.budgets["health"]
    if (h != null && h >= 100 && d.budgets["insurance"] == null) {
        d.budgets["insurance"] = minOf(h, 150.0)
        d.budgets["health"] = r2(h - minOf(h, 150.0))
    }
    d.settings.insuranceMoved = true
    replaceAll(d)
    return ImportResult(d.transactions.size, ebConfigured)
}
