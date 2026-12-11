package local.sprout.budget.ui

import android.annotation.SuppressLint
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Message
import android.webkit.CookieManager
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebStorage
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.OpenInNew
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.edit
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import local.sprout.budget.Prefs
import local.sprout.budget.data.*

// The bank guide, choosing your bank, and the bank's own login page.

private const val CONTROL_PANEL = "https://enablebanking.com/cp/applications"
private const val SIGN_IN = "https://enablebanking.com/sign-in/"

fun openLink(c: Context, url: String) { runCatching { c.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url))) } }

/** Text with **bold** parts, for the names of buttons. */
@Composable
private fun Rich(text: String, modifier: Modifier = Modifier) = Text(buildAnnotatedString {
    text.split("**").forEachIndexed { i, s -> if (i % 2 == 1) withStyle(SpanStyle(fontWeight = FontWeight.Bold)) { append(s) } else append(s) }
}, modifier, fontSize = 15.sp, lineHeight = 21.sp)

@Composable
private fun Bullet(n: Int, text: String) = Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
    T("$n.", color = pal.second, weight = FontWeight.SemiBold)
    Rich(text, Modifier.weight(1f))
}

/** Something to copy into Enable Banking's form. */
@Composable
private fun CopyBox(label: String, value: String) {
    val c = LocalContext.current
    var copied by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(pal.raised).press("Copy $label") {
        c.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText(label, value))
        copied = true
    }.padding(14.dp, 10.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) { Small(label); T(value, size = 14.sp, weight = FontWeight.Medium) }
        Icon(if (copied) Icons.Default.Check else Icons.Default.ContentCopy, if (copied) "Copied" else "Copy", tint = pal.accent)
    }
}

@Composable
private fun LinkButton(text: String, url: String) {
    val c = LocalContext.current
    OutlinedButton({ openLink(c, url) }, Modifier.fillMaxWidth().heightIn(min = 48.dp), shape = RoundedCornerShape(14.dp)) {
        Icon(Icons.AutoMirrored.Filled.OpenInNew, null, Modifier.size(18.dp)); Spacer(Modifier.width(8.dp)); Text(text)
    }
}

@Composable
fun GuideScreen(close: () -> Unit) {
    val m = LocalModel.current
    val c = LocalContext.current
    val prefs = remember { Prefs.of(c) }
    val keyReady = m.state?.ebConfigured == true
    val connected = keyReady && m.state?.accounts?.any { !it.expired } == true
    var read by remember { mutableIntStateOf(prefs.getInt("guideStep", 0)) }      // steps 1-3 happen on the website, so you tick them off
    val done = if (connected) 5 else if (keyReady) 4 else read
    var open by remember(done) { mutableIntStateOf(done) }
    fun tick(step: Int) { read = step; prefs.edit { putInt("guideStep", step) }; open = step }

    @Composable
    fun Step(i: Int, title: String, body: @Composable ColumnScope.() -> Unit) {
        val ok = i < done
        SCard(padding = 0.dp) {
            Column {
                Row(Modifier.fillMaxWidth().press(if (open == i) "Close step" else "Open step") { open = if (open == i) -1 else i }.padding(16.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                    Box(Modifier.size(32.dp).clip(CircleShape).background(if (ok || open == i) pal.accent else pal.raised), Alignment.Center) {
                        if (ok) Icon(Icons.Default.Check, "Done", Modifier.size(20.dp), tint = pal.bg) else T("${i + 1}", weight = FontWeight.Bold, color = if (open == i) pal.bg else pal.text)
                    }
                    T(title, Modifier.weight(1f), 17.sp, FontWeight.SemiBold)
                    Icon(if (open == i) Icons.Default.ExpandLess else Icons.Default.ExpandMore, null, tint = pal.second)
                }
                AnimatedVisibility(open == i) { Column(Modifier.padding(start = 16.dp, end = 16.dp, bottom = 16.dp), Arrangement.spacedBy(12.dp), content = body) }
            }
        }
    }

    Page("Connect your bank", close) {
        item {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                T("Sprout reads your balance and payments through Enable Banking, a service that connects apps to banks. You set up your own access once. It takes about 10 minutes.", size = 15.sp)
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Icon(Icons.Default.Lock, null, Modifier.size(18.dp), tint = pal.accent)
                    Small("You log in on your bank's own page. Sprout never sees your password and only asks to read your accounts, so it can't move money.")
                }
            }
        }
        item {
            Step(0, "Create your Enable Banking account") {
                Bullet(1, "Open the sign-in page below and enter your email address.")
                Bullet(2, "Enable Banking emails you a link. Tap it and you're signed in. There's no password to choose.")
                LinkButton("Open Enable Banking", SIGN_IN)
                InkButton("I'm signed in", Modifier.fillMaxWidth()) { tick(1) }
            }
        }
        item {
            Step(1, "Register your own application") {
                Bullet(1, "On the Enable Banking website, choose **API applications** in the menu.")
                Bullet(2, "Under “Add a new application”, choose **Production**, not Sandbox.")
                Bullet(3, "Leave the private key setting as it is, so your browser creates the key.")
                Bullet(4, "Fill in the form. Tap each of these to copy it:")
                CopyBox("Application name", "Sprout")
                CopyBox("Redirect URL (must match exactly)", EB.REDIRECT)
                CopyBox("Description", "My personal budget")
                CopyBox("Privacy policy URL and terms of service URL", "https://example.com")
                Small("The last two aren't checked when you only connect your own accounts. For the data protection email, use your own email address.")
                Bullet(5, "Tap **Register**. A key file ending in **.pem** is saved to your Downloads.")
                Row(Modifier.clip(RoundedCornerShape(14.dp)).background(pal.amber.copy(alpha = 0.12f)).padding(12.dp), Arrangement.spacedBy(10.dp)) {
                    Icon(Icons.Default.Key, null, Modifier.size(20.dp), tint = pal.amber)
                    Small("This file is like a password. Don't send it to anyone.", color = pal.text)
                }
                LinkButton("Open API applications", CONTROL_PANEL)
                InkButton("I have the key file", Modifier.fillMaxWidth()) { tick(2) }
            }
        }
        item {
            Step(2, "Link your bank account to it") {
                Rich("Your new application says **Inactive**. Linking your own account switches it on.")
                Bullet(1, "Next to your application, tap **Activate by linking accounts**.")
                Bullet(2, "Choose your bank and log in as you normally do.")
                Bullet(3, "Pick every account you want to see in Sprout, and confirm. Accounts you don't link here can't be read later.")
                Bullet(4, "Check that the application now says **Active**.")
                LinkButton("Open API applications", CONTROL_PANEL)
                InkButton("It says Active", Modifier.fillMaxWidth()) { tick(3) }
            }
        }
        item { Step(3, "Add your key to Sprout") { KeyForm() } }
        item {
            Step(4, "Connect your bank in Sprout") {
                Rich("Choose your bank and log in once more. The first login told Enable Banking the account is yours. This one lets Sprout read it.")
                if (!keyReady) Small("Finish step 4 first.", color = pal.amber)
                InkButton(if (connected) "Connect another bank" else "Choose my bank", Modifier.fillMaxWidth(), keyReady) { m.open(Screen.Banks) }
            }
        }
        item {
            SCard("If something goes wrong") {
                listOf(
                    "“Application isn't active”" to "Do step 3 again and check that the website says Active.",
                    "“This account isn't linked”" to "Link that account in step 3, then connect again in step 5.",
                    "“The redirect URL doesn't match”" to "Copy the redirect URL from step 2 into your application on the website. Every character counts.",
                    "“Didn't accept the key”" to "The key file belongs to a different application. Choose the file you got when you registered this one.",
                    "The login ended on a page that won't load" to "That can happen if your bank's app opened your browser. Copy that page's whole address, then use “Finish with a copied address” under Choose my bank.",
                    "It stopped working after a few months" to "Banks end access after a while, usually 180 days. Repeat step 5 only. Your history stays.",
                ).forEach { (q, a) -> Column { T(q, weight = FontWeight.SemiBold); Small(a) } }
            }
        }
    }
}

/** Choose the .pem file. Its name is the application ID, so that's filled in for you. */
@Composable
private fun KeyForm() {
    val m = LocalModel.current
    val scope = rememberCoroutineScope()
    var id by remember { mutableStateOf("") }
    var pem by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    fun check() {
        val key = pem ?: return
        scope.launch {
            busy = true
            error = m.attempt("Your key works") { setBankAccess(id, key) }
            busy = false
            if (error == null) pem = null
        }
    }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) scope.launch {
            error = null
            try {
                pem = m.read(uri).decodeToString()
                EB.appIdIn(m.fileName(uri))?.let { id = it }
                if (id.isNotBlank()) check() else error = "Now enter your application ID. It's shown next to your application on the website."
            } catch (e: CancellationException) { throw e } catch (e: Exception) { error = m.describe(e) }
        }
    }
    if (m.state?.ebConfigured == true) Small("Your key is saved on this phone. Choose another file only if you registered a new application.", color = pal.accent)
    Rich("Choose the **.pem** file from your Downloads. Sprout keeps it encrypted on this phone, and you can delete the file afterwards.")
    InkButton(if (busy) "Checking…" else "Choose the key file", Modifier.fillMaxWidth(), !busy) { m.skipNextLock = true; picker.launch(arrayOf("*/*")) }
    if (pem != null || id.isNotEmpty()) {
        Box(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(pal.raised).padding(horizontal = 14.dp)) { Field(id, { id = it }, "Application ID", Modifier.fillMaxWidth().padding(vertical = 14.dp), size = 14.sp) }
        if (pem != null) OutlinedButton(::check, Modifier.fillMaxWidth(), !busy && id.isNotBlank()) { Text("Check again") }
    }
    error?.let { Small(it, color = pal.red) }
}

@Composable
fun BanksScreen(close: () -> Unit) {
    val m = LocalModel.current
    val scope = rememberCoroutineScope()
    var banks by remember { mutableStateOf<List<BankOption>>(emptyList()) }
    var search by remember { mutableStateOf("") }
    var status by remember { mutableStateOf<String?>("Loading banks…") }
    var failed by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var pasted by remember { mutableStateOf("") }

    fun run(text: String, work: suspend () -> Unit) {
        if (busy) return
        scope.launch {
            busy = true; failed = false; status = text
            try { work() } catch (e: CancellationException) { throw e } catch (e: Exception) { status = m.describe(e); failed = true }
            busy = false
        }
    }
    fun finish(url: String) = run("Connecting and importing your payments…") {
        val r = m.engine { finishLogin(url) }
        m.message = r.sync.errors.firstOrNull() ?: "Connected ${r.bank}: ${r.sync.added} transactions imported"
        m.refresh()
        close()
    }
    fun load() = run("Loading banks…") { banks = m.engine { banks() }; status = null }
    LaunchedEffect(Unit) { load() }

    Page("Choose your bank", close) {
        status?.let { item { Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            if (busy) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
            T(it, Modifier.weight(1f), color = if (failed) pal.red else pal.second)
            if (failed && banks.isEmpty()) TextButton(::load) { Text("Try again") }
        } } }
        if (banks.isNotEmpty()) item { SearchField(search, { search = it }, "Sparkasse, ING, N26…") }
        val shown = banks.filter { it.name.contains(search.trim(), true) }
        items(shown.size, { shown[it].name }) { i ->
            val b = shown[i]
            Box(Modifier.clip(RoundedCornerShape(16.dp)).background(pal.card)) {
                FormRow(b.name, chevron = true, enabled = !busy, onClick = {
                    run("Opening ${b.name}…") {
                        val url = m.engine { startLogin(b) }
                        status = null
                        m.open(Screen.BankLogin(url) { finish(it) })
                    }
                })
            }
        }
        item {
            Group("Finish with a copied address", "Only needed if your bank login ended in your browser on a page that won't load.") {
                TextRow(pasted, { pasted = it }, "https://localhost:5173/…")
                FormRow("Finish connecting", color = pal.accent, enabled = !busy && EB.isCallback(pasted.trim()), onClick = { finish(pasted.trim()) })
            }
        }
    }
}

/** The bank's own login page. When it sends you back to Sprout's address, that's caught here. */
@SuppressLint("SetJavaScriptEnabled")
@Composable
fun BankLoginScreen(s: Screen.BankLogin, close: () -> Unit) {
    var host by remember { mutableStateOf("") }
    var loading by remember { mutableStateOf(true) }
    Column(Modifier.fillMaxSize().background(pal.bg).systemBarsPadding().imePadding()) {
        Row(Modifier.fillMaxWidth().padding(4.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(close) { Icon(Icons.Default.Close, "Cancel login") }
            Column(Modifier.weight(1f)) { T("Log in at your bank", weight = FontWeight.SemiBold); Small(host, lines = 1) }
        }
        if (loading) LinearProgressIndicator(Modifier.fillMaxWidth()) else Spacer(Modifier.height(4.dp))
        AndroidView({ c ->
            WebView(c).apply {
                // No bank cookies are kept on the phone.
                CookieManager.getInstance().removeAllCookies(null)
                WebStorage.getInstance().deleteAllData()
                settings.javaScriptEnabled = true
                settings.domStorageEnabled = true
                settings.allowFileAccess = false
                settings.allowContentAccess = false
                settings.setSupportMultipleWindows(false)      // logins that open a new window stay in this one
                var caught = false
                fun catch(url: String): Boolean {
                    if (!EB.isCallback(url)) return false
                    if (!caught) { caught = true; post { stopLoading(); close(); s.onCallback(url) } }
                    return true
                }
                webViewClient = object : WebViewClient() {
                    override fun shouldOverrideUrlLoading(view: WebView, r: WebResourceRequest): Boolean {
                        val url = r.url.toString()
                        if (r.isForMainFrame && catch(url)) return true
                        if (r.url.scheme == "https" || r.url.scheme == "http" || r.url.scheme == "about") return false
                        // Some banks hand over to their own app for approval (e.g. pushTAN).
                        openBankApp(view, url)
                        return true
                    }
                    override fun onPageStarted(view: WebView, url: String, icon: android.graphics.Bitmap?) {
                        if (!catch(url)) { host = Uri.parse(url).host.orEmpty(); loading = true }
                    }
                    override fun onPageFinished(view: WebView, url: String) { loading = false }
                    override fun onReceivedError(view: WebView, r: WebResourceRequest, e: WebResourceError) { if (r.isForMainFrame) catch(r.url.toString()) }
                }
                loadUrl(s.url)
            }
        }, Modifier.fillMaxSize(), onRelease = { w ->
            w.stopLoading(); w.clearCache(true); w.destroy()
            CookieManager.getInstance().removeAllCookies(null)
            WebStorage.getInstance().deleteAllData()
        })
    }
}

private fun openBankApp(view: WebView, url: String) {
    runCatching {
        val i = if (url.startsWith("intent:")) Intent.parseUri(url, Intent.URI_INTENT_SCHEME) else Intent(Intent.ACTION_VIEW, Uri.parse(url))
        // A web page may only open what a browser could.
        i.addCategory(Intent.CATEGORY_BROWSABLE)
        i.component = null
        i.selector = null
        i.flags = Intent.FLAG_ACTIVITY_NEW_TASK
        runCatching { view.context.startActivity(i) }.onFailure {
            i.getStringExtra("browser_fallback_url")?.takeIf { f -> f.startsWith("https://") }?.let(view::loadUrl)
        }
    }
}
