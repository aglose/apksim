package dev.apksim.composeapp

import android.graphics.Rect
import android.os.Bundle
import android.view.LayoutInflater
import android.view.View
import android.view.ViewGroup
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityNodeProvider
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.ScrollView
import android.widget.TextView
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.ui.platform.ComposeView
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView

/**
 * apksim://inspect[?cells=N][&spin=1][&tick=1][&depth=N][&dynamicSpinner=1]: a screen for the `ui` commands
 * (scripts/ui-inspect-check.py and the frame-pacing measurements in docs/internals/control-commands.md).
 *
 * A header inflated from XML through AndroidView (res/layout/inspect_header.xml, which includes inspect_included.xml
 * and the merge layout inspect_merged.xml: the layout each view came from is what `ui tree` must say), plus programmatic
 * views with non-resource ids (`View.generateViewId()` and a small integer tag `0x000005b4`, and with `dynamicSpinner=1`
 * an indeterminate ProgressBar with id `0x000005b5`), a "Count" button whose taps recompose [Counter] alone, and a grid
 * of N cells of four layout nodes each (250 by default: about a thousand nodes in one composition). `spin=1` turns a box
 * every frame in the draw phase (frames with no recomposition); `tick=1` changes a state every frame, so one small
 * composable recomposes at the frame rate. `depth=N` adds a text ("deep", test tag `inspect_deep`) inside N nested boxes:
 * a tree deeper than any other screen here has.
 */
class InspectActivity : ComponentActivity() {
  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    val uri = intent?.data
    val cells = uri?.getQueryParameter("cells")?.toIntOrNull() ?: 250
    val spin = uri?.getQueryParameter("spin") == "1"
    val tick = uri?.getQueryParameter("tick") == "1"
    val depth = uri?.getQueryParameter("depth")?.toIntOrNull() ?: 0
    val dynamicSpinner = uri?.getQueryParameter("dynamicSpinner") == "1"
    if (uri?.getQueryParameter("scrollClip") == "1") {
      setContentView(scrollClipLayout())
      return
    }
    setContent { InspectScreen(cells, spin, tick, depth, dynamicSpinner) }
  }

  /**
   * A clipChildren=false container holding vertical and horizontal ScrollViews scrolled past their leading items
   * (including one item stopping at the exact clip edge where top == bottom), trailing items and a ComposeView past
   * the far edge, a zero-height clipChildren=false wrapper with overflowing Compose content, and a visible host with
   * a virtual node wholly outside the display.
   */
  private fun scrollClipLayout(): View {
    val root = LinearLayout(this).apply {
      orientation = LinearLayout.VERTICAL
      clipChildren = false
      clipToPadding = false
    }
    root.addView(TextView(this).apply { text = "Clip header" }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 200))

    fun row(label: String, w: Int, h: Int, viewId: Int = View.NO_ID) = TextView(this).apply {
      if (viewId != View.NO_ID) id = viewId
      text = label
      isClickable = true
      setOnClickListener {}
      layoutParams = LinearLayout.LayoutParams(w, h)
    }

    val vContent = LinearLayout(this).apply {
      orientation = LinearLayout.VERTICAL
      clipChildren = false
      addView(row("Top clipped row", ViewGroup.LayoutParams.MATCH_PARENT, 160, R.id.scroll_clip_top))
      // Stops flush against scrollY=180 so mapRectFromViewToWindowCoords produces top == bottom (empty, not inverted).
      addView(row("Exact edge clipped row", ViewGroup.LayoutParams.MATCH_PARENT, 20, R.id.scroll_clip_exact_edge))
      addView(View(this@InspectActivity), LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 20))
      addView(row("Visible row", ViewGroup.LayoutParams.MATCH_PARENT, 120))
      addView(View(this@InspectActivity), LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 200))
      addView(row("Bottom clipped row", ViewGroup.LayoutParams.MATCH_PARENT, 160))
      addView(ComposeView(this@InspectActivity).apply {
        setContent { BasicText("Offscreen compose row", Modifier.clickable {}) }
      }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 100))
    }
    val vScroll = ScrollView(this).apply {
      addView(vContent)
    }
    root.addView(vScroll, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 300))

    val hContent = LinearLayout(this).apply {
      orientation = LinearLayout.HORIZONTAL
      clipChildren = false
      addView(row("Left clipped col", 160, 120))
      addView(View(this@InspectActivity), LinearLayout.LayoutParams(40, 120))
      addView(row("Visible col", 120, 120))
      addView(View(this@InspectActivity), LinearLayout.LayoutParams(200, 120))
      addView(row("Right clipped col", 160, 120))
    }
    val hScroll = HorizontalScrollView(this).apply {
      addView(hContent)
    }
    root.addView(hScroll, LinearLayout.LayoutParams(300, 120).apply { leftMargin = 200; topMargin = 40 })

    // Zero-height clipChildren=false wrapper whose Compose child overflows visibly into the display: `nodes` and
    // `tap-text` must keep it on screen rather than clipping to the wrapper's 0 height.
    val zeroWrapper = FrameLayout(this).apply {
      clipChildren = false
      clipToPadding = false
      addView(ComposeView(this@InspectActivity).apply {
        clipChildren = false
        setContent {
          Box(Modifier.size(240.dp, 48.dp).clickable {}) {
            BasicText("Overflowing compose row")
          }
        }
      }, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 120))
    }
    root.addView(zeroWrapper, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0).apply { topMargin = 20 })

    // A visible host publishing a virtual node whose non-inverted bounds lie wholly below the display.
    val offDisplayHost = object : View(this) {
      private val hostView: View = this
      private val provider = object : AccessibilityNodeProvider() {
        override fun createAccessibilityNodeInfo(virtualViewId: Int): AccessibilityNodeInfo? {
          if (virtualViewId == HOST_VIEW_ID) {
            return AccessibilityNodeInfo.obtain(hostView).also {
              hostView.onInitializeAccessibilityNodeInfo(it)
              it.addChild(hostView, 1)
            }
          }
          if (virtualViewId != 1) return null
          return AccessibilityNodeInfo.obtain(hostView, 1).apply {
            packageName = context.packageName
            className = TextView::class.java.name
            text = "Off display node"
            isClickable = true
            isEnabled = true
            isVisibleToUser = true
            setParent(hostView)
            setBoundsInScreen(Rect(40, 4000, 300, 4080))
          }
        }

        override fun findAccessibilityNodeInfosByText(text: String?, virtualViewId: Int): MutableList<AccessibilityNodeInfo> {
          if (text != null && "Off display node".contains(text, ignoreCase = true)) {
            createAccessibilityNodeInfo(1)?.let { return mutableListOf(it) }
          }
          return mutableListOf()
        }
      }

      override fun getAccessibilityNodeProvider(): AccessibilityNodeProvider = provider
    }
    root.addView(offDisplayHost, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 40).apply { topMargin = 140 })

    root.post {
      vScroll.scrollTo(0, 180)
      hScroll.scrollTo(180, 0)
    }
    return root
  }
}

@Composable
private fun InspectScreen(cells: Int, spin: Boolean, tick: Boolean, depth: Int, dynamicSpinner: Boolean) {
  Column(Modifier.statusBarsPadding().background(Color(0xFF101418))) {
    AndroidView({ ctx ->
      (LayoutInflater.from(ctx).inflate(R.layout.inspect_header, null) as LinearLayout).apply {
        addView(TextView(ctx).apply { id = View.generateViewId(); text = "Generated id" })
        addView(TextView(ctx).apply { id = 0x000005b4; text = "Runtime tag" })
        if (dynamicSpinner) addView(ProgressBar(ctx).apply { id = 0x000005b5; isIndeterminate = true; contentDescription = "Dynamic spinner" })
      }
    }, Modifier.fillMaxWidth())
    Row(Modifier.fillMaxWidth().height(40.dp)) {
      Counter()
      if (spin) Spinner()
      if (tick) Ticker()
    }
    if (depth > 0) Nest(depth)
    Grid(cells)
  }
}

@Composable
private fun Counter() {
  var count by remember { mutableIntStateOf(0) }
  BasicText(
    "Count $count",
    Modifier.testTag("inspect_count").clickable { count++ }.background(Color(0xFF2E7D32)).padding(horizontal = 12.dp, vertical = 8.dp),
  )
}

@Composable
private fun Spinner() {
  val turn by rememberInfiniteTransition().animateFloat(0f, 360f, infiniteRepeatable(tween(2000, easing = LinearEasing), RepeatMode.Restart))
  // Read in the layer block: the draw phase alone runs each frame.
  Box(Modifier.padding(start = 12.dp).size(32.dp).graphicsLayer { rotationZ = turn }.background(Color(0xFFEF6C00)).semantics { contentDescription = "spinner" })
}

@Composable
private fun Ticker() {
  var frame by remember { mutableIntStateOf(0) }
  LaunchedEffect(Unit) { while (true) withFrameNanos { frame++ } }
  BasicText("frame $frame", Modifier.testTag("inspect_tick").padding(start = 12.dp, top = 8.dp))
}

@Composable
private fun Nest(levels: Int) {
  if (levels == 0) {
    BasicText("deep", Modifier.testTag("inspect_deep"), style = androidx.compose.ui.text.TextStyle(fontSize = 8.sp, color = Color.White))
  } else {
    Box(Modifier.semantics {}) { Nest(levels - 1) }
  }
}

@Composable
private fun Grid(cells: Int) {
  val columns = 10
  Column {
    for (row in 0 until (cells + columns - 1) / columns) {
      Row(Modifier.fillMaxWidth()) {
        for (column in 0 until columns) {
          val i = row * columns + column
          if (i < cells) Cell(i, Modifier.weight(1f))
        }
      }
    }
  }
}

@Composable
private fun Cell(i: Int, modifier: Modifier) {
  Box(modifier.padding(1.dp).background(Color(0xFF1E88E5 - i * 0x000300L)).height(26.dp)) {
    Column {
      BasicText("$i", style = androidx.compose.ui.text.TextStyle(fontSize = 8.sp, color = Color.White))
      BasicText("c", style = androidx.compose.ui.text.TextStyle(fontSize = 6.sp, color = Color.White))
    }
  }
}
