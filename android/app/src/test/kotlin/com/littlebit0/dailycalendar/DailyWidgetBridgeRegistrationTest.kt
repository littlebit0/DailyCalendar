package com.littlebit0.dailycalendar

import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import java.nio.ByteBuffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** #1353: an activity destroyed late must not end the newer one's connection. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28])
class DailyWidgetBridgeRegistrationTest {
    private class Messenger : BinaryMessenger {
        var handler: BinaryMessenger.BinaryMessageHandler? = null
        var sent = 0

        override fun send(channel: String, message: ByteBuffer?) {
            sent++
        }

        override fun send(
            channel: String,
            message: ByteBuffer?,
            callback: BinaryMessenger.BinaryReply?,
        ) {
            sent++
        }

        override fun setMessageHandler(
            channel: String,
            handler: BinaryMessenger.BinaryMessageHandler?,
        ) {
            this.handler = handler
        }
    }

    private fun register(messenger: Messenger) =
        DailyAndroidWidgetBridge.register(RuntimeEnvironment.getApplication(), messenger)

    private fun notifyDart() {
        DailyAndroidWidgetBridge.notifyTodoActionsChanged()
        shadowOf(Looper.getMainLooper()).idle()
    }

    @Test fun destroyingThePreviousActivityKeepsTheNewConnection() {
        val previous = Messenger()
        val current = Messenger()
        val previousChannel = register(previous)
        val currentChannel = register(current)

        DailyAndroidWidgetBridge.unregister(previousChannel)
        notifyDart()
        assertNotNull(current.handler)
        assertNull(previous.handler)
        assertEquals(1, current.sent)
        assertEquals(0, previous.sent)

        DailyAndroidWidgetBridge.unregister(currentChannel)
    }

    @Test fun destroyingTheOnlyActivityEndsTheConnection() {
        val only = Messenger()
        val channel = register(only)
        DailyAndroidWidgetBridge.unregister(channel)
        notifyDart()
        assertNull(only.handler)
        assertEquals(0, only.sent)
        // An activity that never registered changes nothing.
        DailyAndroidWidgetBridge.unregister(null)
    }

    @Test fun destroyingFirstThenRegisteringConnectsTheNewActivity() {
        DailyAndroidWidgetBridge.unregister(register(Messenger()))
        val current = Messenger()
        val channel = register(current)
        notifyDart()
        assertNotNull(current.handler)
        assertEquals(1, current.sent)
        DailyAndroidWidgetBridge.unregister(channel)
    }
}
