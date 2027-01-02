package dev.apksim.composeapp

import android.app.Activity
import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Bundle
import android.os.SystemClock
import android.view.Gravity
import android.widget.TextView

/**
 * apksim://alarms: how often each alarm set in onCreate has fired. "elapsed" is on the elapsedRealtime clock, the others
 * on the wall clock (RTC): "soon" in a second, set again from another context (which replaces it), "repeat" hourly since
 * three and a half hours ago and "epoch" hourly since 1970 (the times missed are one alarm), "cancelled" cancelled from
 * another context. "order" lists the alarms set for 10, 40, 30 and 20 minutes from now as they fire.
 */
class AlarmsActivity : Activity() {
  private val fired = linkedMapOf("elapsed" to 0, "soon" to 0, "repeat" to 0, "epoch" to 0, "cancelled" to 0)
  private val minutes = listOf(10, 40, 30, 20)
  private var order = "order:"
  private lateinit var text: TextView
  private val receiver = object : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
      val name = intent.getStringExtra("name")!!
      if (name in fired) fired[name] = fired.getValue(name) + 1 else order += " $name"
      show()
    }
  }

  private fun operation(name: String) = PendingIntent.getBroadcast(this, name.hashCode(),
    Intent("dev.apksim.composeapp.ALARM").setPackage(packageName).putExtra("name", name), PendingIntent.FLAG_IMMUTABLE)

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    text = TextView(this).apply { textSize = 18f; gravity = Gravity.CENTER }
    setContentView(text)
    show()
    registerReceiver(receiver, IntentFilter("dev.apksim.composeapp.ALARM"), Context.RECEIVER_NOT_EXPORTED)
    val alarms = getSystemService(AlarmManager::class.java)
    val others = createConfigurationContext(resources.configuration).getSystemService(AlarmManager::class.java)
    val now = System.currentTimeMillis()
    alarms.set(AlarmManager.ELAPSED_REALTIME, SystemClock.elapsedRealtime() + 1000, operation("elapsed"))
    alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, now + 1000, operation("soon"))
    others.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, now + 1000, operation("soon"))
    alarms.setRepeating(AlarmManager.RTC, now - 7 * AlarmManager.INTERVAL_HALF_HOUR, AlarmManager.INTERVAL_HOUR, operation("repeat"))
    alarms.setInexactRepeating(AlarmManager.RTC, 0, AlarmManager.INTERVAL_HOUR, operation("epoch"))
    alarms.set(AlarmManager.RTC, now + 1000, operation("cancelled"))
    others.cancel(operation("cancelled"))
    minutes.forEach { alarms.set(AlarmManager.RTC, now + it * 60_000L, operation("$it")) }
  }

  override fun onDestroy() {
    val alarms = getSystemService(AlarmManager::class.java)
    (fired.keys + minutes.map { "$it" }).forEach { alarms.cancel(operation(it)) }
    unregisterReceiver(receiver)
    super.onDestroy()
  }

  private fun show() {
    text.text = fired.entries.joinToString(" ") { "${it.key}: ${it.value}" } + " $order"
  }
}
