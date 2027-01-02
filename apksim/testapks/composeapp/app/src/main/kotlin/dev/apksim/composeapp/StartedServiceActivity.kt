package dev.apksim.composeapp

import android.app.Activity
import android.app.Service
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Binder
import android.os.Bundle
import android.os.IBinder
import android.widget.TextView

/**
 * apksim://started-service: a screen binds a service, starts it to outlive the screen, unbinds, binds again, has it stop
 * itself and unbinds, as a player or a workout tracker does. Then the same with no time between the calls, stopService, and a service that
 * starts itself again as it is destroyed. The text is what the one service was called with: the second
 * binding brings no call, because the first onUnbind returned false.
 */
class StartedServiceActivity : Activity() {
  private val connection = object : ServiceConnection {
    override fun onServiceConnected(name: ComponentName, service: IBinder) {}
    override fun onServiceDisconnected(name: ComponentName) {}
  }

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    StartedService.calls.clear()
    val status = TextView(this).apply { textSize = 18f }
    setContentView(status)
    val service = Intent(this, StartedService::class.java)
    val steps = listOf(
      { bindService(service, connection, Context.BIND_AUTO_CREATE) },
      { startService(service) },
      { unbindService(connection) },
      { bindService(service, connection, Context.BIND_AUTO_CREATE) },
      { startService(Intent(service).setAction("stop")) },
      { StartedService.calls.add("still bound") },
      { unbindService(connection) },
      { status.text = "started service: ${StartedService.calls.joinToString()}" },
      {
        StartedService.calls.clear()
        startService(service)
        bindService(service, connection, Context.BIND_AUTO_CREATE)
      },
      {
        startService(service)
        unbindService(connection)
      },
      { bindService(service, connection, Context.BIND_AUTO_CREATE) },
      { StartedService.calls.add("was started ${stopService(service)}, ${stopService(Intent(this, UploadService::class.java))}") },
      { unbindService(connection) },
      { status.text = "at once: ${StartedService.calls.joinToString()}" },
      {
        StartedService.calls.clear()
        startService(Intent(service).setAction("again"))
      },
      { startService(Intent(service).setAction("stop")) },
      { StartedService.calls.add("was started ${stopService(service)}, ${stopService(service)}") },
      { status.text = "again: ${StartedService.calls.joinToString()}" },
    )
    steps.forEachIndexed { i, step -> status.postDelayed({ step() }, 700L * i) }
  }
}

class StartedService : Service() {
  private var again = false

  override fun onCreate() = note("create")

  override fun onBind(intent: Intent?): IBinder {
    note("bind")
    return Binder()
  }

  override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
    if (intent?.action == "stop") {
      note("stop")
      stopSelf()
    } else {
      again = intent?.action == "again"
      note("start")
    }
    return START_NOT_STICKY
  }

  override fun onUnbind(intent: Intent?): Boolean {
    note("unbind")
    return false
  }

  override fun onDestroy() {
    note("destroy")
    if (again) startService(Intent(this, StartedService::class.java))
  }

  private fun note(call: String) {
    calls += call
  }

  companion object {
    val calls = mutableListOf<String>()
  }
}
