package dev.apksim.composeapp

import android.app.Activity
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothSocket
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.graphics.Color
import android.os.Bundle
import android.view.Gravity
import android.widget.LinearLayout
import android.widget.TextView
import java.io.IOException
import java.util.UUID
import kotlin.concurrent.thread

/**
 * apksim://bluetooth: the Bluetooth adapter as an app sees it ("bluetooth: on, scanner yes"), the ACTION_STATE_CHANGED
 * broadcasts received since the screen opened ("broadcasts: TURNING_OFF OFF"), and the features an app checks first
 * ("features: bluetooth yes, ble yes"). scripts/adb-check.py switches it with `svc bluetooth` and reads these lines.
 * `?serial=ADDR` also opens a serial-port socket to that device, says hello and shows what comes back ("serial: 616263",
 * then "serial: closed"): scripts/bluetooth-check.py plays the device.
 */
class BluetoothActivity : Activity() {
  private lateinit var state: TextView
  private lateinit var broadcasts: TextView
  private val seen = mutableListOf<String>()
  private var socket: BluetoothSocket? = null

  private val receiver = object : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
      seen += name(intent.getIntExtra(BluetoothAdapter.EXTRA_STATE, -1))
      show()
    }
  }

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    // White on the blue: a changed line must differ by more than a replay's per-channel delta (docs/replay.md
    // "Divergence"), which the theme's dark text on this background did not (scripts/pr-evidence-check.py).
    state = TextView(this).apply { textSize = 20f; setTextColor(Color.WHITE) }
    broadcasts = TextView(this).apply { textSize = 20f; setTextColor(Color.WHITE) }
    val features = TextView(this).apply {
      textSize = 20f
      setTextColor(Color.WHITE)
      text = "features: bluetooth ${yes(PackageManager.FEATURE_BLUETOOTH)}, ble ${yes(PackageManager.FEATURE_BLUETOOTH_LE)}"
    }
    val serial = TextView(this).apply { textSize = 20f; setTextColor(Color.WHITE) }
    setContentView(LinearLayout(this).apply {
      orientation = LinearLayout.VERTICAL
      gravity = Gravity.CENTER
      setBackgroundColor(Color.rgb(0x20, 0x40, 0x80))
      addView(state)
      addView(broadcasts)
      addView(features)
      addView(serial)
    })
    intent.data?.getQueryParameter("serial")?.let { address ->
      thread { talk(address) { said -> runOnUiThread { serial.text = "serial: $said" } } }
    }
    registerReceiver(receiver, IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED), RECEIVER_EXPORTED)
    // apksim://bluetooth?disable=1: the app turns Bluetooth off itself (deprecated; apksim allows it at any target).
    // It needs BLUETOOTH_CONNECT, which a device and apksim both enforce.
    if (savedInstanceState == null && intent.data?.getQueryParameter("disable") == "1") {
      try {
        @Suppress("DEPRECATION", "MissingPermission")
        getSystemService(BluetoothManager::class.java)?.adapter?.disable()
      } catch (e: SecurityException) {
        seen += "denied"
      }
    }
    show()
  }

  override fun onDestroy() {
    unregisterReceiver(receiver)
    socket?.close()
    super.onDestroy()
  }

  @Suppress("MissingPermission")
  private fun talk(address: String, say: (String) -> Unit) {
    try {
      val device = getSystemService(BluetoothManager::class.java).adapter.getRemoteDevice(address)
      val s = device.createRfcommSocketToServiceRecord(SERIAL_PORT).also { socket = it }
      s.connect()
      say("connected")
      s.outputStream.write("hello".toByteArray())
      val buffer = ByteArray(64)
      while (true) {
        val n = s.inputStream.read(buffer)
        if (n < 0) break
        say(buffer.take(n).joinToString("") { "%02x".format(it) })
      }
      say("closed")
    } catch (e: IOException) {
      say(if (socket?.isConnected == true) "closed" else "refused")
    }
  }

  private fun show() {
    val adapter = getSystemService(BluetoothManager::class.java)?.adapter
    state.text = if (adapter == null) "bluetooth: no adapter"
    else "bluetooth: ${if (adapter.isEnabled) "on" else "off"}, scanner ${if (adapter.bluetoothLeScanner != null) "yes" else "no"}"
    broadcasts.text = "broadcasts: ${if (seen.isEmpty()) "none" else seen.joinToString(" ")}"
  }

  private fun yes(feature: String) = if (packageManager.hasSystemFeature(feature)) "yes" else "no"

  companion object {
    private val SERIAL_PORT = UUID.fromString("00001101-0000-1000-8000-00805f9b34fb")

    fun name(state: Int) = when (state) {
      BluetoothAdapter.STATE_OFF -> "OFF"
      BluetoothAdapter.STATE_TURNING_ON -> "TURNING_ON"
      BluetoothAdapter.STATE_ON -> "ON"
      BluetoothAdapter.STATE_TURNING_OFF -> "TURNING_OFF"
      else -> "state$state"
    }
  }
}

/** In the manifest, as an app that starts something when headphones connect has one (ClassicBluetoothTest). */
class HeadphonesReceiver : BroadcastReceiver() {
  override fun onReceive(context: Context, intent: Intent) {
    val device = intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE, BluetoothDevice::class.java)
    seen += "${intent.action!!.substringAfterLast('.')} ${device?.address}"
  }

  companion object {
    val seen = java.util.concurrent.CopyOnWriteArrayList<String>()
  }
}
