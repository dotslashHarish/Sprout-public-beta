package local.sprout.budget

import android.Manifest
import android.content.Intent
import android.graphics.Color as AColor
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import androidx.activity.SystemBarStyle
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricManager.Authenticators.BIOMETRIC_WEAK
import androidx.biometric.BiometricManager.Authenticators.DEVICE_CREDENTIAL
import androidx.biometric.BiometricPrompt
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.List
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import kotlinx.coroutines.delay
import local.sprout.budget.data.Day
import local.sprout.budget.ui.*

class MainActivity : FragmentActivity() {
    companion object {
        const val RECAP = "local.sprout.RECAP"
        const val LOG_CASH = "local.sprout.LOG_CASH"
    }

    private val model: AppModel by viewModels()
    private val askNotifications = registerForActivityResult(ActivityResultContracts.RequestPermission()) {}
    private var prompting = false

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        // Hide your numbers in the app switcher.
        if (Build.VERSION.SDK_INT >= 33) setRecentsScreenshotEnabled(false) else window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        if (state == null) handle(intent)
        scheduleBackgroundWork(this)
        setContent {
            val dark = when (model.appearance) { "light" -> false; "system" -> isSystemInDarkTheme(); else -> true }
            LaunchedEffect(dark) {
                val style = if (dark) SystemBarStyle.dark(AColor.TRANSPARENT) else SystemBarStyle.light(AColor.TRANSPARENT, AColor.TRANSPARENT)
                enableEdgeToEdge(style, style)
            }
            CompositionLocalProvider(LocalModel provides model) { SproutTheme(model.appearance) { Root() } }
        }
    }

    override fun onNewIntent(intent: Intent) { super.onNewIntent(intent); handle(intent) }

    private fun handle(i: Intent?) {
        if (!model.isSetUp) return
        when (i?.action) {
            LOG_CASH -> model.open(Screen.QuickCash)
            RECAP -> model.open(Screen.Recap(Day.lastMonth()))
        }
    }

    override fun onStart() {
        super.onStart()
        model.skipNextLock = false
        model.opened()
    }

    override fun onStop() {
        super.onStop()
        // Locks whenever you leave, except for a file picker or the PIN screen Sprout opened itself.
        if (!isChangingConfigurations && !model.skipNextLock && !prompting && Prefs.on(this, Prefs.LOCK)) model.locked = true
    }

    fun unlock() {
        if (prompting) return
        val allowed = BIOMETRIC_WEAK or DEVICE_CREDENTIAL
        val can = BiometricManager.from(this).canAuthenticate(allowed)
        // A phone without any screen lock has nothing to check against.
        if (can == BiometricManager.BIOMETRIC_ERROR_NONE_ENROLLED || can == BiometricManager.BIOMETRIC_ERROR_NO_HARDWARE) {
            val km = getSystemService(android.app.KeyguardManager::class.java)
            if (!km.isDeviceSecure) { model.locked = false; return }
        }
        prompting = true
        BiometricPrompt(this, ContextCompat.getMainExecutor(this), object : BiometricPrompt.AuthenticationCallback() {
            override fun onAuthenticationSucceeded(r: BiometricPrompt.AuthenticationResult) { prompting = false; model.locked = false }
            override fun onAuthenticationError(code: Int, text: CharSequence) { prompting = false }
        }).authenticate(BiometricPrompt.PromptInfo.Builder().setTitle("Unlock Sprout").setAllowedAuthenticators(allowed).build())
    }

    @Composable
    private fun Root() {
        val m = model
        var splash by remember { mutableStateOf(true) }
        Box(Modifier.fillMaxSize().background(pal.bg)) {
            if (!m.isSetUp) WelcomeScreen() else {
                LaunchedEffect(m.locked) {
                    if (!m.locked && Build.VERSION.SDK_INT >= 33 && !Notify.allowed(this@MainActivity)) askNotifications.launch(Manifest.permission.POST_NOTIFICATIONS)
                }
                Box(if (m.stack.isEmpty()) Modifier else Modifier.clearAndSetSemantics {}) { Tabs() }
                // Screens stay alive underneath, so a half-filled form is still there when you come back.
                m.stack.forEachIndexed { i, s -> key(s) { Layer(i == m.stack.size - 1) { Show(s) } } }
                BackHandler(m.stack.isNotEmpty()) { m.back() }
            }
            Confetti(m.celebrations)
            if (m.isSetUp) m.message?.let { text ->
                LaunchedEffect(text) { delay(4500); if (m.message == text) m.message = null }
                Box(Modifier.align(Alignment.BottomCenter).navigationBarsPadding().padding(horizontal = 24.dp).padding(bottom = 92.dp).clip(MaterialTheme.shapes.extraLarge).background(pal.text).padding(18.dp, 12.dp)) {
                    T(text, color = pal.bg, weight = FontWeight.Medium, size = 14.sp)
                }
            }
            if (splash) Splash { splash = false }
        }
        // Its own window, so it also covers menus and dialogs.
        if (m.isSetUp && m.locked && !splash) Dialog({}, DialogProperties(dismissOnBackPress = false, dismissOnClickOutside = false, usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
            Column(Modifier.fillMaxSize().background(pal.bg), Arrangement.spacedBy(18.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) {
                SproutLogo(72.dp)
                T("Sprout is locked", size = 20.sp, weight = FontWeight.SemiBold)
                InkButton("Unlock") { unlock() }
            }
            LaunchedEffect(Unit) { delay(150); unlock() }
        }
    }

    @Composable
    private fun Layer(top: Boolean, content: @Composable () -> Unit) {
        val x = remember { Animatable(0.25f) }
        LaunchedEffect(Unit) { x.animateTo(0f, tween(260, easing = Ease)) }
        Box(Modifier.fillMaxSize().graphicsLayer { translationX = size.width * x.value; alpha = 1 - x.value * 3 }.pointerInput(Unit) {}
            .then(if (top) Modifier else Modifier.clearAndSetSemantics {})) { content() }
    }

    @Composable
    private fun Tabs() {
        val m = model
        val tabs = listOf("Overview" to Icons.Default.GridView, "Payments" to Icons.AutoMirrored.Filled.List, "Insights" to Icons.Default.BarChart, "Budget" to Icons.Default.PieChart, "Cash" to Icons.Default.Payments)
        Column(Modifier.fillMaxSize()) {
            Box(Modifier.weight(1f).consumeWindowInsets(WindowInsets.navigationBars)) {
                when (m.tab) { 0 -> OverviewTab(); 1 -> TransactionsTab(); 2 -> InsightsTab(); 3 -> BudgetTab(); else -> CashTab() }
            }
            NavigationBar(containerColor = pal.card) {
                tabs.forEachIndexed { i, (label, icon) ->
                    NavigationBarItem(m.tab == i, { m.tab = i }, { Icon(icon, null) }, label = { T(label, size = 12.sp, lines = 1) },
                        colors = NavigationBarItemDefaults.colors(selectedIconColor = pal.accent, selectedTextColor = pal.accent, indicatorColor = pal.accent.copy(alpha = 0.16f)))
                }
            }
        }
        BackHandler(m.tab != 0 && m.stack.isEmpty()) { m.tab = 0 }
    }
}
