package com.littlebit0.dailycalendar

import android.app.NotificationManager
import android.content.ActivityNotFoundException
import android.content.ContextWrapper
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class DailyNotificationSettingsTest {
    /** Records what was opened; screens in [missing] do not exist on the device. */
    private class Screens(private val missing: Set<String> = emptySet()) :
        ContextWrapper(RuntimeEnvironment.getApplication()) {
        val opened = mutableListOf<Intent>()
        override fun startActivity(intent: Intent) {
            if (intent.action in missing) throw ActivityNotFoundException()
            opened += intent
        }
    }

    @Test fun opensTheAppNotificationSettingsWhetherNotificationsAreOnOrOff() {
        val manager = RuntimeEnvironment.getApplication().getSystemService(NotificationManager::class.java)
        for (enabled in listOf(true, false)) {
            shadowOf(manager).setNotificationsEnabled(enabled)
            val screens = Screens()
            assertTrue(openAppNotificationSettings(screens, 35))
            val intent = screens.opened.single()
            assertEquals(Settings.ACTION_APP_NOTIFICATION_SETTINGS, intent.action)
            assertEquals(screens.packageName, intent.getStringExtra(Settings.EXTRA_APP_PACKAGE))
        }
    }

    @Test fun android7AndAFailedScreenOpenTheAppDetails() {
        for ((screens, sdk) in listOf(Screens() to 25, Screens(setOf(Settings.ACTION_APP_NOTIFICATION_SETTINGS)) to 35)) {
            assertTrue(openAppNotificationSettings(screens, sdk))
            val intent = screens.opened.single()
            assertEquals(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, intent.action)
            assertEquals(Uri.parse("package:${screens.packageName}"), intent.data)
        }
    }

    @Test fun reportsWhenNeitherScreenOpens() {
        val screens = Screens(setOf(Settings.ACTION_APP_NOTIFICATION_SETTINGS, Settings.ACTION_APPLICATION_DETAILS_SETTINGS))
        assertFalse(openAppNotificationSettings(screens, 35))
    }
}
