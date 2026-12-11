package local.sprout.budget.ui

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.MenuBook
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.TextButton
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.edit
import local.sprout.budget.Prefs
import local.sprout.budget.data.Day
import local.sprout.budget.data.removeAccount

/** Opens the phone's file picker without locking Sprout when you come back. */
@Composable
private fun rememberPicker(onPick: (android.net.Uri) -> Unit): () -> Unit {
    val m = LocalModel.current
    val l = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { if (it != null) onPick(it) }
    return { m.skipNextLock = true; l.launch(arrayOf("*/*")) }
}

@Composable
fun WelcomeScreen() {
    val m = LocalModel.current
    val pick = rememberPicker(m::importData)
    Column(Modifier.fillMaxSize().background(pal.bg).systemBarsPadding().verticalScroll(rememberScrollState()).padding(28.dp), Arrangement.spacedBy(16.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) {
        SproutLogo(96.dp)
        T("Welcome to Sprout", size = 28.sp, weight = FontWeight.Bold)
        T("See where your money goes. Your payments, budgets and bank connection stay on this phone.", color = pal.second, align = TextAlign.Center)
        Spacer(Modifier.height(12.dp))
        InkButton("Get started", Modifier.fillMaxWidth()) { m.startFresh() }
        TextButton(pick) { Text("I have a Sprout backup") }
        m.message?.let { Small(it, align = TextAlign.Center) }
    }
}

@Composable
fun SettingsScreen(close: () -> Unit) {
    val m = LocalModel.current
    val c = LocalContext.current
    val prefs = remember { Prefs.of(c) }
    val accounts = m.state?.accounts ?: emptyList()
    var erase by remember { mutableStateOf(false) }
    var disconnect by remember { mutableStateOf<String?>(null) }
    var replace by remember { mutableStateOf(false) }
    val csv = rememberPicker(m::importCsv)
    val restore = rememberPicker(m::importData)
    val save = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/json")) { if (it != null) m.saveBackup(it) }

    @Composable
    fun Pref(key: String, label: String) {
        var on by remember { mutableStateOf(Prefs.on(c, key)) }
        ToggleRow(label, on) { on = it; prefs.edit { putBoolean(key, it) } }
    }

    Page("Settings", close) {
        item {
            Group("Bank", "Sprout syncs when you open it and about every 6 hours in the background. Banks allow only a few automatic updates a day.") {
                accounts.forEach { a ->
                    val sub = if (a.expired) "Access expired. Connect it again." else a.lastError ?: ("Last synced ${a.lastSync?.replace('T', ' ')?.take(16) ?: "never"}" + (a.validUntil?.let { " · access until ${Dates.short(it)}" } ?: ""))
                    RowItem("${a.bank} ··${a.ibanEnd}", sub, Modifier.padding(start = 16.dp, end = 4.dp), { Icon2(Icons.Default.AccountBalance) }) { TextButton({ disconnect = a.uid }) { Text("Disconnect", color = pal.red) } }
                }
                if (accounts.isNotEmpty() && m.state?.ebConfigured == true) FormRow(if (m.syncing) "Syncing…" else "Sync now", icon = Icons.Default.Sync, enabled = !m.syncing, onClick = { m.pullToRefresh() })
                FormRow(if (accounts.isEmpty() || m.state?.ebConfigured != true) "Connect your bank" else "Bank guide and connections", icon = Icons.AutoMirrored.Filled.MenuBook, chevron = true, onClick = { m.open(Screen.Guide) })
            }
        }
        item { Group("Appearance") { Box(Modifier.padding(12.dp, 8.dp)) { Segmented(listOf("dark" to "Dark", "light" to "Light", "system" to "Match phone"), m.appearance, m::changeAppearance) } } }
        item { Group("Security", "Sprout asks for your fingerprint, face or phone PIN when you open it, and hides your numbers in the app switcher.") { Pref(Prefs.LOCK, "Lock Sprout") } }
        item {
            Group("Alerts", "Purchase alerts arrive when Sprout syncs with your bank.") {
                Pref(Prefs.PURCHASES, "New purchases")
                Pref(Prefs.BUDGETS, "Budget warnings (80% and 100%)")
                Pref(Prefs.RECAP, "Monthly recap on the 1st")
            }
        }
        item {
            Group("Quick cash and recap", "You can also hold the Sprout icon on your home screen and choose Log cash.") {
                FormRow("Log cash now", icon = Icons.Default.Payments, onClick = { m.open(Screen.QuickCash) })
                FormRow("See last month's recap", icon = Icons.Default.AutoAwesome, onClick = { m.open(Screen.Recap(Day.lastMonth())) })
            }
        }
        item { Group("Import", "Works with exports from most German banks and Wise.") { FormRow("Import a bank or Wise CSV", icon = Icons.Default.UploadFile, onClick = csv) } }
        item {
            Group("Your data", "Your data is only on this phone and isn't part of Google backups. Save a backup now and then, or a lost phone means lost history. Backups don't include your bank key.") {
                FormRow("Save a backup", icon = Icons.Default.Save, onClick = { m.skipNextLock = true; save.launch("Sprout backup ${Day.today}.json") })
                FormRow("Open a backup", icon = Icons.Default.Restore, onClick = { replace = true })
                FormRow("Erase everything on this phone", icon = Icons.Default.DeleteForever, color = pal.red, onClick = { erase = true })
            }
        }
    }
    if (erase) Confirm("Erase all of Sprout's data?", "Transactions, rules and the bank connection are deleted from this phone. This can't be undone.", "Erase everything", { erase = false }) { m.eraseEverything() }
    if (replace) Confirm("Replace what's in Sprout?", "Everything on this phone is replaced by the backup you choose.", "Choose backup", { replace = false }, restore)
    disconnect?.let { uid -> Confirm("Disconnect this account?", "Sprout stops reading it. The payments you already have stay.", "Disconnect", { disconnect = null }) { m.act("Disconnected") { removeAccount(uid) } } }
}

@Composable private fun Icon2(i: androidx.compose.ui.graphics.vector.ImageVector) = androidx.compose.material3.Icon(i, null, Modifier.size(21.dp), tint = pal.accent)
