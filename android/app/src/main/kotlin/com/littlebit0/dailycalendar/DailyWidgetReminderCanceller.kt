package com.littlebit0.dailycalendar

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import com.dexterous.flutterlocalnotifications.ScheduledNotificationReceiver
import org.json.JSONArray
import java.time.LocalDateTime
import java.time.ZoneId
import kotlin.math.abs

/**
 * Cancels the pending reminders of an occurrence completed from the widget while
 * Flutter is not running (#1266). Flutter lists `[id, fireAtMs]` per occurrence in
 * the snapshot's `pendingReminders`; an id is cancelled only while
 * flutter_local_notifications still holds it for that same time, so a stale
 * snapshot never cancels a reminder that now belongs to another occurrence.
 * The app reschedules them when the completion is undone.
 */
object DailyWidgetReminderCanceller {
    // flutter_local_notifications' scheduled-notification cache (boot reschedule source).
    private const val CACHE_NAME = "scheduled_notifications"

    fun cancel(context: Context, eventId: String, occurrenceId: String?): Set<Int> {
        val key = occurrenceId?.takeIf { it.isNotBlank() } ?: eventId
        val targets = DailyAndroidWidgetStore.snapshot(context)
            ?.optJSONObject("pendingReminders")
            ?.optJSONArray(key)
            ?: return emptySet()
        val preferences = context.getSharedPreferences(CACHE_NAME, Context.MODE_PRIVATE)
        val cache = runCatching { JSONArray(preferences.getString(CACHE_NAME, null) ?: "[]") }
            .getOrNull() ?: return emptySet()
        val ids = matchingIds(targets, cache)
        if (ids.isEmpty()) return ids
        val alarmManager = context.getSystemService(AlarmManager::class.java)
        for (id in ids) {
            val intent = Intent(context, ScheduledNotificationReceiver::class.java)
            PendingIntent.getBroadcast(
                context,
                id,
                intent,
                PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE,
            )?.let {
                alarmManager?.cancel(it)
                it.cancel()
            }
        }
        val remaining = JSONArray()
        for (index in 0 until cache.length()) {
            val entry = cache.optJSONObject(index) ?: continue
            if (entry.optInt("id") !in ids) remaining.put(entry)
        }
        preferences.edit().putString(CACHE_NAME, remaining.toString()).commit()
        return ids
    }

    internal fun matchingIds(targets: JSONArray, cache: JSONArray): Set<Int> {
        val scheduledAt = mutableMapOf<Int, Long>()
        for (index in 0 until cache.length()) {
            val entry = cache.optJSONObject(index) ?: continue
            if (!entry.has("id")) continue
            val at = runCatching {
                LocalDateTime.parse(entry.getString("scheduledDateTime"))
                    .atZone(ZoneId.of(entry.getString("timeZoneName")))
                    .toInstant()
                    .toEpochMilli()
            }.getOrNull() ?: continue
            scheduledAt[entry.getInt("id")] = at
        }
        val result = mutableSetOf<Int>()
        for (index in 0 until targets.length()) {
            val pair = targets.optJSONArray(index) ?: continue
            if (pair.length() != 2) continue
            val id = pair.optInt(0)
            val at = scheduledAt[id] ?: continue
            if (abs(at - pair.optLong(1)) < 2_000) result.add(id)
        }
        return result
    }
}
