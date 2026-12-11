package local.sprout.budget.data

import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.OffsetDateTime
import java.time.YearMonth
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import java.time.temporal.IsoFields
import java.time.temporal.TemporalAdjusters
import java.util.Locale

/** Calendar days as "yyyy-MM-dd" strings, Monday-first weeks, in the phone's time zone. */
object Day {
    /** Tests set this so results don't depend on the real date. */
    var fixedToday: String? = null
    val today: String get() = fixedToday ?: LocalDate.now().toString()
    val thisMonth: String get() = today.take(7)

    fun date(s: String): LocalDate? = runCatching { LocalDate.parse(s.take(10)) }.getOrNull()
    fun add(s: String, days: Int): String = date(s)?.plusDays(days.toLong())?.toString() ?: s
    fun between(a: String, b: String): Int {
        val x = date(a) ?: return 0
        val y = date(b) ?: return 0
        return ChronoUnit.DAYS.between(x, y).toInt()
    }

    /** Monday and Sunday of the week containing s. */
    fun week(s: String): Pair<String, String> {
        val d = date(s) ?: return s to s
        val monday = d.with(TemporalAdjusters.previousOrSame(DayOfWeek.MONDAY))
        return monday.toString() to monday.plusDays(6).toString()
    }

    fun isoWeek(s: String): String {
        val d = date(s) ?: return s
        return String.format(Locale.US, "%04d-W%02d", d.get(IsoFields.WEEK_BASED_YEAR), d.get(IsoFields.WEEK_OF_WEEK_BASED_YEAR))
    }

    fun monthBounds(month: String): Pair<String, String> {
        val m = runCatching { YearMonth.parse(month) }.getOrNull() ?: return "$month-01" to "$month-28"
        return m.atDay(1).toString() to m.atEndOfMonth().toString()
    }

    fun lastMonth(month: String = thisMonth): String = runCatching { YearMonth.parse(month).minusMonths(1).toString() }.getOrDefault(month)
    fun day(s: String): Int = s.takeLast(2).toIntOrNull() ?: 1

    private val stamp = Regex("""\b(?:(\d{2})[-.](\d{2})[-.](\d{4})|(\d{4})-(\d{2})-(\d{2}))T\d{2}:\d{2}""")

    /**
     * The day you actually paid. Card payments are booked 1-4 days later, but the bank's text often carries the
     * real time. Used when it's on, or up to 14 days before, the booking date.
     */
    fun purchase(raw: String, booked: String): String {
        val g = stamp.find(raw)?.groupValues ?: return booked
        val d = if (g[1].isNotEmpty()) "${g[3]}-${g[2]}-${g[1]}" else "${g[4]}-${g[5]}-${g[6]}"
        if (date(d) == null || date(booked) == null) return booked
        return if (between(d, booked) in 0..14) d else booked
    }

    private val stampFormat = DateTimeFormatter.ofPattern("yyyy-MM-dd'T'HH:mm:ss", Locale.US)
    fun nowStamp(): String = LocalDateTime.now().format(stampFormat)
    fun parseStamp(s: String): LocalDateTime? = runCatching { LocalDateTime.parse(s.take(19).replace(' ', 'T')) }.getOrNull()
    fun utcStamp(i: Instant): String = i.truncatedTo(ChronoUnit.SECONDS).atOffset(ZoneOffset.UTC).format(DateTimeFormatter.ISO_INSTANT)

    /** True when an access end like "2027-05-19T08:00:00.000000+00:00" is in the past. */
    fun expired(validUntil: String?): Boolean {
        if (validUntil.isNullOrEmpty()) return false
        val end = runCatching { OffsetDateTime.parse(validUntil).toInstant() }.getOrNull()
            ?: parseStamp(validUntil)?.toInstant(ZoneOffset.UTC) ?: return false
        return end.isBefore(Instant.now())
    }
}
