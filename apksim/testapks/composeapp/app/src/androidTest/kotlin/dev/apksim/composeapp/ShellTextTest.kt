package dev.apksim.composeapp

import android.os.ParcelFileDescriptor
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

/** UiAutomation.executeShellCommand runs a program with the words of the line: no shell reads them, so # begins no comment. */
@RunWith(AndroidJUnit4::class)
class ShellTextTest {
  private fun shell(command: String): String {
    val pfd = InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand(command)
    return ParcelFileDescriptor.AutoCloseInputStream(pfd).use { it.readBytes().decodeToString() }.trim()
  }

  @Test
  fun aHashIsText() {
    shell("setprop debug.apksim.hash #FF0000")
    assertEquals("#FF0000", shell("getprop debug.apksim.hash"))
  }
}
