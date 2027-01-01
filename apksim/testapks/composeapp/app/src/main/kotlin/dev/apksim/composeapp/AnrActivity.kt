package dev.apksim.composeapp

import android.os.Handler
import android.os.Looper
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp

/**
 * apksim://anr?kind=sleep|spin&ms=N: the main thread stops answering 600 ms after the screen opens (the first frame is
 * long out by then), for N ms (default 60000), as an app that blocks on a lock or a network call there does. `sleep`
 * parks it in Thread.sleep, `spin` burns the CPU in a loop; both end by themselves, so a short `ms` checks that a
 * stall below the watchdog's limit is not an ANR (`--anr-timeout`, docs/exit-statuses.md).
 */
class AnrActivity : androidx.activity.ComponentActivity() {
  override fun onCreate(savedInstanceState: android.os.Bundle?) {
    super.onCreate(savedInstanceState)
    val kind = intent.data?.getQueryParameter("kind") ?: "sleep"
    val ms = intent.data?.getQueryParameter("ms")?.toLong() ?: 60_000L
    Handler(Looper.getMainLooper()).postDelayed({
      android.util.Log.i("AnrActivity", "anr: blocking the main thread for $ms ms ($kind)")
      val end = System.nanoTime() + ms * 1_000_000L
      if (kind == "spin") {
        var x = 0L
        while (System.nanoTime() < end) x++
        android.util.Log.i("AnrActivity", "anr: spun $x")
      } else {
        Thread.sleep(ms)
      }
      android.util.Log.i("AnrActivity", "anr: the main thread is back")
    }, 600)
    setContent {
      MaterialTheme {
        Surface(Modifier.fillMaxSize()) {
          Column(Modifier.fillMaxSize().padding(24.dp)) {
            Text("ANR", style = MaterialTheme.typography.titleLarge)
            Text("anr: $kind for $ms ms", Modifier.padding(top = 12.dp))
          }
        }
      }
    }
  }
}
