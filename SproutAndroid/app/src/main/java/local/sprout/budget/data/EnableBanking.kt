package local.sprout.budget.data

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.add
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.net.ConnectException
import java.net.HttpURLConnection
import java.net.Inet4Address
import java.net.NetworkInterface
import java.net.SocketTimeoutException
import java.net.URI
import java.net.URL
import java.net.URLDecoder
import java.net.URLEncoder
import java.net.UnknownHostException
import java.security.KeyFactory
import java.security.PrivateKey
import java.security.Signature
import java.security.spec.PKCS8EncodedKeySpec
import java.time.Instant
import java.util.Base64
import java.util.UUID
import kotlin.math.abs
import kotlin.math.min

// Enable Banking (PSD2 open banking), called straight from the phone. Port of EnableBanking.swift.
// POST /auth gives a bank login page -> you log in at your bank inside Sprout -> the bank sends the page to the
// redirect address with ?code=... (Sprout catches it) -> POST /sessions -> read transactions.

object EB {
    const val API = "https://api.enablebanking.com"
    /** Must match the redirect URL registered for the application in the Enable Banking control panel. */
    const val REDIRECT = "https://localhost:5173/api/enablebanking/callback"
    const val KEY = "enablebankingKey"     // the RSA private key, PKCS#8 DER in base64

    /** "Expected" first: it already takes off card payments that are still pending. */
    val balanceOrder = listOf("XPCD", "ITAV", "CLAV", "FWAV", "OPAV", "ITBD", "CLBD", "OPBD", "PRCD", "VALU", "INFO", "OTHR")

    fun isCallback(url: String): Boolean = runCatching {
        val u = URI(url.substringBefore('?').substringBefore('#'))
        (u.host == "localhost" || u.host == "127.0.0.1") && u.path.orEmpty().endsWith("/api/enablebanking/callback")
    }.getOrDefault(false)

    private val uuid = Regex("[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}")
    /** Enable Banking names the key file after the application ID, so the file name can fill it in. */
    fun appIdIn(text: String): String? = uuid.find(text)?.value?.lowercase()
}

class HttpReply(val status: Int, val body: String)

fun interface Http {
    suspend fun send(method: String, url: String, headers: Map<String, String>, body: String?): HttpReply
}

object RealHttp : Http {
    override suspend fun send(method: String, url: String, headers: Map<String, String>, body: String?): HttpReply = withContext(Dispatchers.IO) {
        val c = URL(url).openConnection() as HttpURLConnection
        try {
            c.requestMethod = method
            c.connectTimeout = 20_000
            c.readTimeout = 60_000
            c.instanceFollowRedirects = false
            headers.forEach { (k, v) -> c.setRequestProperty(k, v) }
            if (body != null) {
                c.doOutput = true
                c.outputStream.use { it.write(body.toByteArray()) }
            }
            val status = c.responseCode
            HttpReply(status, (if (status < 400) c.inputStream else c.errorStream)?.use { it.readBytes().decodeToString() } ?: "")
        } finally { c.disconnect() }
    }
}

/** Tells the bank you're using the app right now, so its limit on automatic updates doesn't apply. */
private fun psuHeaders(): Map<String, String> {
    val ip = runCatching {
        NetworkInterface.getNetworkInterfaces().asSequence().filter { it.isUp && !it.isLoopback }.sortedBy { if (it.name.startsWith("wlan")) 0 else 1 }
            .flatMap { it.inetAddresses.asSequence() }.filterIsInstance<Inet4Address>().firstOrNull()?.hostAddress
    }.getOrNull()
    return buildMap {
        put("Psu-User-Agent", "Sprout/1.0 (Android)")
        put("Psu-Accept-Language", "en")
        if (ip != null) put("Psu-Ip-Address", ip)
    }
}

private class PsuHeaderError : Exception()

internal fun JsonObject.str(k: String): String? = (this[k] as? JsonPrimitive)?.contentOrNull
internal fun JsonObject.num(k: String): Double? = str(k)?.toDoubleOrNull()
internal fun JsonObject.obj(k: String): JsonObject? = this[k] as? JsonObject
internal fun JsonObject.list(k: String): List<JsonObject> = (this[k] as? JsonArray)?.filterIsInstance<JsonObject>().orEmpty()

object PemKey {
    private val rsaHeader = byteArrayOf(0x02, 0x01, 0x00, 0x30, 0x0d, 0x06, 0x09, 0x2a, 0x86.toByte(), 0x48, 0x86.toByte(), 0xf7.toByte(), 0x0d, 0x01, 0x01, 0x01, 0x05, 0x00)

    /** Reads an RSA private key from a .pem file and returns it as PKCS#8 DER, the form Android reads. */
    fun pkcs8(pem: String): ByteArray {
        val lines = pem.lines().map { it.trim().removePrefix("\uFEFF") }
        val pkcs8 = "-----BEGIN PRIVATE KEY-----" in lines
        val pkcs1 = "-----BEGIN RSA PRIVATE KEY-----" in lines
        if (!pkcs8 && !pkcs1) throw AppError("That file isn't a private key. Choose the .pem file Enable Banking gave you.")
        val der = runCatching { Base64.getDecoder().decode(lines.filter { !it.startsWith("-----") }.joinToString("")) }
            .getOrElse { throw AppError("The key file looks damaged. Download it again or register a new application.") }
        return if (pkcs8) der else wrapPkcs1(der)
    }

    private fun tlv(tag: Int, content: ByteArray): ByteArray {
        val out = ByteArrayOutputStream()
        out.write(tag)
        val n = content.size
        if (n < 0x80) out.write(n) else {
            val len = generateSequence(n) { it ushr 8 }.takeWhile { it > 0 }.map { it and 0xff }.toList().reversed()
            out.write(0x80 or len.size)
            len.forEach(out::write)
        }
        out.write(content)
        return out.toByteArray()
    }

    fun wrapPkcs1(der: ByteArray): ByteArray = tlv(0x30, rsaHeader + tlv(0x04, der))

    fun load(pkcs8: ByteArray): PrivateKey = runCatching { KeyFactory.getInstance("RSA").generatePrivate(PKCS8EncodedKeySpec(pkcs8)) }
        .getOrElse { throw AppError("This phone couldn't read that key. Choose the .pem file Enable Banking gave you.") }
}

val Engine.ebConfigured: Boolean get() = !data.settings.ebAppId.isNullOrEmpty() && secrets.get(EB.KEY) != null

fun Engine.bankAccounts(): List<BankAccount> = data.ebAccounts.sortedBy { (it.bank ?: "") + (it.name ?: "") }.map {
    BankAccount(it.uid, it.bank ?: "Bank", it.name ?: "Account", (it.iban ?: "").takeLast(4), it.validUntil, it.lastSync, it.lastError, Day.expired(it.validUntil))
}

/** A short-lived token signed with your Enable Banking key. The key itself never leaves this phone. */
private fun Engine.jwt(): String {
    val now = System.currentTimeMillis() / 1000
    tokenCache?.let { (t, exp) -> if (exp > now + 60) return t }
    val appId = data.settings.ebAppId
    val key = secrets.get(EB.KEY)
    if (appId.isNullOrEmpty() || key == null) throw AppError("Bank access isn't set up yet. Open Settings → Connect your bank.")
    fun b64(b: ByteArray) = Base64.getUrlEncoder().withoutPadding().encodeToString(b)
    val header = buildJsonObject { put("typ", "JWT"); put("alg", "RS256"); put("kid", appId) }.toString()
    val claims = buildJsonObject { put("iss", "enablebanking.com"); put("aud", "api.enablebanking.com"); put("iat", now); put("exp", now + 3600) }.toString()
    val input = b64(header.toByteArray()) + "." + b64(claims.toByteArray())
    val sig = Signature.getInstance("SHA256withRSA").run {
        initSign(PemKey.load(Base64.getDecoder().decode(key)))
        update(input.toByteArray())
        sign()
    }
    return (input + "." + b64(sig)).also { tokenCache = it to now + 3600 }
}

private suspend fun Engine.call(
    method: String, path: String, query: Map<String, String> = emptyMap(), body: JsonObject? = null, extra: Map<String, String> = emptyMap(),
): JsonObject {
    fun enc(s: String) = URLEncoder.encode(s, "UTF-8")
    val url = EB.API + path + if (query.isEmpty()) "" else "?" + query.entries.joinToString("&") { "${enc(it.key)}=${enc(it.value)}" }
    val headers = buildMap {
        put("Authorization", "Bearer ${jwt()}")
        put("Accept", "application/json")
        if (body != null) put("Content-Type", "application/json")
        putAll(extra)
    }
    var attempt = 0
    val reply = run {
        while (true) {
            try { return@run http.send(method, url, headers, body?.toString()) } catch (e: IOException) {
                attempt++
                // A login code works once, so only repeat a POST that never reached the server.
                val safe = method == "GET" || e is UnknownHostException || e is ConnectException
                if (safe && attempt < 3) { delay(attempt * 1500L); continue }
                throw AppError(when (e) {
                    is UnknownHostException -> "No internet connection. Try again when you're back online."
                    is SocketTimeoutException -> "Enable Banking took too long to answer. Try again."
                    else -> "Couldn't reach Enable Banking. Check your connection and try again."
                })
            }
        }
        @Suppress("UNREACHABLE_CODE") error("unreachable")
    }
    val obj = runCatching { sproutJson.parseToJsonElement(reply.body) as JsonObject }.getOrDefault(JsonObject(emptyMap()))
    if (reply.status in 200..299) return obj
    val msg = obj.str("message") ?: obj.str("detail") ?: reply.body.take(200)
    val code = obj.str("error") ?: obj.str("code") ?: ""
    throw when {
        reply.status == 403 && msg.contains("not active", ignoreCase = true) ->
            AppError("Your Enable Banking application isn't active yet. In the control panel, choose “Activate by linking accounts” (step 3 of the guide).")
        code == "ASPSP_RATE_LIMIT_EXCEEDED" || reply.status == 429 -> AppError("Your bank only allows a few automatic updates per day. Sprout will try again later.")
        code == "EXPIRED_SESSION" -> AppError("Your bank ended Sprout's access. Connect your bank again in Settings.")
        reply.status == 401 -> AppError("Enable Banking didn't accept the key. Check that the application ID and key file belong together.")
        code.startsWith("PSU_HEADER") -> PsuHeaderError()
        msg.contains("redirect", ignoreCase = true) -> AppError("The redirect URL doesn't match. Copy it from step 2 of the guide into your Enable Banking application.")
        else -> AppError("Enable Banking error (${reply.status}): $msg")
    }
}

suspend fun Engine.banks(country: String = "DE"): List<BankOption> =
    call("GET", "/aspsps", mapOf("country" to country, "psu_type" to "personal", "service" to "AIS")).list("aspsps").mapNotNull { a ->
        BankOption(a.str("name") ?: return@mapNotNull null, a.str("country") ?: country, (a.num("maximum_consent_validity") ?: 0.0).toInt() / 86400)
    }.sortedBy { it.name.lowercase() }

/** Saves your application ID and private key, after checking that Enable Banking accepts them. */
suspend fun Engine.setBankAccess(appIdIn: String, pem: String) {
    val id = runCatching { UUID.fromString(appIdIn.trim()).toString() }.getOrNull()
    if (id == null || appIdIn.trim().length != 36) throw AppError("The application ID should look like 12345678-90ab-cdef-1234-567890abcdef.")
    val der = PemKey.pkcs8(pem)
    PemKey.load(der)
    val oldId = data.settings.ebAppId
    val oldKey = secrets.get(EB.KEY)
    data.settings.ebAppId = id
    secrets.set(EB.KEY, Base64.getEncoder().encodeToString(der))
    tokenCache = null
    try {
        banks()      // proves the key and ID work together
        commit()
    } catch (e: Throwable) {
        data.settings.ebAppId = oldId
        secrets.set(EB.KEY, oldKey)
        tokenCache = null
        throw e
    }
}

/** Begins a bank login. Returns the page to open inside Sprout. */
suspend fun Engine.startLogin(bank: BankOption): String {
    val days = min(if (bank.maxDays > 0) bank.maxDays else 90, 180)
    val state = newId()
    data.settings.ebPending = EBPending(state, bank.name, bank.country)
    commit()
    return call("POST", "/auth", body = buildJsonObject {
        putJsonObject("access") { put("valid_until", Day.utcStamp(Instant.now().plusSeconds(days * 86400L - 300))) }
        putJsonObject("aspsp") { put("name", bank.name); put("country", bank.country) }
        put("state", state)
        put("redirect_url", EB.REDIRECT)
        put("psu_type", "personal")
        put("language", "en")
    }).str("url") ?: throw AppError("Enable Banking didn't return a login page.")
}

/** Finishes the login with the address the bank sent the page to. */
suspend fun Engine.finishLogin(callback: String): FinishResult {
    val q = callback.substringAfter('?', "").substringBefore('#').split('&').filter { '=' in it }
        .associate { it.substringBefore('=') to runCatching { URLDecoder.decode(it.substringAfter('='), "UTF-8") }.getOrDefault("") }
    q["error"]?.let { throw AppError("The bank login was not completed: ${q["error_description"]?.ifEmpty { null } ?: it}") }
    val code = q["code"]?.ifEmpty { null } ?: throw AppError("The bank didn't send back a login code. Start the connection again.")
    val pending = data.settings.ebPending ?: throw AppError("That login was already used. Start the connection again.")
    if (q["state"] != pending.state) throw AppError("That login belongs to an older attempt. Start the connection again.")
    val s = call("POST", "/sessions", body = buildJsonObject { put("code", code) })
    val accounts = s.list("accounts").filter { it.str("uid") != null }
    if (accounts.isEmpty()) throw AppError("Your bank login worked, but this account isn't linked to your Enable Banking application. " +
        "Link it in the control panel (step 3 of the guide), then connect again.")
    val bank = s.obj("aspsp")?.str("name") ?: pending.bank
    for (a in accounts) {
        val uid = a.str("uid")!!
        val iban = a.obj("account_id")?.str("iban")
        val hash = a.str("identification_hash")
        // Reconnecting gives the same account a new uid. Find it again, so its history isn't imported twice.
        val known = data.ebAccounts.firstOrNull { it.uid == uid }
            ?: data.ebAccounts.firstOrNull { hash != null && it.identificationHash == hash }
            ?: data.ebAccounts.firstOrNull { iban != null && it.iban == iban && (it.currency ?: "EUR") == (a.str("currency") ?: "EUR") }
        val acc = known ?: EBAccount(uid = uid).also { data.ebAccounts += it }
        if (acc.uid != uid) moveAccount(acc.uid, uid)
        acc.uid = uid
        acc.sessionId = s.str("session_id") ?: ""
        acc.bank = bank
        acc.name = a.str("name") ?: a.str("product") ?: acc.name ?: "Account"
        acc.iban = iban ?: acc.iban
        acc.currency = a.str("currency") ?: "EUR"
        acc.validUntil = s.obj("access")?.str("valid_until")
        acc.identificationHash = hash ?: acc.identificationHash
        acc.lastError = null
    }
    data.settings.ebPending = null
    commit()
    return FinishResult(bank, accounts.size, syncAll(first = true))
}

/** Gives everything stored for an account its new uid. */
private fun Engine.moveAccount(old: String, new: String) {
    val from = "eb:$old:"
    fun moved(id: String) = if (id.startsWith(from)) "eb:$new:" + id.removePrefix(from) else id
    data.transactions.filter { it.accountId == old }.forEach { it.accountId = new; it.id = moved(it.id) }
    data.splits.forEach { it.txId = moved(it.txId) }
    data.storePicks.filterKeys { it.startsWith(from) }.forEach { (k, v) -> data.storePicks.remove(k); data.storePicks[moved(k)] = v }
    data.settings.unalertedTx = data.settings.unalertedTx?.map(::moved)
}

fun Engine.removeAccount(uid: String) {
    data.ebAccounts.removeAll { it.uid == uid }
    commit()
}

/** Saves one bank transaction; returns its id when it's new. */
private fun Engine.storeBankTx(uid: String, t: JsonObject): String? {
    val status = t.str("status")
    if (status != null && status != "BOOK" && status != "PDNG") return null   // cancelled, rejected, scheduled
    val money = t.obj("transaction_amount") ?: return null
    val amt = abs(money.num("amount") ?: 0.0)
    if (amt == 0.0) return null
    val out = t.str("credit_debit_indicator") == "DBIT"
    val amount = if (out) -amt else amt
    val name = t.obj(if (out) "creditor" else "debtor")?.str("name")?.trim().orEmpty()
    val purpose = (t["remittance_information"] as? JsonArray).orEmpty().mapNotNull { e: JsonElement -> (e as? JsonPrimitive)?.contentOrNull?.ifEmpty { null } }
        .joinToString(" ").trim()
    var raw = listOf(name, purpose).filter { it.isNotEmpty() }.joinToString(" ")
    var hint = name.takeIf { Categorize.looksLikeStore(it) }
    val booking = t.str("booking_date")
    if (raw.isEmpty()) {
        // Pending card payments come without a store. Name them plainly until the bank books them.
        raw = if (status == "PDNG") "Card payment" else "Bank transfer"
        val day = booking ?: Day.today
        // About a subscription's amount, a month since you last paid it: show it under that name.
        if (out) hint = recurring().firstOrNull {
            it.category == "subs" && abs(it.monthly - amt) <= 0.02 * it.monthly && day >= Day.add(it.last, 25) && day <= Day.add(it.last, 37)
        }?.merchant
    }
    val d = t.str("transaction_date") ?: booking ?: t.str("value_date") ?: Day.today
    val id = "eb:$uid:" + (t.str("entry_reference") ?: "$d|${cents(amount)}|${raw.take(40)}")
    return if (add(d, amount, raw, "enablebanking", hint, id, money.str("currency") ?: "EUR", uid, status == "PDNG")) id else null
}

private suspend fun Engine.fetchBalance(uid: String, psu: Map<String, String>) {
    val best = call("GET", "/accounts/$uid/balances", extra = psu).list("balances").filter { it.obj("balance_amount")?.num("amount") != null }
        .minByOrNull { b -> EB.balanceOrder.indexOf(b.str("balance_type")).let { if (it < 0) 99 else it } } ?: return
    data.ebAccounts.firstOrNull { it.uid == uid }?.apply {
        balance = best.obj("balance_amount")!!.num("amount")
        balanceType = best.str("balance_type")
        balanceAt = Day.nowStamp()
    }
}

/**
 * Pulls transactions for every connected account. Banks allow only a few automatic pulls a day.
 * userPresent: you started this sync, so the bank is told you're here.
 */
suspend fun Engine.syncAll(first: Boolean = false, userPresent: Boolean = false): SyncResult {
    if (!ebConfigured || syncInFlight) return SyncResult(0, emptyList())
    syncInFlight = true
    var added = 0
    val errors = mutableListOf<String>()
    try {
        for (uid in data.ebAccounts.map { it.uid }) {
            val a = data.ebAccounts.firstOrNull { it.uid == uid } ?: continue
            val bank = a.bank ?: "Bank"
            if (Day.expired(a.validUntil)) { errors += "$bank: access expired. Connect it again in Settings."; continue }
            val since = a.syncedUntil
            val start = if (!first && since != null) Day.add(since, -7) else Day.add(Day.today, if (first) -365 else -90)
            try {
                val fetched = mutableListOf<JsonObject>()
                var params = mapOf("date_from" to start)
                var psu = if (userPresent || first) psuHeaders() else emptyMap()
                while (true) {
                    val res = try { call("GET", "/accounts/$uid/transactions", params, extra = psu) } catch (e: PsuHeaderError) {
                        if (psu.isEmpty()) throw AppError("Your bank refused the update. Try again later.")
                        psu = emptyMap()     // this bank wants different "you're here" details: fall back to a normal sync
                        continue
                    }
                    fetched += res.list("transactions")
                    val next = res.str("continuation_key")?.ifEmpty { null } ?: break
                    params = mapOf("date_from" to start, "continuation_key" to next)
                }
                // Disconnected while we were waiting: don't bring its payments back.
                if (data.ebAccounts.none { it.uid == uid }) continue
                // Pending items get a new reference once booked, so replace them with what the bank lists now. Only
                // after everything arrived: a failed sync keeps the ones you have.
                val waiting = data.transactions.filter { it.source == "enablebanking" && it.accountId == uid && it.pending }
                val before = waiting.map { it.id }.toSet()
                data.transactions.removeAll(waiting)
                for (t in fetched) {
                    val id = storeBankTx(uid, t) ?: continue
                    val saved = data.transactions.last { it.id == id }
                    waiting.firstOrNull { it.id == id }?.let { saved.categoryOverride = it.categoryOverride; saved.createdAt = it.createdAt }
                    if (saved.pending && id in before) continue     // you've already seen this one
                    added++
                    // A nameless pending payment is announced once the bank says which store it was.
                    if (!first && saved.rawName != "Card payment") data.settings.unalertedTx = data.settings.unalertedTx.orEmpty() + id
                }
                relinkSplits()
                try {
                    try { fetchBalance(uid, psu) } catch (e: PsuHeaderError) { fetchBalance(uid, emptyMap()) }
                } catch (e: AppError) { errors += "$bank: balance not updated (${e.message})" } catch (e: PsuHeaderError) { errors += "$bank: balance not updated" }
                a.lastSync = Day.nowStamp()
                a.lastError = null
                a.syncedUntil = Day.today
            } catch (e: AppError) {
                errors += "$bank: ${e.message}"
                a.lastError = e.message
            }
        }
        data.settings.lastAutoRun = Day.nowStamp()
    } finally {
        syncInFlight = false
        commit()
    }
    return SyncResult(added, errors)
}

/** Syncs unless the last one is recent. Returns whether it did. */
suspend fun Engine.syncIfDue(minAgeMinutes: Long = 6 * 60, userPresent: Boolean = false): Boolean {
    if (!ebConfigured || data.ebAccounts.isEmpty()) return false
    val last = data.ebAccounts.mapNotNull { it.lastSync?.let(Day::parseStamp) }.maxOrNull() ?: data.settings.lastAutoRun?.let(Day::parseStamp)
    if (last != null && last.plusMinutes(minAgeMinutes).isAfter(java.time.LocalDateTime.now())) return false
    syncAll(userPresent = userPresent)
    return true
}
