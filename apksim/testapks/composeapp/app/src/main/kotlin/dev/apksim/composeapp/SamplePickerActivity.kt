package dev.apksim.composeapp

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView

/**
 * A picker of this app's own, for ACTION_PICK of a type no other app has: an app that answers requests for files itself,
 * as a gallery or a file manager does. The request comes from [CrossAppActivity] or from another app (the peer).
 */
class SamplePickerActivity : Activity() {
  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    val pad = (32 * resources.displayMetrics.density).toInt()
    setContentView(LinearLayout(this).apply {
      orientation = LinearLayout.VERTICAL
      setPadding(pad, 3 * pad, pad, pad)
      addView(TextView(context).apply { text = "The app's own picker" })
      addView(Button(context).apply {
        text = "Choose the sample"
        setOnClickListener {
          setResult(RESULT_OK, Intent().setData(Uri.parse("content://$packageName.sample/1")))
          finish()
        }
      })
    })
  }

  companion object {
    const val TYPE = "image/vnd.apksim.sample"
  }
}
