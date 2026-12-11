package local.sprout.budget.ui

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import local.sprout.budget.AppModel
import local.sprout.budget.data.Categorize
import local.sprout.budget.data.Day
import local.sprout.budget.data.Engine
import local.sprout.budget.data.round0
import java.time.LocalDate
import java.time.YearMonth
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.abs

// Sprout's look, taken from the iPhone app: black with dark grey cards, and colour where it means something.

class Palette(val dark: Boolean) {
    private fun c(light: Long, dark: Long) = Color(if (this.dark) dark else light)
    val bg = c(0xFFF2F2F7, 0xFF000000)
    val card = c(0xFFFFFFFF, 0xFF1C1C1E)
    val raised = c(0xFFF2F2F7, 0xFF2C2C2E)
    val text = c(0xFF000000, 0xFFFFFFFF)
    val second = c(0xFF6A6A70, 0xFFA0A0A7)
    val faint = text.copy(alpha = 0.08f)
    val accent = c(0xFF1A9E3F, 0xFF30D158)
    val orange = c(0xFFEA580C, 0xFFFB923C)
    val violet = c(0xFF7C3AED, 0xFFA78BFA)
    val pink = c(0xFFDB2777, 0xFFF472B6)
    val amber = c(0xFFD97706, 0xFFFBBF24)
    val red = c(0xFFDC2626, 0xFFF87171)
    val sky = c(0xFF0284C7, 0xFF38BDF8)

    /** Colours for stores, in an order where neighbours stay easy to tell apart. */
    val slots = listOf(c(0xFF0A7AFF, 0xFF0A84FF), c(0xFFF58A00, 0xFFFF9F0A), c(0xFFD81E80, 0xFFF0379B), c(0xFF28B445, 0xFF32D74B),
        c(0xFF9A3FEB, 0xFFA34DFF), c(0xFF12A5B8, 0xFF2CC9D9), c(0xFFEBB800, 0xFFFFDE3B))

    fun style(category: String): Pair<Color, ImageVector> = when (category) {
        "housing" -> c(0xFF0A7AFF, 0xFF0A84FF) to Icons.Default.Home
        "groceries" -> c(0xFF28B445, 0xFF32D74B) to Icons.Default.ShoppingCart
        "drugstore" -> c(0xFFF58BBF, 0xFFFF9ECF) to Icons.Default.Sanitizer
        "transport" -> c(0xFF7585F2, 0xFFA3B1FF) to Icons.Default.Tram
        "uni" -> c(0xFFA0723A, 0xFFBD8E57) to Icons.Default.School
        "insurance" -> c(0xFF12A5B8, 0xFF2CC9D9) to Icons.Default.Shield
        "health" -> c(0xFFE5352C, 0xFFFF4B42) to Icons.Default.Favorite
        "phone" -> c(0xFF3CCDB4, 0xFF9CF5E0) to Icons.Default.PhoneAndroid
        "dining" -> c(0xFFF58A00, 0xFFFF9F0A) to Icons.Default.Restaurant
        "fun" -> c(0xFFEBB800, 0xFFFFDE3B) to Icons.Default.MusicNote
        "shopping" -> c(0xFFD81E80, 0xFFF0379B) to Icons.Default.ShoppingBag
        "subs" -> c(0xFF9A3FEB, 0xFFA34DFF) to Icons.Default.Repeat
        "savings" -> accent to Icons.Default.Eco
        "pending" -> c(0xFFABABB2, 0xFFC9C9CE) to Icons.Default.Schedule
        "cashout" -> Color.Gray to Icons.Default.Payments
        "friends" -> accent to Icons.Default.Group
        "income" -> accent to Icons.Default.SouthWest
        else -> Color.Gray to Icons.Default.GridView
    }
}

val BrandDark = Color(0xFF15803D)
val Brand = Color(0xFF22C55E)
val BrandLight = Color(0xFF4ADE80)

val LocalPalette = staticCompositionLocalOf { Palette(true) }
val LocalModel = staticCompositionLocalOf<AppModel> { error("no model") }
val pal: Palette @Composable get() = LocalPalette.current
val CardShape = RoundedCornerShape(24.dp)
val Ease = CubicBezierEasing(0.22f, 0.75f, 0.25f, 1f)

@Composable
fun SproutTheme(appearance: String, content: @Composable () -> Unit) {
    val dark = when (appearance) { "light" -> false; "system" -> isSystemInDarkTheme(); else -> true }
    val p = remember(dark) { Palette(dark) }
    val scheme = (if (dark) darkColorScheme() else lightColorScheme()).copy(
        primary = p.accent, onPrimary = if (dark) Color.Black else Color.White, background = p.bg, onBackground = p.text, surface = p.bg, onSurface = p.text,
        surfaceVariant = p.raised, onSurfaceVariant = p.second, surfaceContainer = p.card, surfaceContainerHigh = p.card, surfaceContainerHighest = p.raised,
        surfaceContainerLow = p.card, secondaryContainer = p.accent.copy(alpha = 0.2f), onSecondaryContainer = p.accent, error = p.red, outline = p.second)
    CompositionLocalProvider(LocalPalette provides p) {
        MaterialTheme(colorScheme = scheme) { CompositionLocalProvider(LocalContentColor provides p.text, content = content) }
    }
}

object Money {
    fun format(v: Double, whole: Boolean = false): String {
        val x = if (whole) round0(v) else round0(v * 100) / 100
        return (if (x < 0) "-" else "") + "€" + String.format(Locale.US, if (whole) "%,.0f" else "%,.2f", abs(x))
    }
}

object Dates {
    private fun f(p: String) = DateTimeFormatter.ofPattern(p, Locale.UK)
    private val short = f("d MMM"); private val long = f("EEEE d MMMM"); private val month = f("MMMM yyyy"); private val abbr = f("MMM")
    fun short(s: String) = Day.date(s)?.format(short) ?: s
    fun long(s: String) = Day.date(s)?.let { it.format(long) + if (it.year == LocalDate.now().year) "" else " ${it.year}" } ?: s
    fun month(m: String): String = runCatching { YearMonth.parse(m).format(month) }.getOrDefault(m)
    fun abbr(m: String): String = runCatching { YearMonth.parse(m).format(abbr) }.getOrDefault(m)
}

/** Loads something from the engine, and again whenever the data or a key changes. */
@Composable
fun <T> rememberData(vararg keys: Any?, load: suspend Engine.() -> T): T? {
    val m = LocalModel.current
    return produceState<T?>(null, m.version, *keys) { value = m.engine(load) }.value
}

// ---- Text ----

@Composable
fun T(text: String, modifier: Modifier = Modifier, size: TextUnit = 15.sp, weight: FontWeight = FontWeight.Normal, color: Color = LocalContentColor.current,
      lines: Int = Int.MAX_VALUE, align: TextAlign? = null) =
    Text(text, modifier, color = color, fontSize = size, fontWeight = weight, maxLines = lines, overflow = TextOverflow.Ellipsis, textAlign = align, lineHeight = size * 1.3f)

@Composable fun Small(text: String, modifier: Modifier = Modifier, color: Color = pal.second, lines: Int = Int.MAX_VALUE, align: TextAlign? = null) =
    T(text, modifier, 12.5.sp, color = color, lines = lines, align = align)

/** An amount that counts up when it appears, and on when it changes. */
@Composable
fun RollingMoney(value: Double, size: TextUnit, whole: Boolean = false, color: Color = LocalContentColor.current) {
    val shown = remember { Animatable(0f) }
    LaunchedEffect(value) { shown.animateTo(value.toFloat(), tween(800, easing = Ease)) }
    val text = if (shown.isRunning) Money.format(shown.value.toDouble(), whole) else Money.format(if (shown.value == value.toFloat()) value else 0.0, whole)
    val label = Money.format(value, whole)
    Text(text, Modifier.semantics { contentDescription = label }, color = color, fontSize = size, fontWeight = FontWeight.Bold, maxLines = 1, softWrap = false,
        style = TextStyle(fontFeatureSettings = "tnum"))
}

// ---- Building blocks ----

@Composable
fun SCard(title: String? = null, trailing: String? = null, modifier: Modifier = Modifier, padding: Dp = 18.dp, content: @Composable ColumnScope.() -> Unit) {
    Column(modifier.fillMaxWidth().clip(CardShape).background(pal.card).padding(padding), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        if (title != null) Row(verticalAlignment = Alignment.CenterVertically) {
            T(title, Modifier.weight(1f).semantics { heading() }, 17.sp, FontWeight.SemiBold)
            if (trailing != null) Small(trailing)
        }
        content()
    }
}

/** Anything tappable presses down a little. */
@Composable
fun Modifier.press(label: String? = null, enabled: Boolean = true, onClick: () -> Unit): Modifier {
    val source = remember { MutableInteractionSource() }
    val down by source.collectIsPressedAsState()
    val s by animateFloatAsState(if (down) 0.97f else 1f, label = "press")
    return this.scale(s).clickable(source, ripple(), enabled, label, Role.Button, onClick)
}

@Composable
fun Meter(fraction: Double, tint: Color = pal.accent, height: Dp = 6.dp) {
    val f = remember { Animatable(0f) }
    LaunchedEffect(fraction) { f.animateTo(fraction.coerceIn(0.0, 1.0).toFloat(), tween(800, easing = Ease)) }
    Box(Modifier.fillMaxWidth().height(height).clip(CircleShape).background(pal.faint)) {
        Box(Modifier.fillMaxHeight().fillMaxWidth(f.value).clip(CircleShape).background(tint))
    }
}

@Composable
fun TintIcon(icon: ImageVector, color: Color, size: Dp = 34.dp, round: Boolean = true) =
    Box(Modifier.size(size).clip(if (round) CircleShape else RoundedCornerShape(size * 0.3f)).background(color.copy(alpha = 0.16f)), Alignment.Center) {
        Icon(icon, null, Modifier.size(size * 0.54f), tint = color)
    }

@Composable fun CategoryIcon(category: String, size: Dp = 34.dp) = pal.style(category).let { (c, i) -> TintIcon(i, c, size, round = false) }

private val logos = LOGO_RULES.map { (p, res) -> Regex(p, RegexOption.IGNORE_CASE) to res }
private fun logo(store: String, raw: String): Int? = listOf(store, raw).filter { it.isNotEmpty() }
    .firstNotNullOfOrNull { text -> logos.firstOrNull { it.first.containsMatchIn(text) }?.second }

/** A store's logo, or its category's icon. */
@Composable
fun StoreMark(store: String, category: String, size: Dp = 36.dp, raw: String = "") {
    val res = remember(store, raw) { logo(store, raw) }
    if (res == null) CategoryIcon(category, size)
    else Box(Modifier.size(size).clip(RoundedCornerShape(size * 0.28f)).background(Color.White).padding(size * 0.12f)) {
        Image(painterResource(res), null, Modifier.fillMaxSize())
    }
}

@Composable
fun Pill(text: String, strong: Boolean = false) =
    Text(text, Modifier.clip(CircleShape).background(if (strong) pal.text else pal.faint).padding(horizontal = 8.dp, vertical = 3.dp),
        color = if (strong) pal.bg else pal.text, fontSize = 11.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)

@Composable
fun InkButton(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, onClick: () -> Unit) =
    Button(onClick, modifier.heightIn(min = 48.dp), enabled, RoundedCornerShape(14.dp),
        ButtonDefaults.buttonColors(pal.text, pal.bg, pal.text.copy(alpha = 0.25f), pal.bg)) { T(text, size = 16.sp, weight = FontWeight.SemiBold) }

@Composable fun Chevron() = Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, Modifier.size(18.dp), tint = pal.second)

@Composable fun Line(start: Dp = 0.dp) = HorizontalDivider(Modifier.padding(start = start), color = pal.faint)

/** A row with an icon, two lines of text and something on the right. */
@Composable
fun RowItem(title: String, sub: String? = null, modifier: Modifier = Modifier, icon: @Composable () -> Unit = {}, end: @Composable () -> Unit = {}) =
    Row(modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        icon()
        Column(Modifier.weight(1f)) {
            T(title, weight = FontWeight.Medium, lines = 1)
            if (sub != null) Small(sub, lines = 2)
        }
        end()
    }

@Composable
fun Segmented(options: List<Pair<String, String>>, selected: String, onPick: (String) -> Unit) =
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(pal.raised).padding(3.dp)) {
        options.forEach { (id, label) ->
            val on = id == selected
            Box(Modifier.weight(1f).heightIn(min = 42.dp).clip(RoundedCornerShape(11.dp)).background(if (on) pal.text.copy(alpha = 0.16f) else Color.Transparent)
                .clickable(role = Role.RadioButton) { onPick(id) }.semantics { this.contentDescription = label + if (on) ", selected" else "" }, Alignment.Center) {
                T(label, size = 14.sp, weight = if (on) FontWeight.SemiBold else FontWeight.Normal, lines = 1)
            }
        }
    }

// ---- Forms ----

/** A titled group of rows, like a settings section. */
@Composable
fun Group(title: String? = null, footer: String? = null, error: String? = null, content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxWidth()) {
        if (title != null) T(title, Modifier.padding(start = 16.dp, bottom = 6.dp).semantics { heading() }, 13.sp, FontWeight.SemiBold, pal.second)
        Column(Modifier.fillMaxWidth().clip(CardShape).background(pal.card).padding(vertical = 4.dp), content = content)
        (error ?: footer)?.let { Small(it, Modifier.padding(start = 16.dp, end = 16.dp, top = 6.dp), if (error != null) pal.red else pal.second) }
    }
}

@Composable
fun FormRow(label: String, value: String? = null, icon: ImageVector? = null, color: Color = LocalContentColor.current, chevron: Boolean = false,
            enabled: Boolean = true, onClick: (() -> Unit)? = null, end: @Composable RowScope.() -> Unit = {}) =
    Row(Modifier.fillMaxWidth().let { if (onClick != null) it.clickable(enabled, role = Role.Button, onClick = onClick) else it }
        .heightIn(min = 50.dp).padding(horizontal = 16.dp, vertical = 8.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        val c = if (enabled) color else pal.second
        if (icon != null) Icon(icon, null, Modifier.size(21.dp), tint = if (color == LocalContentColor.current) pal.accent else c)
        T(label, Modifier.weight(1f), 16.sp, color = c)
        if (value != null) T(value, size = 15.sp, color = pal.second, lines = 2, align = TextAlign.End, modifier = Modifier.widthIn(max = 200.dp))
        end()
        if (chevron) Chevron()
    }

@Composable
fun ToggleRow(label: String, on: Boolean, onChange: (Boolean) -> Unit) =
    FormRow(label, onClick = { onChange(!on) }) {
        Switch(on, null, colors = SwitchDefaults.colors(checkedTrackColor = pal.accent, checkedThumbColor = Color.White))
    }

@Composable
fun Field(value: String, onChange: (String) -> Unit, hint: String, modifier: Modifier = Modifier, number: Boolean = false, end: Boolean = false, size: TextUnit = 16.sp, enabled: Boolean = true) =
    BasicTextField(value, onChange, modifier.semantics { contentDescription = hint }, enabled = enabled, singleLine = true, cursorBrush = SolidColor(pal.accent),
        textStyle = TextStyle(pal.text, size, textAlign = if (end) TextAlign.End else TextAlign.Start),
        keyboardOptions = KeyboardOptions(keyboardType = if (number) KeyboardType.Decimal else KeyboardType.Text),
        decorationBox = { inner ->
            Box(contentAlignment = if (end) Alignment.CenterEnd else Alignment.CenterStart) {
                if (value.isEmpty()) T(hint, size = size, color = pal.second, lines = 1)
                inner()
            }
        })

@Composable
fun TextRow(value: String, onChange: (String) -> Unit, hint: String) =
    Box(Modifier.fillMaxWidth().heightIn(min = 50.dp).padding(horizontal = 16.dp), Alignment.CenterStart) { Field(value, onChange, hint, Modifier.fillMaxWidth().padding(vertical = 14.dp)) }

@Composable
fun AmountRow(label: String, value: String, onChange: (String) -> Unit) =
    FormRow(label) { T("€", size = 16.sp, color = pal.second); Field(value, onChange, "0.00", Modifier.width(90.dp).padding(vertical = 8.dp), number = true, end = true) }

/** A row that opens a menu of choices. */
@Composable
fun PickRow(label: String, options: List<Pair<String, String>>, selected: String, onPick: (String) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        FormRow(label, options.firstOrNull { it.first == selected }?.second ?: "Choose", onClick = { open = true }) {
            Icon(Icons.Default.UnfoldMore, null, Modifier.size(18.dp), tint = pal.second)
        }
        DropdownMenu(open, { open = false }, containerColor = pal.raised) {
            options.forEach { (id, name) ->
                DropdownMenuItem({ T(name, weight = if (id == selected) FontWeight.SemiBold else FontWeight.Normal) }, { open = false; onPick(id) })
            }
        }
    }
}

@Composable
fun StepRow(label: String, value: Int, range: IntRange, onChange: (Int) -> Unit) = FormRow(label) {
    FilledTonalIconButton({ onChange(value - 1) }, enabled = value > range.first) { Icon(Icons.Default.Remove, "Fewer") }
    FilledTonalIconButton({ onChange(value + 1) }, enabled = value < range.last) { Icon(Icons.Default.Add, "More") }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DateRow(date: String, onChange: (String) -> Unit) {
    var open by remember { mutableStateOf(false) }
    FormRow("Date", Dates.long(date), onClick = { open = true })
    if (open) {
        val ms = 86_400_000L
        val today = LocalDate.now().toEpochDay() * ms
        val st = rememberDatePickerState((Day.date(date) ?: LocalDate.now()).toEpochDay() * ms, selectableDates = object : SelectableDates {
            override fun isSelectableDate(utcTimeMillis: Long) = utcTimeMillis <= today
        })
        DatePickerDialog({ open = false }, { TextButton({ st.selectedDateMillis?.let { onChange(LocalDate.ofEpochDay(it / ms).toString()) }; open = false }) { Text("Done") } }) { DatePicker(st) }
    }
}

@Composable
fun Confirm(title: String, text: String, yes: String, onClose: () -> Unit, onYes: () -> Unit) =
    AlertDialog(onClose, { TextButton({ onClose(); onYes() }) { Text(yes, color = pal.red) } }, dismissButton = { TextButton(onClose) { Text("Cancel") } },
        title = { Text(title) }, text = { Text(text) })

val spendingChoices = Categorize.choices.filter { Categorize.isSpending(it.id) }.map { it.id to it.label }
val allChoices = Categorize.choices.map { it.id to it.label }

// ---- Pages ----

/** A scrolling page. Tabs have a big title; pages opened on top have a back arrow. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun Page(title: String, onBack: (() -> Unit)? = null, refresh: Boolean = false, state: LazyListState = rememberLazyListState(),
         action: @Composable RowScope.() -> Unit = {}, content: LazyListScope.() -> Unit) {
    val m = LocalModel.current
    Column(Modifier.fillMaxSize().background(pal.bg).statusBarsPadding().imePadding()) {
        Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(start = if (onBack == null) 20.dp else 4.dp, end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            if (onBack != null) IconButton(onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back") }
            T(title, Modifier.weight(1f).semantics { heading() }, if (onBack == null) 30.sp else 19.sp, if (onBack == null) FontWeight.Bold else FontWeight.SemiBold, lines = 1)
            action()
        }
        val list = @Composable {
            LazyColumn(Modifier.fillMaxSize(), state, PaddingValues(16.dp, 8.dp, 16.dp, 32.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                content()
                if (onBack != null) item { Spacer(Modifier.navigationBarsPadding()) }
            }
        }
        if (refresh) PullToRefreshBox(m.syncing, { m.pullToRefresh() }, Modifier.fillMaxSize()) { list() } else list()
    }
}

@Composable fun SaveAction(text: String, enabled: Boolean, onClick: () -> Unit) =
    TextButton(onClick, enabled = enabled) { T(text, size = 16.sp, weight = FontWeight.SemiBold, color = if (enabled) pal.accent else pal.second) }

fun fadeDown(c: Color) = Brush.verticalGradient(listOf(c.copy(alpha = 0.28f), c.copy(alpha = 0f)))
