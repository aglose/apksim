package dev.apksim.composeapp

import android.bluetooth.BluetoothDevice
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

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
