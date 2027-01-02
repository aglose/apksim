package dev.apksim.glassesfixture

import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Canvas
import android.os.Bundle
import android.util.Log
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.lifecycle.lifecycleScope
import androidx.xr.glimmer.Button
import androidx.xr.glimmer.GlimmerTheme
import androidx.xr.glimmer.ListItem
import androidx.xr.glimmer.Text
import androidx.xr.glimmer.list.GlimmerLazyColumn
import androidx.xr.projected.ProjectedActivityCompat
import androidx.xr.projected.ProjectedContext
import androidx.xr.projected.ProjectedDisplayController
import androidx.xr.projected.experimental.ExperimentalProjectedApi
import kotlinx.coroutines.launch

/** On the glasses: a list, which a swipe moves the focus in and a tap picks from; and what the glasses tell this screen. */
@OptIn(ExperimentalProjectedApi::class)
class ListActivity : ComponentActivity() {
  private var visuals by mutableStateOf("unknown")
  private var camera by mutableIntStateOf(0)
  private var starts by mutableIntStateOf(0)

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    starts = intent.getIntExtra("start", 0)
    val projected = ProjectedContext.isProjectedDeviceContext(this)
    val device = if (projected) ProjectedContext.getProjectedDeviceName(this) else "not projected"
    val touch = resources.configuration.touchscreen != Configuration.TOUCHSCREEN_NOTOUCH
    val size = resources.displayMetrics.run { "${widthPixels}x$heightPixels" }
    if (projected) lifecycleScope.launch {
      ProjectedDisplayController.create(this@ListActivity).addPresentationModeChangedListener {
        visuals = if (it.hasPresentationMode(ProjectedDisplayController.PresentationMode.VISUALS_ON)) "on" else "off"
      }
      ProjectedActivityCompat.create(this@ListActivity).addProjectedInputEventListener { camera++ }
    }
    setContent {
      GlimmerTheme {
        Column(Modifier.fillMaxSize().background(Color.Black).padding(12.dp), horizontalAlignment = Alignment.CenterHorizontally) {
          Text("start $starts, $size, $device", style = GlimmerTheme.typography.caption)
          Text("visuals $visuals, camera $camera, ${if (touch) "touch" else "no touch"}", style = GlimmerTheme.typography.caption)
          GlimmerLazyColumn(Modifier.weight(1f).fillMaxWidth()) {
            items(8) { i ->
              ListItem(onClick = { pick(i) }) { Text("Item $i") }
            }
          }
        }
      }
    }
  }

  override fun onNewIntent(intent: Intent) {
    super.onNewIntent(intent)
    starts = intent.getIntExtra("start", 0)
  }

  // With no display named: it goes to the display of the activity that starts it.
  private fun pick(item: Int) {
    Shared.picked = "Item $item"
    startActivity(Intent(this, DetailActivity::class.java).putExtra("item", item))
  }
}

class DetailActivity : ComponentActivity() {
  override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean {
    if (event.actionMasked == MotionEvent.ACTION_UP) Log.i("GlassesFixture", "details: a stroke ended")
    return super.dispatchGenericMotionEvent(event)
  }

  private var made = 0
  private var steps by mutableStateOf("stepping")

  /** An animation that steps in its draw, which asks for the next: counts the draws that were not a frame's first. */
  private inner class Stepper(context: Context) : View(context) {
    private var draws = 0
    private var twice = 0
    private var frames = 0
    private var drawnIn = -1

    init {
      setWillNotDraw(false)
    }

    override fun onAttachedToWindow() {
      super.onAttachedToWindow()
      viewTreeObserver.addOnPreDrawListener { frames++; true }
    }

    override fun onDraw(canvas: Canvas) {
      if (drawnIn == frames) twice++
      drawnIn = frames
      if (++draws < 30) invalidate() else if (draws == 30) post { steps = "30 steps, $twice twice in a frame" }
    }
  }

  override fun onSaveInstanceState(outState: Bundle) {
    super.onSaveInstanceState(outState)
    outState.putInt("made", made)
  }

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    made = (savedInstanceState?.getInt("made") ?: 0) + 1
    val width = resources.displayMetrics.widthPixels
    setContent {
      GlimmerTheme {
        Column(Modifier.fillMaxSize().background(Color.Black).padding(24.dp)) {
          Text("made $made, $width on display ${if (display?.displayId == 0) "of the phone" else "of the glasses"}")
          Text("Details of item ${intent.getIntExtra("item", -1)}")
          Button(onClick = ::recreate) { Text("Again") }
          Button(onClick = ::finish) { Text("Done") }
          Text(steps)
        }
      }
    }
    addContentView(Stepper(this), ViewGroup.LayoutParams(20, 20))
  }
}
