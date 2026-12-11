package local.sprout.budget.data

data class Category(val id: String, val label: String, val group: String)

/** Turns messy German bank text into a store name and a category. Port of Categorize.swift. */
object Categorize {
    val categories = listOf(
        Category("housing", "Rent & utilities", "needs"),
        Category("groceries", "Groceries", "needs"),
        Category("drugstore", "Drugstore", "needs"),
        Category("transport", "Transport", "needs"),
        Category("uni", "Uni & books", "needs"),
        Category("insurance", "Insurance", "needs"),
        Category("health", "Health & pharmacy", "needs"),
        Category("phone", "Phone & internet", "needs"),
        Category("dining", "Eating out & delivery", "wants"),
        Category("fun", "Going out & fun", "wants"),
        Category("shopping", "Shopping", "wants"),
        Category("subs", "Subscriptions", "wants"),
        Category("other", "Other", "wants"),
        Category("pending", "Pending", "wants"),            // set by Sprout until the bank books it
        Category("savings", "Savings & investing", "save"),
        Category("cashout", "Cash to or from wallet", "transfer"),
        Category("friends", "Friends (paying back)", "transfer"),
        Category("income", "Income", "income"),
    )
    /** Categories you can choose or budget for. */
    val choices = categories.filter { it.id != "pending" }
    val ids = choices.map { it.id }.toSet()
    private val byId = categories.associateBy { it.id }
    fun label(id: String) = byId[id]?.label ?: id.replaceFirstChar { it.uppercase() }
    fun group(id: String) = byId[id]?.group ?: ""
    fun isSpending(id: String) = group(id) == "needs" || group(id) == "wants"

    /** Paid once a month, so judged against the month and never per week. */
    private val bills = setOf("housing", "phone", "insurance", "health", "subs", "uni")
    fun isBill(id: String) = id in bills
    fun isEveryday(id: String) = isSpending(id) && id !in bills

    val defaultBudgets = mapOf(
        "housing" to 450.0, "groceries" to 200.0, "drugstore" to 25.0, "transport" to 30.0, "uni" to 25.0, "insurance" to 150.0,
        "health" to 20.0, "phone" to 20.0, "dining" to 90.0, "fun" to 70.0, "shopping" to 50.0, "subs" to 20.0, "other" to 30.0, "savings" to 100.0,
    )

    private fun rx(p: String) = Regex(p, RegexOption.IGNORE_CASE)
    private val compiled = MERCHANTS.map { it to rx(it.pattern) }
    val kindOfStore = MERCHANTS.asReversed().associate { it.name to it.kind }
    val catOfKnown = MERCHANTS.asReversed().associate { it.name to it.category }

    /** Patterns that describe a kind of place rather than one chain: the store keeps its own name. */
    private val generic = setOf("Café", "Bakery", "Kebab shop", "Restaurant", "Bar & club", "Cinema", "Pharmacy", "Gym",
        "Bookstore", "Late-night shop", "Tickets")

    private val legal = rx("""\b(gmbh|ag|se|kg|ohg|ug|e\.?k\.?|co\.?|sagt danke|s\.?a\.?r\.?l\.?|ltd|inc|b\.?v\.?|zw|fil(iale)?|mbh|haftungsbeschr[äa]nkt)\b\.?""")
    private val noise = rx("""(\d{2,}[\d./:T-]*|//.*$|/de\b|debitk.*$|kartenzahlung|lastschrift|sepa|ec[- ]?karte|girocard|visa|mastercard|einkauf|vom|datum|uhr|ref\.?|end-to-end.*$|mandat.*$|glaeubiger.*$|gläubiger.*$)""")
    private val cardPrefix = rx("""^\s*(abrechnung karte|kartenzahlung|kartenumsatz|ec[- ]?karte|girocard|debitkarte)\b[\s:/-]*""")
    private val paypalTarget = rx("""(?:ihr einkauf bei|einkauf bei|purchase at|bei)\s+([^,./]+)""")
    private val processor = rx("paypal|klarna|sumup|adyen|stripe|visa|mastercard")
    private val odd = Regex("""[^\p{L}\p{N}_&+' -]""")
    private val spaces = Regex("""\s+""")

    /** "Pizzeria Da Mario GmbH//Köln/DE 12.11" -> "Pizzeria Da Mario". */
    fun cleanPayee(text: String): String {
        var s = legal.replace(noise.replace(text, " "), " ")
        s = spaces.replace(odd.replace(s, " "), " ").trim(' ', '-', '&')
        val name = s.split(" ").filter { it.isNotEmpty() }.take(4).joinToString(" ")
        if (name.isEmpty()) return "Unknown"
        val letters = name.filter { it.isLetter() }
        val oneCase = letters.isNotEmpty() && (letters == letters.uppercase() || letters == letters.lowercase())
        return if (oneCase) capitalized(name) else name
    }

    private fun capitalized(s: String): String {
        val out = StringBuilder()
        var start = true
        for (c in s.lowercase()) {
            out.append(if (start) c.titlecaseChar() else c)
            start = !(c.isLetterOrDigit() || c == '\'' || c == '_')
        }
        return out.toString()
    }

    /** "ABRECHNUNG KARTE APPLE STORE R123//BERLIN/DE ..." -> "APPLE STORE R123". Other text is left alone. */
    private fun stripCard(s: String?): String? {
        if (s == null || !cardPrefix.containsMatchIn(s)) return s
        return cardPrefix.replace(s, "").substringBefore("//").trim().ifEmpty { null }
    }

    private fun text(rawIn: String, hintIn: String?): String {
        val raw = stripCard(rawIn)
        val hint = stripCard(hintIn)
        val t = listOfNotNull(hint, raw).filter { it.isNotEmpty() }.joinToString(" ")
        if (t.contains("paypal", ignoreCase = true) && raw != null) {
            paypalTarget.find(raw)?.let { return it.groupValues[1].trim() }
        }
        return t
    }

    private fun match(text: String, amount: Double): Merchant? =
        compiled.firstOrNull { (m, re) -> !(m.category == "income" && amount < 0) && re.containsMatchIn(text) }?.first

    /** Habit tag (delivery, coffee, grocery_discount...) used by the advice rules. */
    fun kindOf(raw: String, amount: Double): String = match(text(raw, null), amount)?.kind ?: ""

    /** Store name and category for one transaction. */
    fun identify(raw: String, amount: Double, hint: String? = null): Pair<String, String> {
        val h = stripCard(hint)?.ifEmpty { null }
        val t = text(raw, h)
        match(t, amount)?.let { m ->
            if (m.name !in generic) return m.name to m.category
            val own = cleanPayee(h ?: t)
            return (if (own != "Unknown") own else m.name) to m.category
        }
        return cleanPayee(h ?: t) to (if (amount > 0) "income" else "other")
    }

    /** Use a payee column as the store name unless it's empty or a payment processor. */
    fun looksLikeStore(payee: String?) = !payee.isNullOrEmpty() && !processor.containsMatchIn(payee)
}
