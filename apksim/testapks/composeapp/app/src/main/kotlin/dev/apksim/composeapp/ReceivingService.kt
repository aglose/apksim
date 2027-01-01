package dev.apksim.composeapp

import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Binder
import android.os.IBinder

/** A service that registers 400 receivers and leaves them: the system unregisters them when it is destroyed. */
class ReceivingService : Service() {
  private class Ignoring : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = Unit
  }

  override fun onCreate() {
    repeat(400) { registerReceiver(Ignoring(), IntentFilter("dev.apksim.limits.S"), Context.RECEIVER_NOT_EXPORTED) }
  }

  override fun onBind(intent: Intent?): IBinder = Binder()

  override fun onDestroy() {
    destroyed++
  }

  companion object {
    @Volatile var destroyed = 0
  }
}
