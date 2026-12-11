package local.sprout.budget

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import local.sprout.budget.data.Alert
import local.sprout.budget.data.syncIfDue
import local.sprout.budget.data.takeAlerts
import java.time.DayOfWeek
import java.time.Duration
import java.time.LocalDate
import java.time.LocalDateTime
import java.util.concurrent.TimeUnit

object Notify {
    private const val CHANNEL = "alerts"

    fun allowed(c: Context) = Build.VERSION.SDK_INT < 33 ||
        ContextCompat.checkSelfPermission(c, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED

    @Suppress("MissingPermission")  // checked by allowed()
    fun post(c: Context, a: Alert, recap: Boolean = false) {
        if (!allowed(c)) return
        c.getSystemService(NotificationManager::class.java)
            .createNotificationChannel(NotificationChannel(CHANNEL, "Spending alerts", NotificationManager.IMPORTANCE_DEFAULT))
        val open = Intent(c, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP).also { if (recap) it.action = MainActivity.RECAP }
        NotificationManagerCompat.from(c).notify(a.id.hashCode(), NotificationCompat.Builder(c, CHANNEL)
            .setSmallIcon(R.drawable.ic_leaf).setContentTitle(a.title).setContentText(a.body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(a.body))
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)      // amounts stay hidden on a locked phone
            .setContentIntent(PendingIntent.getActivity(c, if (recap) 1 else 0, open, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
            .setAutoCancel(true).build())
    }

    /** New purchases, and budgets passing 80% or 100%. */
    suspend fun alerts(c: Context) {
        val purchases = Prefs.on(c, Prefs.PURCHASES)
        val budgets = Prefs.on(c, Prefs.BUDGETS)
        Core.run(c) { takeAlerts(purchases, budgets) }.forEach { post(c, it) }
    }
}

/** Pulls new bank transactions about every 6 hours. */
class SyncWorker(c: Context, p: WorkerParameters) : CoroutineWorker(c, p) {
    override suspend fun doWork(): Result {
        if (Core.file(applicationContext).exists() && Core.run(applicationContext) { syncIfDue(5 * 60 + 30) }) Notify.alerts(applicationContext)
        return Result.success()
    }
}

/** 9:00 each morning: the week on Mondays, the month's recap on the 1st. */
class MorningWorker(c: Context, p: WorkerParameters) : CoroutineWorker(c, p) {
    override suspend fun doWork(): Result {
        val c = applicationContext
        if (!Core.file(c).exists()) return Result.success()
        val today = LocalDate.now()
        if (today.dayOfWeek == DayOfWeek.MONDAY) Notify.post(c, Alert("weekly", "Your week in Sprout", "See how last week went and your three challenges for this week."))
        if (today.dayOfMonth == 1 && Prefs.on(c, Prefs.RECAP)) Notify.post(c,
            Alert("recap", "Your month in Sprout", "Your recap is ready: what you spent, where it went and which budgets you kept."), recap = true)
        return Result.success()
    }
}

fun scheduleBackgroundWork(c: Context) {
    val wm = WorkManager.getInstance(c)
    wm.enqueueUniquePeriodicWork("sync", ExistingPeriodicWorkPolicy.KEEP, PeriodicWorkRequestBuilder<SyncWorker>(6, TimeUnit.HOURS)
        .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()).build())
    val now = LocalDateTime.now()
    val nine = now.toLocalDate().atTime(9, 0).let { if (it.isAfter(now)) it else it.plusDays(1) }
    wm.enqueueUniquePeriodicWork("morning", ExistingPeriodicWorkPolicy.KEEP, PeriodicWorkRequestBuilder<MorningWorker>(24, TimeUnit.HOURS)
        .setInitialDelay(Duration.between(now, nine).toMinutes(), TimeUnit.MINUTES).build())
}
