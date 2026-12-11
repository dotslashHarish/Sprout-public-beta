package local.sprout.budget

import kotlinx.coroutines.test.runTest
import local.sprout.budget.data.*
import org.junit.Assert.*
import org.junit.Test
import java.io.File
import java.security.KeyPairGenerator
import java.util.Base64

/** The whole bank connection against a pretend Enable Banking. */
class BankTest {
    private val appId = "12345678-90ab-cdef-1234-567890abcdef"
    private val der = KeyPairGenerator.getInstance("RSA").apply { initialize(2048) }.generateKeyPair().private.encoded
    private val pem = "-----BEGIN PRIVATE KEY-----\n" + Base64.getMimeEncoder(64, "\n".toByteArray()).encodeToString(der) + "\n-----END PRIVATE KEY-----\n"

    private var uid = "acc-1"
    private var accounts: String? = null
    private var booked = false
    private val sent = mutableListOf<String>()

    private val http = Http { method, url, headers, body ->
        sent += "$method ${url.removePrefix(EB.API)} ${body.orEmpty()}"
        assertTrue(headers.getValue("Authorization").startsWith("Bearer "))
        val path = url.removePrefix(EB.API).substringBefore('?')
        HttpReply(200, when {
            path == "/aspsps" -> """{"aspsps":[{"name":"Test Bank","country":"DE","maximum_consent_validity":15552000}]}"""
            path == "/auth" -> """{"url":"https://bank.example/login"}"""
            path == "/sessions" -> """{"session_id":"s1","aspsp":{"name":"Test Bank"},"access":{"valid_until":"2099-01-01T00:00:00.000000+00:00"},"accounts":${accounts
                ?: """[{"uid":"$uid","name":"Giro","currency":"EUR","identification_hash":"hash","account_id":{"iban":"DE00123456781234"}}]"""}}"""
            path.endsWith("/balances") -> """{"balances":[{"balance_type":"CLBD","balance_amount":{"amount":"900"}},{"balance_type":"XPCD","balance_amount":{"amount":"812.34"}}]}"""
            "continuation_key" in url -> """{"transactions":[{"entry_reference":"r2","status":"BOOK","booking_date":"${Day.today}","credit_debit_indicator":"CRDT",
                "transaction_amount":{"amount":"500.00","currency":"EUR"},"debtor":{"name":"Oma"},"remittance_information":["Geschenk"]}]}"""
            else -> """{"continuation_key":"next","transactions":[{"entry_reference":"r1","status":"BOOK","booking_date":"${Day.today}","credit_debit_indicator":"DBIT",
                "transaction_amount":{"amount":"12.50","currency":"EUR"},"creditor":{"name":"REWE Markt"},"remittance_information":null},""" +
                (if (booked) """{"entry_reference":"r3","status":"BOOK","booking_date":"${Day.today}","credit_debit_indicator":"DBIT","transaction_amount":{"amount":"30.00"},"creditor":{"name":"LIDL"}}]}"""
                else """{"status":"PDNG","credit_debit_indicator":"DBIT","transaction_amount":{"amount":"30.00"}}]}""")
        })
    }
    private val engine = Engine(LocalStore(File.createTempFile("sprout", ".json").also { it.delete() }), MemorySecrets(), http)

    private suspend fun connect(): FinishResult {
        assertEquals("https://bank.example/login", engine.startLogin(engine.banks().single()))
        return engine.finishLogin("${EB.REDIRECT}?state=${engine.data.settings.ebPending!!.state}&code=abc%2F1")
    }

    private fun fails(part: String, e: Throwable?) = assertTrue("${e?.message}", e is AppError && part in e.message!!)

    @Test fun connectSyncAndReconnect() = runTest {
        engine.setBankAccess(appId, pem)
        assertTrue(engine.ebConfigured)
        val r = connect()
        assertEquals(3, r.sync.added)
        assertTrue(sent.any { it.startsWith("POST /sessions") && "abc/1" in it })
        assertTrue(sent.any { it.startsWith("POST /auth") && EB.REDIRECT in it })
        assertEquals(812.34, engine.state().balanceTotal!!, 0.0)
        assertEquals("pending", engine.allTx().single { it.pending }.category)
        assertEquals(3, engine.allTx().size)

        // A split on the pending payment follows it once the bank books it.
        val pendingId = engine.allTx().single { it.pending }.id
        engine.saveSplit(pendingId, 2, null, null)
        booked = true
        assertEquals(1, engine.syncAll(userPresent = true).added)
        assertEquals("Lidl", engine.splits().single().merchant)
        assertEquals(0, engine.syncAll().added)

        // Reconnecting gives the account a new uid: no second account, no doubled payments, choices kept.
        val rewe = engine.allTx().first { it.merchant == "REWE" }
        engine.setCategory(rewe.id, "fun")
        uid = "acc-2"
        assertEquals(0, connect().sync.added)
        assertEquals(1, engine.data.ebAccounts.size)
        assertEquals(3, engine.allTx().size)
        assertEquals("fun", engine.allTx().first { it.merchant == "REWE" }.category)
        assertEquals(15.0, engine.owedToYou(), 0.0)
        assertEquals(-15.0, engine.allTx().first { it.merchant == "Lidl" }.amount, 0.0)
    }

    @Test fun mistakesAreExplained() = runTest {
        fails("application ID", runCatching { engine.setBankAccess("nope", pem) }.exceptionOrNull())
        fails("isn't a private key", runCatching { engine.setBankAccess(appId, "hello") }.exceptionOrNull())
        assertFalse(engine.ebConfigured)
        engine.setBankAccess(appId, pem)
        accounts = "[]"
        fails("isn't linked", runCatching { connect() }.exceptionOrNull())
        engine.startLogin(engine.banks().single())
        fails("older attempt", runCatching { engine.finishLogin("${EB.REDIRECT}?state=other&code=1") }.exceptionOrNull())
        fails("not completed", runCatching { engine.finishLogin("${EB.REDIRECT}?error=access_denied") }.exceptionOrNull())
        val off = Engine(LocalStore(File.createTempFile("sprout", ".json").also { it.delete() }), MemorySecrets(), { _, _, _, _ -> HttpReply(403, """{"message":"Application is not active"}""") })
        fails("Activate by linking accounts", runCatching { off.setBankAccess(appId, pem) }.exceptionOrNull())
        assertFalse(off.ebConfigured)
    }

    @Test fun recognisesCallbackAndKeyFile() {
        assertTrue(EB.isCallback("${EB.REDIRECT}?code=a|b&state=c"))
        assertFalse(EB.isCallback("https://evil.example/api/enablebanking/callback?code=1"))
        assertFalse(EB.isCallback("https://localhost@evil.example/api/enablebanking/callback"))
        assertEquals(appId, EB.appIdIn("$appId (1).pem"))
        // The older key format becomes the same key.
        val pkcs1 = der.copyOfRange(26, der.size)
        assertArrayEquals(der, PemKey.wrapPkcs1(pkcs1))
    }

    @Test fun backupKeepsEverythingButTheKey() = runTest {
        engine.setBankAccess(appId, pem)
        connect()
        val backup = engine.exportBackup()
        assertFalse(Base64.getEncoder().encodeToString(der).take(60) in backup)
        val other = Engine(LocalStore(File.createTempFile("sprout", ".json").also { it.delete() }), MemorySecrets(), http)
        assertEquals(3, other.importFile(backup.toByteArray()).transactions)
        assertEquals(engine.allTx(), other.allTx())
        assertFalse(other.ebConfigured)
        fails("isn't a Sprout backup", runCatching { other.importFile("{}".toByteArray()) }.exceptionOrNull())
        assertEquals(3, other.allTx().size)
    }
}
