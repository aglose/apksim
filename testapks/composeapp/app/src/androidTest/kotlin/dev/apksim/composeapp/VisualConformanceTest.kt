package dev.apksim.composeapp

import android.graphics.Bitmap
import android.graphics.Rect
import android.view.Choreographer
import android.view.View
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.ImageView
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.gestures.ScrollableDefaults
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.*
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.services.storage.TestStorage
import dev.apksim.composeapp.ui.theme.ComposeAppTheme
import java.lang.ref.WeakReference
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/** Driven only by scripts/visual-conformance.py. Both renderers run this same APK and frame schedule. */
@OptIn(ExperimentalTestApi::class, ExperimentalMaterial3Api::class)
@RunWith(AndroidJUnit4::class)
class VisualConformanceTest {
  private val probes = mutableMapOf<String, MutableList<WeakReference<Any>>>()

  private fun track(kind: String, obj: Any) {
    probes.getOrPut(kind) { mutableListOf() }.add(WeakReference(obj))
  }

  @Composable
  private fun PreviewDialog() {
    Dialog(onDismissRequest = {}) {
      var shown by remember { mutableStateOf(false) }
      LaunchedEffect(Unit) { shown = true }
      val scale by animateFloatAsState(if (shown) 1f else .6f, tween(176))
      Surface(Modifier.graphicsLayer { scaleX = scale; scaleY = scale }, shape = MaterialTheme.shapes.large) {
        Box(Modifier.size(240.dp, 160.dp), contentAlignment = Alignment.Center) {
          AndroidView(factory = { context ->
            val bitmap = Bitmap.createBitmap(128, 128, Bitmap.Config.ARGB_8888)
            bitmap.eraseColor(0xff308672.toInt())
            val listener = View.OnClickListener { bitmap.eraseColor(0xff802020.toInt()) }
            ImageView(context).apply {
              setImageBitmap(bitmap)
              contentDescription = "Preview"
              setOnClickListener(listener)
              track("view", this)
              track("bitmap", bitmap)
              track("listener", listener)
            }
          })
        }
      }
    }
  }

  private fun tree(node: AccessibilityNodeInfo, nodes: JSONArray, path: String = "") {
    val rect = Rect()
    node.getBoundsInScreen(rect)
    nodes.put(JSONObject().put("path", path).put("class", node.className.toString())
        .put("text", node.text?.toString().orEmpty()).put("description", node.contentDescription?.toString().orEmpty())
        .put("bounds", JSONArray(listOf(rect.left, rect.top, rect.right, rect.bottom))))
    repeat(node.childCount) { i -> node.getChild(i)?.let { tree(it, nodes, "$path/$i") } }
  }

  @Test
  fun capture() {
    val run = InstrumentationRegistry.getArguments().getString("visualRun").orEmpty()
    assumeTrue(run.isNotEmpty())
    require(run.matches(Regex("[a-zA-Z0-9-]+")))
    val inst = InstrumentationRegistry.getInstrumentation()
    val automation = inst.uiAutomation
    val storage = TestStorage()
    val frames = JSONArray()
    val lifetime = JSONObject()
    fun retained(): JSONObject {
      for (i in 1..8) {
        System.gc()
        System.runFinalization()
        inst.waitForIdleSync()
        if (probes.values.all { refs -> refs.all { it.get() == null } }) break
      }
      val counts = JSONObject()
      probes.forEach { (kind, refs) ->
        counts.put(kind, JSONObject().put("created", refs.size).put("live", refs.count { it.get() != null }))
      }
      return counts
    }
    Db(inst.targetContext).use { db ->
      runComposeUiTest {
        mainClock.autoAdvance = false
        var dark by mutableStateOf(false)
        var overlay by mutableStateOf("")
        var fling by mutableStateOf(false)
        setContent {
          ComposeAppTheme(dark) {
            // Instrumentation hosts differ in whether they dispatch system insets. Reserve and consume
            // the same 24 dp on each edge without shifting screenshots after the fact.
            Box(Modifier.windowInsetsPadding(WindowInsets(0, 48, 0, 48))) {
              if (overlay == "list") {
                val list = rememberLazyListState()
                val behavior = ScrollableDefaults.flingBehavior()
                HomeScreen(rememberHomeState(), 0, false, list, rememberLazyGridState()) {}
                LaunchedEffect(fling) {
                  if (fling) list.scroll { with(behavior) { performFling(4000f) } }
                }
              } else key(dark) { Root(db) }
            }
            when (overlay) {
              "dialog" -> PreviewDialog()
              "sheet" -> ModalBottomSheet(onDismissRequest = {},
                  sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
                Box(Modifier.fillMaxWidth().height(320.dp), contentAlignment = Alignment.Center) { Text("Trip details") }
              }
            }
          }
        }

        fun settle() {
          mainClock.advanceTimeBy(1000)
          waitForIdle()
        }
        // A dialog and its dim layer can reach the display in separate transactions. Leave Compose
        // frozen through two host frames and three matching shots. Never choose a shot by the other host.
        fun presented(name: String): Bitmap {
          val ready = CountDownLatch(1)
          inst.runOnMainSync {
            val host = Choreographer.getInstance()
            host.postFrameCallback { host.postFrameCallback { ready.countDown() } }
          }
          check(ready.await(3, TimeUnit.SECONDS)) { "No host frames at $name" }
          var matches = 1
          var previous = checkNotNull(automation.takeScreenshot())
          try {
            repeat(8) {
              Thread.sleep(32)
              val current = checkNotNull(automation.takeScreenshot())
              matches = if (previous.sameAs(current)) matches + 1 else 1
              if (matches == 3) return current
              previous.recycle()
              previous = current
            }
            error("Display did not settle at $name")
          } finally {
            previous.recycle()
          }
        }
        fun frame(name: String, time: Long = 0) {
          waitForIdle()
          val shot = presented(name)
          val nodes = JSONArray()
          try {
            automation.clearCache()
            tree(checkNotNull(automation.rootInActiveWindow), nodes)
            storage.openOutputFile("$run/$name.png").use { check(shot.compress(Bitmap.CompressFormat.PNG, 100, it)) }
          } finally {
            shot.recycle()
          }
          frames.put(JSONObject().put("name", name).put("ms", time).put("nodes", nodes))
        }
        fun motion(name: String, start: () -> Unit) {
          start()
          val zero = mainClock.currentTime
          repeat(12) {
            mainClock.advanceTimeByFrame()
            frame("$name-$it", mainClock.currentTime - zero)
          }
          settle()
        }

        settle()
        frame("home-light")
        motion("sheet") { runOnIdle { overlay = "sheet" } }
        runOnIdle { overlay = "" }
        settle()
        motion("dialog") { runOnIdle { overlay = "dialog" } }
        runOnIdle { overlay = "" }
        settle()
        repeat(4) {
          runOnIdle { overlay = "dialog" }
          settle()
          runOnIdle { overlay = "" }
          settle()
        }
        lifetime.put("afterClose", retained())
        runOnIdle { overlay = "list" }
        settle()
        motion("fling") { runOnIdle { fling = true } }
        runOnIdle { overlay = "" }
        settle()
        // A touch would add a wall-clock ripple on Android's RenderThread.
        motion("tab") { onNodeWithText("Trips").performSemanticsAction(SemanticsActions.OnClick) }
        frame("trips-light")
        runOnIdle { dark = true }
        settle()
        frame("home-dark")
        onNodeWithText("Trips").performSemanticsAction(SemanticsActions.OnClick)
        settle()
        frame("trips-dark")
      }
    }
    lifetime.put("afterTeardown", retained())
    val report = JSONObject().put("frames", frames).put("lifetime", lifetime)
        .put("density", inst.targetContext.resources.displayMetrics.densityDpi)
    storage.openOutputFile("$run/frames.json").bufferedWriter().use { it.write(report.toString()) }
  }
}
