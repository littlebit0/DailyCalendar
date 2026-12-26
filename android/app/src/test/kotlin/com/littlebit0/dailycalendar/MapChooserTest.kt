package com.littlebit0.dailycalendar

import android.app.Activity
import android.app.AlertDialog
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** #1539: with both map apps installed the dialog must list them. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28])
class MapChooserTest {
    private val picked = mutableListOf<Int>()
    private var cancelled = 0

    private fun show(location: String): AlertDialog {
        val activity = Robolectric.buildActivity(Activity::class.java).setup().get()
        return MainActivity.mapChooser(
            activity,
            "Open in Maps: $location",
            listOf("카카오맵", "네이버지도"),
            onSelected = { picked += it },
            onCancelled = { cancelled++ },
        ).also { it.show() }
    }

    @Test fun addressAndBothAppsAreShownAndTheChosenOneIsReported() {
        val dialog = show("서울 종로구 홍지문2길 20")
        assertEquals("Open in Maps: 서울 종로구 홍지문2길 20", shadowOf(dialog).title.toString())
        // Robolectric reports a dialog without a message as "".
        assertEquals("", shadowOf(dialog).message.toString())
        assertEquals(listOf("카카오맵", "네이버지도"), List(dialog.listView.count) { dialog.listView.getItemAtPosition(it) })
        shadowOf(dialog).clickOnItem(1)
        assertEquals(listOf(1), picked)
        assertEquals(0, cancelled)
    }

    @Test fun closingWithoutAChoiceIsReportedOnce() {
        show("서울역").cancel()
        shadowOf(android.os.Looper.getMainLooper()).idle()
        assertEquals(emptyList<Int>(), picked)
        assertEquals(1, cancelled)
    }
}
