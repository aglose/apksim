package dev.apksim.watchface

import android.app.Activity
import android.os.Bundle
import android.view.Gravity
import android.widget.TextView

/** An app in front of the watch face, which the watch keeps meanwhile. */
class FrontActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(TextView(this).apply {
            text = "In front"
            gravity = Gravity.CENTER
        })
    }
}
