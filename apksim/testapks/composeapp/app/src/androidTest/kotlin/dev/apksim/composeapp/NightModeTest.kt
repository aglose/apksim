package dev.apksim.composeapp

import android.app.UiModeManager
import android.content.Context
import android.content.res.Configuration
import android.provider.Settings
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/** The night mode of a device that nobody changed: its setting, UiModeManager and the app's resources say the same. */
@RunWith(AndroidJUnit4::class)
class NightModeTest {
  private val context = InstrumentationRegistry.getInstrumentation().targetContext

  private fun isNight(c: Configuration) = c.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES

  private fun agrees(): Boolean {
    val night = Settings.Secure.getInt(context.contentResolver, "ui_night_mode", UiModeManager.MODE_NIGHT_NO) == UiModeManager.MODE_NIGHT_YES
    assertEquals("UiModeManager", night, (context.getSystemService(Context.UI_MODE_SERVICE) as UiModeManager).nightMode == UiModeManager.MODE_NIGHT_YES)
    assertEquals("the application", night, isNight(context.resources.configuration))
    ActivityScenario.launch(EditTextActivity::class.java).use { scenario ->
      scenario.onActivity { assertEquals("the activity", night, isNight(it.resources.configuration)) }
    }
    return night
  }

  @Test
  fun theSettingIsTheConfigurations() {
    agrees()
  }

  /** AI glasses' own screen is dark. CI runs this one with `--device glasses -e device glasses`; otherwise it is skipped. */
  @Test
  fun glassesAreDark() {
    assumeTrue("run with -e device glasses", InstrumentationRegistry.getArguments().getString("device") == "glasses")
    assertEquals(true, agrees())
  }
}
