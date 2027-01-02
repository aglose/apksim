package dev.apksim.composeapp

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Handler
import android.os.Looper
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Two broadcasts sent back to back to one receiver registered at run time are both delivered, plain or ordered, as on
 * a device (issue 452: Robolectric kept one PendingResult on the receiver, so the second delivery threw "Broadcast
 * already finished" and ended the app). Passes on an emulator too.
 */
@RunWith(AndroidJUnit4::class)
class BroadcastQueueTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val context: Context = instrumentation.targetContext

  private fun twice(action: String, sticky: Boolean = false, send: (Context, Intent) -> Unit) {
    val got = ArrayList<String>()
    val receiver = object : BroadcastReceiver() {
      override fun onReceive(c: Context, i: Intent) { if (i.action == action) got += i.getStringExtra("n") ?: "?" }
    }
    val filter = IntentFilter(action)
    if (sticky) filter.addAction(Intent.ACTION_BATTERY_CHANGED)
    context.registerReceiver(receiver, filter, null, Handler(Looper.getMainLooper()), Context.RECEIVER_EXPORTED)
    try {
      instrumentation.runOnMainSync {
        send(context, Intent(action).setPackage(context.packageName).putExtra("n", "1"))
        send(context, Intent(action).setPackage(context.packageName).putExtra("n", "2"))
      }
      val deadline = System.currentTimeMillis() + 10_000
      while (got.size < 2 && System.currentTimeMillis() < deadline) {
        instrumentation.waitForIdleSync()
        Thread.sleep(20)
      }
      assertEquals(listOf("1", "2"), got.toList())
    } finally {
      context.unregisterReceiver(receiver)
    }
  }

  @Test fun twoPlainBroadcastsAreBothDelivered() = twice("dev.apksim.testapp.QUEUE_PLAIN") { c, i -> c.sendBroadcast(i) }

  @Test fun twoOrderedBroadcastsAreBothDelivered() = twice("dev.apksim.testapp.QUEUE_ORDERED") { c, i -> c.sendOrderedBroadcast(i, null) }

  private fun withResultReceiver(action: String, sticky: Boolean, plainFirst: Boolean) {
    val finals = ArrayList<String>()
    val last = object : BroadcastReceiver() {
      override fun onReceive(c: Context, i: Intent) { finals += i.getStringExtra("n") ?: "?" }
    }
    var sent = 0
    twice(action, sticky) { c, i ->
      if (plainFirst && sent++ == 0) c.sendBroadcast(i)
      else c.sendOrderedBroadcast(i, null, last, Handler(Looper.getMainLooper()), 0, null, null)
    }
    val want = if (plainFirst) listOf("2") else listOf("1", "2")
    val deadline = System.currentTimeMillis() + 10_000
    while (finals.size < want.size && System.currentTimeMillis() < deadline) {
      instrumentation.waitForIdleSync()
      Thread.sleep(20)
    }
    assertEquals(want, finals.toList())
  }

  /** A sticky broadcast handed over at registration must not shift the results of later deliveries. */
  @Test fun orderedBroadcastsAfterAStickyOneReachTheirResultReceivers() =
    withResultReceiver("dev.apksim.testapp.QUEUE_STICKY", sticky = true, plainFirst = false)

  /** A plain broadcast queued ahead of an ordered one must not take the ordered one's result. */
  @Test fun aPlainBroadcastAheadOfAnOrderedOneLeavesItsResultAlone() =
    withResultReceiver("dev.apksim.testapp.QUEUE_MIXED", sticky = false, plainFirst = true)

  /** An explicit broadcast is only its component's, whatever filters its action matches. An ordered one still ends. */
  @Test fun anExplicitBroadcastReachesOnlyItsComponent() {
    val action = "dev.apksim.testapp.QUEUE_EXPLICIT"
    val got = java.util.Collections.synchronizedList(ArrayList<String>())
    val main = Handler(Looper.getMainLooper())
    val other = object : BroadcastReceiver() {
      override fun onReceive(c: Context, i: Intent) { got += "other" }
    }
    val last = object : BroadcastReceiver() {
      override fun onReceive(c: Context, i: Intent) { got += "end" }
    }
    context.registerReceiver(other, IntentFilter(action), null, main, Context.RECEIVER_EXPORTED)
    try {
      val explicit = Intent(action).setClass(context, UpdatedReceiver::class.java)
      instrumentation.runOnMainSync {
        context.sendBroadcast(explicit)
        context.sendOrderedBroadcast(explicit, null, last, main, 0, null, null)
      }
      val deadline = System.currentTimeMillis() + 10_000
      while (got.isEmpty() && System.currentTimeMillis() < deadline) {
        instrumentation.waitForIdleSync()
        Thread.sleep(20)
      }
      instrumentation.waitForIdleSync()
      assertEquals(listOf("end"), got.toList())
    } finally {
      context.unregisterReceiver(other)
    }
  }
}
