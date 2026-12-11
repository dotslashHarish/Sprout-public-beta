package local.sprout.budget.ui

import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.*
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.material3.Text
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import local.sprout.budget.data.*
import kotlin.math.*

class Slice(val id: String, val value: Double, val color: Color)

/** A donut whose slices sweep in. Tap one to open it. */
@Composable
fun Donut(items: List<Slice>, size: Dp, thickness: Dp, label: String, onPick: ((String) -> Unit)? = null, middle: @Composable () -> Unit = {}) {
    val grow = remember { Animatable(0f) }
    LaunchedEffect(Unit) { grow.animateTo(1f, tween(900, easing = Ease)) }
    val total = items.sumOf { it.value }.coerceAtLeast(0.0001)
    val pick by rememberUpdatedState(onPick)
    val current by rememberUpdatedState(items)
    Box(Modifier.size(size).semantics { contentDescription = label }, Alignment.Center) {
        Canvas(Modifier.fillMaxSize().pointerInput(Unit) {
            detectTapGestures { p ->
                val dx = p.x - this.size.width / 2f
                val dy = p.y - this.size.height / 2f
                if (hypot(dx, dy) < this.size.width / 2f - thickness.toPx() - 10.dp.toPx()) return@detectTapGestures    // only the ring counts
                val turn = (atan2(dx, -dy) / (2 * PI) + 1) % 1
                var at = 0.0
                val sum = current.sumOf { it.value }
                current.firstOrNull { at += it.value / sum; turn < at }?.let { pick?.invoke(it.id) }
            }
        }) {
            val w = thickness.toPx()
            var at = -90f
            for (s in items) {
                val sweep = (s.value / total * 360).toFloat() * grow.value
                val gap = if (items.size == 1) 0f else min(1.6f, sweep * 0.2f)
                drawArc(s.color, at + gap / 2, sweep - gap, false, Offset(w / 2, w / 2), Size(this.size.width - w, this.size.height - w), style = Stroke(w))
                at += sweep
            }
        }
        middle()
    }
}

/** One ring per kind of spending, closing as the budget is used. Red once it's over. */
@Composable
fun BudgetRings(rings: List<Triple<String, Double, Color>>) {
    val grow = remember { Animatable(0f) }
    LaunchedEffect(Unit) { grow.animateTo(1f, spring(0.72f, Spring.StiffnessLow)) }
    val label = rings.joinToString { "${it.first}: ${(it.second * 100).roundToInt()} percent of budget used" }
    val bad = pal.red
    Canvas(Modifier.size(104.dp).semantics { contentDescription = label }) {
        val w = 13.dp.toPx()
        rings.forEachIndexed { i, (_, f, c) ->
            val inset = i * (w + 4.dp.toPx()) + w / 2
            val tint = if (f > 1.0001) bad else c
            val s = Size(size.width - inset * 2, size.height - inset * 2)
            drawArc(tint.copy(alpha = 0.18f), 0f, 360f, false, Offset(inset, inset), s, style = Stroke(w))
            if (f > 0.001) drawArc(tint, -90f, 360 * (f.toFloat() * grow.value).coerceIn(0f, 1f), false, Offset(inset, inset), s, style = Stroke(w, cap = StrokeCap.Round))
        }
    }
}

/** Monthly spending as bars; tap one to open that month. */
@Composable
fun MonthBars(months: List<MonthTotal>, selected: String, onPick: (String) -> Unit) {
    val top = max(1.0, months.maxOfOrNull { it.spent } ?: 1.0)
    val list = rememberLazyListState(max(0, months.indexOfFirst { it.month == selected }))
    LazyRow(Modifier.fillMaxWidth().height(172.dp), list, horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.Bottom) {
        itemsIndexed(months, key = { _, m -> m.month }) { i, m ->
            val on = m.month == selected
            val h = remember { Animatable(0f) }
            LaunchedEffect(m.spent, top) { delay(40L * min(months.size - 1 - i, 8)); h.animateTo((m.spent / top).toFloat(), spring(0.72f, Spring.StiffnessLow)) }
            Column(Modifier.widthIn(min = 48.dp).fillMaxHeight().press("Show ${Dates.month(m.month)}") { onPick(m.month) }, Arrangement.Bottom, Alignment.CenterHorizontally) {
                T(Money.format(m.spent, true), size = 11.sp, weight = if (on) FontWeight.SemiBold else FontWeight.Normal, color = if (on) pal.text else pal.second, lines = 1)
                Spacer(Modifier.height(6.dp))
                Box(Modifier.width(34.dp).height((116 * h.value).coerceAtLeast(4f).dp).clip(RoundedCornerShape(5.dp)).background(pal.accent.copy(alpha = if (on) 1f else 0.3f)))
                Spacer(Modifier.height(6.dp))
                T(Dates.abbr(m.month), size = 12.sp, weight = if (on) FontWeight.Bold else FontWeight.Normal, color = if (on) pal.text else pal.second)
            }
        }
    }
}

/** Everyday spending so far this month, against last month. Drag along the line to see any day. */
@Composable
fun SpendLineCard() {
    val data = rememberData {
        fun totals(month: String, days: Int): List<Double> {
            val perDay = DoubleArray(days)
            monthTx(month).filter { Categorize.isEveryday(it.category) }.forEach { perDay[Day.day(it.date).coerceIn(1, days) - 1] -= it.amount }
            var sum = 0.0
            return perDay.map { sum += it; sum }
        }
        val last = Day.lastMonth()
        totals(Day.thisMonth, Day.day(Day.today)) to totals(last, Day.day(Day.monthBounds(last).second))
    } ?: return
    val (now, before) = data
    val days = max(28, max(now.size, before.size))
    var picked by remember { mutableStateOf<Int?>(null) }
    val drawn = remember { Animatable(0f) }
    LaunchedEffect(Unit) { drawn.animateTo(1f, tween(900, 200, Ease)) }
    val haptic = LocalHapticFeedback.current
    val day = picked ?: (now.size - 1)
    val future = day >= now.size
    val value = if (future) before.getOrElse(day) { before.last() } else now[day]
    val p = pal
    SCard("Everyday spending") {
        Column {
            T(Money.format(value), size = 32.sp, weight = FontWeight.Bold, color = if (future) p.second else p.text)
            val diff = value - before.getOrElse(day) { before.last() }
            Text(buildAnnotatedString {
                append("Day ${day + 1}")
                if (future) append(" of last month")
                else if (abs(diff) < 0.5) append(" · same as last month")
                else {
                    append(" · ")
                    withStyle(SpanStyle(if (diff < 0) p.accent else p.orange, fontWeight = FontWeight.SemiBold)) { append("${Money.format(abs(diff), true)} ${if (diff < 0) "less" else "more"}") }
                    append(" than last month")
                }
            }, color = p.second, fontSize = 14.sp)
        }
        val label = "Everyday spending this month: ${Money.format(now.last())}"
        Canvas(Modifier.fillMaxWidth().height(130.dp).semantics { contentDescription = label }.pointerInput(days) {
            fun at(x: Float) {
                val i = (x / (size.width / (days - 1f))).roundToInt().coerceIn(0, days - 1)
                if (i != picked) { picked = i; haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove) }
            }
            detectHorizontalDragGestures({ at(it.x) }, { picked = null }, { picked = null }) { c, _ -> at(c.position.x) }
        }) {
            val top = max(1.0, max(now.max(), before.max())) * 1.06
            val step = size.width / (days - 1)
            fun pt(i: Int, v: Double) = Offset(i * step, (size.height * (1 - max(0.0, v) / top)).toFloat())
            fun line(v: List<Double>) = smooth(v.mapIndexed { i, x -> pt(i, x) }, step)
            clipRect(right = size.width * drawn.value + 1) {
                drawPath(line(before), p.text.copy(alpha = 0.28f), style = Stroke(2.dp.toPx(), cap = StrokeCap.Round, pathEffect = PathEffect.dashPathEffect(floatArrayOf(2.dp.toPx(), 6.dp.toPx()))))
                drawPath(line(now).apply { lineTo((now.size - 1) * step, size.height); lineTo(0f, size.height); close() }, fadeDown(p.accent))
                drawPath(line(now), p.accent, style = Stroke(3.5.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))
            }
            if (picked != null) drawLine(p.text.copy(alpha = 0.2f), Offset(day * step, 0f), Offset(day * step, size.height), 1.dp.toPx())
            if (drawn.value > 0.95f) {
                drawCircle(p.card, 8.5.dp.toPx(), pt(day, value))
                drawCircle(if (future) p.second else p.accent, 6.dp.toPx(), pt(day, value))
            }
        }
        Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween) { listOf(1, days / 2, days).forEach { Small("$it") } }
    }
}

/** A smooth line that never dips below or overshoots the real numbers (monotone cubic). */
private fun smooth(pts: List<Offset>, step: Float) = Path().apply {
    moveTo(pts[0].x, pts[0].y)
    val slope = pts.zipWithNext { a, b -> (b.y - a.y) / step }
    val tan = pts.indices.map { i ->
        if (slope.isEmpty()) 0f else if (i == 0 || i == slope.size) slope[min(i, slope.size - 1)]
        else { val a = slope[i - 1]; val b = slope[i]; if (a * b <= 0) 0f else 2 * a * b / (a + b) }
    }
    slope.indices.forEach { i ->
        cubicTo(pts[i].x + step / 3, pts[i].y + tan[i] * step / 3, pts[i + 1].x - step / 3, pts[i + 1].y - tan[i + 1] * step / 3, pts[i + 1].x, pts[i + 1].y)
    }
}

// ---- The logo, and the launch animation ----

private fun leaf(big: Boolean) = Path().apply {
    if (big) { moveTo(32f, 31f); cubicTo(32f, 18f, 40f, 9f, 54f, 8f); cubicTo(55f, 22f, 46f, 31f, 32f, 31f) }
    else { moveTo(32f, 37f); cubicTo(22f, 37f, 14f, 31f, 13f, 20f); cubicTo(24f, 20f, 31f, 26f, 32f, 37f) }
    close()
}

@Composable
fun SproutLogo(size: Dp, stem: Float = 1f, small: Float = 1f, big: Float = 1f) = Canvas(Modifier.size(size)) {
    scale(this.size.width / 64, Offset.Zero) {
        if (stem > 0) drawLine(BrandDark, Offset(32f, 56f), Offset(32f, 56f - 25f * stem), 4.5f, StrokeCap.Round)
        withTransform({ scale(small, small, Offset(32f, 37f)); rotate(35 * (1 - small), Offset(32f, 37f)) }) { drawPath(leaf(false), BrandLight) }
        withTransform({ scale(big, big, Offset(32f, 31f)); rotate(-40 * (1 - big), Offset(32f, 31f)) }) { drawPath(leaf(true), Brand) }
    }
}

@Composable
fun Splash(onDone: () -> Unit) {
    val stem = remember { Animatable(0f) }
    val small = remember { Animatable(0f) }
    val big = remember { Animatable(0f) }
    val word = remember { Animatable(0f) }
    val out = remember { Animatable(1f) }
    LaunchedEffect(Unit) {
        launch { stem.animateTo(1f, tween(450)) }
        launch { delay(280); small.animateTo(1f, spring(0.6f, Spring.StiffnessLow)) }
        launch { delay(400); big.animateTo(1f, spring(0.6f, Spring.StiffnessLow)) }
        delay(500)
        word.animateTo(1f, tween(600))
        delay(250)
        out.animateTo(0f, tween(250))
        onDone()
    }
    Box(Modifier.fillMaxSize().alpha(out.value).background(pal.bg).pointerInput(Unit) {}, Alignment.Center) {
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
            SproutLogo(110.dp, stem.value, small.value, big.value)
            T("Sprout", Modifier.alpha(word.value), 34.sp, FontWeight.Bold)
            Small("Watch your money grow", Modifier.alpha(word.value))
        }
    }
}

/** A short burst of confetti, only for rare wins like a bill being fully paid back. */
@Composable
fun Confetti(trigger: Int) {
    val t = remember { Animatable(0f) }
    val first = remember { trigger }
    LaunchedEffect(trigger) { if (trigger != first) { t.snapTo(0f); t.animateTo(2.8f, tween(2800, easing = LinearEasing)); t.snapTo(0f) } }
    if (t.value == 0f) return
    val colors = pal.run { listOf(accent, sky, orange, pink, amber, violet) }
    Canvas(Modifier.fillMaxSize()) {
        fun rnd(i: Int, k: Double): Float { val v = sin(i * 12.9898 + k * 78.233) * 43758.5453; return (v - floor(v)).toFloat() }
        val s = t.value
        for (i in 0 until 110) {
            val angle = -PI.toFloat() / 2 + (rnd(i, 1.0) - 0.5f) * 2
            val speed = size.height * (0.55f + rnd(i, 2.0) * 0.75f)
            val drag = (1 - exp(-2.2f * s)) / 2.2f
            val x = size.width / 2 + cos(angle) * speed * drag + sin(s * 3 + rnd(i, 3.0) * 6) * 10.dp.toPx()
            val y = size.height * 0.62f + sin(angle) * speed * drag + 190.dp.toPx() * s * s
            withTransform({ translate(x, y); rotate((rnd(i, 4.0) * 360 + s * (rnd(i, 5.0) - 0.5f) * 700), Offset.Zero); scale(1f, cos(s * (5 + rnd(i, 6.0) * 6)), Offset.Zero) }) {
                drawRoundRect(colors[i % colors.size], Offset(-4.dp.toPx(), -6.dp.toPx()), Size(8.dp.toPx(), 12.dp.toPx()), androidx.compose.ui.geometry.CornerRadius(2.dp.toPx()),
                    alpha = ((2.5f - s) / 0.7f).coerceIn(0f, 1f))
            }
        }
    }
}
