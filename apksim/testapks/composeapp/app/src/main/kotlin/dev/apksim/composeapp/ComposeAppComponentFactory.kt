package dev.apksim.composeapp

import android.app.Activity
import android.app.AppComponentFactory
import android.content.Intent
import androidx.annotation.RequiresApi

/**
 * Instantiates [InjectedActivity] through its non-empty constructor (issue 867: constructor-injected activities
 * have no default no-arg constructor and must be created via AppComponentFactory on launch, configuration changes
 * and recreate).
 */
@RequiresApi(28)
class ComposeAppComponentFactory : AppComponentFactory() {
  override fun instantiateActivity(cl: ClassLoader, className: String, intent: Intent?): Activity {
    if (className == InjectedActivity::class.java.name) {
      return InjectedActivity(INJECTED_TAG)
    }
    return super.instantiateActivity(cl, className, intent)
  }

  companion object {
    const val INJECTED_TAG = "from-factory"
  }
}
