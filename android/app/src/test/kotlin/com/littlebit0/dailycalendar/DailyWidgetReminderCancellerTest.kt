package com.littlebit0.dailycalendar

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import com.dexterous.flutterlocalnotifications.ScheduledNotificationReceiver
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import java.time.LocalDateTime
import java.time.ZoneId

/** #1266: a widget completion cancels the occurrence's pending reminders natively. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28])
class DailyWidgetReminderCancellerTest {
    private val zone = ZoneId.of("Asia/Seoul")
    private val first = LocalDateTime.of(2030, 1, 2, 9, 0)
    private val second = LocalDateTime.of(2030, 1, 3, 9, 0)

    private fun millis(time: LocalDateTime) = time.atZone(zone).toInstant().toEpochMilli()

    private fun cached(id: Int, time: LocalDateTime) = JSONObject()
        .put("id", id)
        .put("scheduledDateTime", time.toString())
        .put("timeZoneName", zone.id)

    private fun pendingIntent(context: Context, id: Int, flags: Int) = PendingIntent.getBroadcast(
        context,
        id,
        Intent(context, ScheduledNotificationReceiver::class.java),
        flags or PendingIntent.FLAG_IMMUTABLE,
    )

    @Test fun cancelsOnlyRemindersStillPendingForTheCompletedOccurrence() {
        val context: Context = RuntimeEnvironment.getApplication()
        val occurrence = "series@2030-01-02T09:00:00.000"
        val snapshot = mapOf(
            "generatedAt" to 1, "themeMode" to "light", "monthDays" to emptyList<Any>(),
            "todayEvents" to emptyList<Any>(), "ddays" to emptyList<Any>(),
            "pendingReminders" to mapOf(
                // -6 was recorded for this occurrence but now fires for the next one.
                occurrence to listOf(listOf(-5, millis(first)), listOf(-6, millis(first))),
                "other" to listOf(listOf(-7, millis(second))),
            ),
        )
        DailyAndroidWidgetStore.updateSnapshot(context, snapshot)
        val cache = JSONArray().put(cached(-5, first)).put(cached(-6, second)).put(cached(-7, second))
        context.getSharedPreferences("scheduled_notifications", Context.MODE_PRIVATE).edit()
            .putString("scheduled_notifications", cache.toString()).commit()
        val alarmManager = context.getSystemService(AlarmManager::class.java)
        for (id in listOf(-5, -6, -7)) {
            alarmManager.set(AlarmManager.RTC_WAKEUP, millis(first), pendingIntent(context, id, PendingIntent.FLAG_UPDATE_CURRENT))
        }

        val cancelled = DailyWidgetReminderCanceller.cancel(context, "series", occurrence)

        assertEquals(setOf(-5), cancelled)
        assertNull(pendingIntent(context, -5, PendingIntent.FLAG_NO_CREATE))
        assertNotNull(pendingIntent(context, -6, PendingIntent.FLAG_NO_CREATE))
        assertNotNull(pendingIntent(context, -7, PendingIntent.FLAG_NO_CREATE))
        val remaining = JSONArray(
            context.getSharedPreferences("scheduled_notifications", Context.MODE_PRIVATE)
                .getString("scheduled_notifications", null),
        )
        assertEquals(listOf(-6, -7), (0 until remaining.length()).map { remaining.getJSONObject(it).getInt("id") })
    }

    @Test fun missingSnapshotEntryCancelsNothing() {
        val context: Context = RuntimeEnvironment.getApplication()
        context.getSharedPreferences("daily_android_widgets", Context.MODE_PRIVATE).edit().clear().commit()
        assertEquals(emptySet<Int>(), DailyWidgetReminderCanceller.cancel(context, "single", null))
    }

    /** #1351: without the app running, the widget also cancels the event's system alarms. */
    @Test fun completionCancelsOnlyThatEventsAlarms() {
        val context: Context = RuntimeEnvironment.getApplication()
        val store = context.getSharedPreferences("daily_event_alarms", Context.MODE_PRIVATE)
        store.edit().clear().commit()
        // Nothing is listed in the snapshot's pendingReminders.
        DailyAndroidWidgetStore.updateSnapshot(context, mapOf(
            "generatedAt" to 1L, "themeMode" to "light", "monthDays" to emptyList<Any>(),
            "todayEvents" to listOf(mapOf("id" to "one", "title" to "One", "completed" to false)),
            "ddays" to emptyList<Any>(),
        ))
        val now = System.currentTimeMillis()
        val done = listOf(60_000L, 120_000L).map { DailyAlarm("one", "One", "", now + it, 10) }
        val other = DailyAlarm("two", "Two", "", now + 60_000, 10)
        val snoozed = DailyAlarm("three", "Three", "", now + 60_000, 10, now - 60_000)
        (done + other + snoozed).forEach { DailyAlarmScheduler.schedule(context, it) }

        DailyWidgetActionReceiver().onReceive(context, DailyWidgetActionReceiver.toggleFillInIntent("one", false))
        assertEquals(2, DailyAlarmScheduler.alarms(context, "one").size)

        DailyWidgetActionReceiver().onReceive(context, DailyWidgetActionReceiver.toggleFillInIntent("one", true))

        assertEquals(emptyList<DailyAlarm>(), DailyAlarmScheduler.alarms(context, "one"))
        assertEquals(other, DailyAlarmScheduler.read(context, other.id))
        assertEquals(snoozed, DailyAlarmScheduler.read(context, snoozed.id))
        assertEquals(2, org.robolectric.Shadows.shadowOf(context.getSystemService(AlarmManager::class.java)).scheduledAlarms.size)
    }
}
