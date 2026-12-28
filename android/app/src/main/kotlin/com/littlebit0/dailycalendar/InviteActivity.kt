package com.littlebit0.dailycalendar

import android.app.Activity
import android.content.Intent
import android.os.Bundle

/** Opens a friend invitation in the running [MainActivity], or starts it. */
class InviteActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Only the link: nothing else of an outside intent reaches the app.
        intent.data?.let { link ->
            startActivity(
                Intent(Intent.ACTION_VIEW, link, this, MainActivity::class.java).addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_CLEAR_TOP or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP,
                ),
            )
        }
        finish()
    }
}
