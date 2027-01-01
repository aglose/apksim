package dev.apksim.composeapp

import android.app.Activity
import android.os.Bundle
import android.view.Gravity
import android.widget.TextView

/**
 * apksim://injected: an Activity with no default no-arg constructor, instantiated by [ComposeAppComponentFactory]
 * (issue 867: resizing the window or recreating must go through AppComponentFactory instead of calling `<init>()`).
 */
class InjectedActivity(val injectedTag: String) : Activity() {
  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    instances++
    setContentView(TextView(this).apply {
      textSize = 18f
      gravity = Gravity.CENTER
      text = "injected: $injectedTag (instances $instances, intent=${intent?.dataString ?: "none"})"
    })
  }

  companion object {
    var instances = 0
  }
}
