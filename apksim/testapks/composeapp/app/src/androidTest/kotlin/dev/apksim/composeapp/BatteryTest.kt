package dev.apksim.composeapp

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import android.os.ParcelFileDescriptor
import android.os.PowerManager
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.FixMethodOrder
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.MethodSorters

/** apksim's `battery` command: BatteryManager, the sticky broadcast, PowerManager and the broadcasts of a change agree. */
@RunWith(AndroidJUnit4::class)
@FixMethodOrder(MethodSorters.NAME_ASCENDING)
class BatteryTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val context = instrumentation.targetContext
  private val battery = context.getSystemService(BatteryManager::class.java)
  private val power = context.getSystemService(PowerManager::class.java)

  // The default engine starts unplugged, ART on mains, and there tests share a process.
  @Before
  fun fullAndUnplugged() {
    assumeTrue("the battery shell command is apksim's", shell("apksim battery").startsWith("battery: "))
    assertEquals("battery: 100%, unplugged, saver off", shell("apksim battery 100 unplugged saver off"))
  }

  private fun shell(command: String): String {
    val pfd = instrumentation.uiAutomation.executeShellCommand(command)
    return ParcelFileDescriptor.AutoCloseInputStream(pfd).use { it.readBytes().decodeToString().trim() }
  }

  /** ART's shell throws what the default engine's answers. */
  private fun refusal(command: String) = try { shell(command) } catch (e: java.io.IOException) { "error: " + e.message }

  private fun sticky() = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))!!

  /** The broadcasts of [actions] that arrive while [block] runs, by their last word. */
  private fun heard(vararg actions: String, block: () -> Unit): List<String> {
    val heard = mutableListOf<String>()
    val receiver = object : BroadcastReceiver() {
      override fun onReceive(c: Context, i: Intent) { heard += i.action!!.substringAfterLast('.') }
    }
    context.registerReceiver(receiver, IntentFilter().apply { actions.forEach(::addAction) }, Context.RECEIVER_NOT_EXPORTED)
    try {
      block()
      instrumentation.waitForIdleSync()
    } finally {
      context.unregisterReceiver(receiver)
    }
    return heard
  }

  @Test
  fun a_levelAndChargerReachTheManagerAndTheStickyBroadcast() {
    assertEquals("battery: 42%, usb, saver off", shell("apksim battery 42 usb"))
    assertEquals(42, battery.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY))
    assertTrue(battery.isCharging)
    val b = sticky()
    assertEquals(42, b.getIntExtra(BatteryManager.EXTRA_LEVEL, -1))
    assertEquals(BatteryManager.BATTERY_PLUGGED_USB, b.getIntExtra(BatteryManager.EXTRA_PLUGGED, -1))
    assertEquals(BatteryManager.BATTERY_STATUS_CHARGING, b.getIntExtra(BatteryManager.EXTRA_STATUS, -1))
    shell("apksim battery 100")
    assertEquals(BatteryManager.BATTERY_STATUS_FULL, battery.getIntProperty(BatteryManager.BATTERY_PROPERTY_STATUS))
    shell("apksim battery unplugged")
    assertFalse(battery.isCharging)
  }

  @Test
  fun b_fullAndUnplugged() {
    assertEquals(100, battery.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY))
    assertFalse(battery.isCharging)
  }

  @Test
  fun c_aChangeSendsWhatBatteryServiceSends() {
    val actions = arrayOf(
      Intent.ACTION_POWER_CONNECTED, Intent.ACTION_POWER_DISCONNECTED, Intent.ACTION_BATTERY_LOW, Intent.ACTION_BATTERY_OKAY,
    )
    assertEquals(
      listOf("BATTERY_LOW", "ACTION_POWER_CONNECTED", "ACTION_POWER_DISCONNECTED", "BATTERY_LOW", "BATTERY_OKAY"),
      heard(*actions) {
        shell("apksim battery 16")
        shell("apksim battery 15")
        shell("apksim battery 9") // still low: said once
        shell("apksim battery ac")
        assertFalse(sticky().getBooleanExtra(BatteryManager.EXTRA_BATTERY_LOW, true))
        shell("apksim battery unplugged") // low again
        assertTrue(sticky().getBooleanExtra(BatteryManager.EXTRA_BATTERY_LOW, false))
        shell("apksim battery 19")
        shell("apksim battery 20")
      },
    )
  }

  @Test
  fun d_batterySaver() {
    assertEquals(listOf("POWER_SAVE_MODE_CHANGED"), heard(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED) {
      shell("apksim battery saver on")
      assertTrue(power.isPowerSaveMode)
      shell("apksim battery 50 saver on") // no change of the saver
    })
    shell("apksim battery ac") // a charger ends it
    assertFalse(power.isPowerSaveMode)
    assertTrue(refusal("apksim battery saver on").startsWith("error: "))
    assertFalse(power.isPowerSaveMode)
  }

  @Test
  fun e_aBadWordChangesNothing() {
    for (bad in listOf("101", "-1", "5 saver", "5 solar")) {
      assertTrue(bad, refusal("apksim battery $bad").startsWith("error: usage"))
    }
    assertEquals("battery: 100%, unplugged, saver off", shell("apksim battery"))
  }
}
