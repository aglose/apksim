package dev.apksim.composeapp

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.Choreographer
import android.view.View
import android.view.ViewGroup
import android.view.ViewTreeObserver
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import androidx.activity.ComponentActivity
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.node.RootForTest
import androidx.compose.ui.platform.ComposeView
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue

/**
 * apksim://frame-order: whether a frame's drawing comes before the messages posted while the frame ran, as on a device,
 * whose whole frame (callbacks, measure, layout, draw) is one message of the main looper (issue 1079).
 *
 * "Set text" replaces a Compose field's text with the SetText semantics action. A field whose size did not change its
 * parent's is laid out in the window's draw, and its LaunchedEffect is a message the recomposition posted. "Draw" does
 * the same with a View: a frame callback invalidates it and posts a message. "Animate" and "Step" draw it in three frames
 * in a row, once in each: one invalidates itself in onDraw, the other from a message its onDraw posts. The order is
 * shown as text.
 *
 * ?move=1 has no touch, whose ripple would change the picture: 3 s after it opens, a message posted in a frame that
 * draws the coloured view takes it out of its parent and puts it back, which discards its display list. A device shows
 * the view in every frame; the order is shown 3 s later. ?move=layer does the same to a Compose layer: the message
 * disposes of a ComposeView's composition, which releases the layer its box is drawn in, and composes it again.
 */
class FrameOrderActivity : ComponentActivity() {
  private val events = mutableListOf<String>()
  private lateinit var shown: TextView

  /** What ran since the last [start], in order. */
  val order: String get() = events.joinToString(", ")

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    val field = ComposeView(this).apply { setContent { Field(::event) } }
    val probe = Probe(this, ::event)
    val move = intent.data?.getQueryParameter("move")
    val layer = if (move == "layer") ComposeView(this).apply { setContent { Layer() } } else null
    shown = TextView(this).apply { text = "order: none" }
    val column = LinearLayout(this).apply {
      orientation = LinearLayout.VERTICAL
      setPadding(0, 200, 0, 0)
      addView(Button(context).apply { text = "Set text"; setOnClickListener { setText(field) } })
      addView(Button(context).apply { text = "Draw"; setOnClickListener { draw(probe) } })
      addView(Button(context).apply { text = "Animate"; setOnClickListener { animate(probe, byMessage = false) } })
      addView(Button(context).apply { text = "Step"; setOnClickListener { animate(probe, byMessage = true) } })
      if (move == null && android.os.Build.VERSION.SDK_INT >= 29) {
        addView(Button(context).apply {
          text = "Commit"
          setOnClickListener {
            start()
            probe.viewTreeObserver.registerFrameCommitCallback {
              check(Looper.myLooper() == Looper.getMainLooper())
              event("commit")
              probe.viewTreeObserver.registerFrameCommitCallback { event("next") }
              probe.invalidate()
            }
            probe.invalidate()
          }
        })
        addView(Button(context).apply {
          text = "Late"
          setOnClickListener {
            start()
            Choreographer.getInstance().postFrameCallback {
              probe.invalidate()
              // The traversal has already recorded the first draw when this message runs.
              probe.post {
                event("message")
                probe.viewTreeObserver.registerFrameCommitCallback { event("commit") }
                probe.invalidate()
              }
            }
          }
        })
        addView(Button(context).apply {
          text = "OnDraw"
          setOnClickListener {
            start(showAfter = 1000)
            // Wait past the tap ripple so only the two explicit draws run before `order` is read.
            probe.postDelayed({
              var registered = false
              val listener = object : ViewTreeObserver.OnDrawListener {
                override fun onDraw() {
                  if (registered) return
                  registered = true
                  event("ondraw")
                  probe.viewTreeObserver.registerFrameCommitCallback {
                    check(Looper.myLooper() == Looper.getMainLooper())
                    event("commit")
                  }
                  probe.postDelayed({ probe.invalidate() }, 100)
                }
              }
              probe.viewTreeObserver.addOnDrawListener(listener)
              probe.postDelayed({
                if (probe.viewTreeObserver.isAlive) probe.viewTreeObserver.removeOnDrawListener(listener)
              }, 450)
              probe.invalidate()
            }, 500)
          }
        })
      }
      addView(field, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 200))
      addView(probe, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 100))
      if (layer != null) addView(layer, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 100))
      addView(shown)
    }
    setContentView(column)
    if (savedInstanceState == null && move != null) {
      probe.postDelayed({ if (layer == null) move(probe) else move(probe, layer) }, 3000)
    }
  }

  private fun event(what: String) {
    events += what
    Log.i("FrameOrder", what)
  }

  private fun start(showAfter: Long = 800) {
    events.clear()
    shown.postDelayed({ shown.text = "order: $order" }, showAfter)
  }

  /** Replaces the Compose field's whole text in one step, as accessibility services and UI automation do. */
  private fun setText(field: ComposeView) {
    start()
    val root = field.getChildAt(0) as RootForTest
    val text = AnnotatedString("a".repeat(root.semanticsOwner.unmergedRootSemanticsNode.length() + 30))
    root.semanticsOwner.unmergedRootSemanticsNode.setText()!!.invoke(text)
  }

  private fun SemanticsNode.setText(): ((AnnotatedString) -> Boolean)? =
    config.getOrNull(SemanticsActions.SetText)?.action ?: children.firstNotNullOfOrNull { it.setText() }

  private fun SemanticsNode.length(): Int =
    config.getOrNull(SemanticsProperties.EditableText)?.length ?: children.sumOf { it.length() }

  private fun draw(probe: View) {
    start()
    Choreographer.getInstance().postFrameCallback {
      event("frame")
      Handler(Looper.getMainLooper()).post { event("message") }
      probe.invalidate()
    }
  }

  private fun move(probe: View) = afterFrame(probe) {
    val parent = probe.parent as ViewGroup
    val at = parent.indexOfChild(probe)
    parent.removeView(probe)
    parent.addView(probe, at)
  }

  private fun move(probe: View, layer: ComposeView) = afterFrame(probe) {
    layer.disposeComposition()
    layer.setContent { Layer() }
  }

  /** Runs [change] in a message posted by a frame that draws [probe]. */
  private fun afterFrame(probe: View, change: () -> Unit) {
    start(showAfter = 3000)
    Choreographer.getInstance().postFrameCallback {
      event("frame")
      Handler(Looper.getMainLooper()).post {
        event("message")
        change()
      }
      probe.invalidate()
    }
  }

  private fun animate(probe: Probe, byMessage: Boolean) {
    start()
    probe.byMessage = byMessage
    probe.more = 2
    val choreographer = Choreographer.getInstance()
    var frames = 0
    choreographer.postFrameCallback(object : Choreographer.FrameCallback {
      override fun doFrame(frameTimeNanos: Long) {
        event("frame")
        if (frames++ == 0) probe.invalidate()
        if (frames < 4) choreographer.postFrameCallback(this)
      }
    })
  }

  /** Counts as drawn each time its window's draw reaches it, and asks for [more] draws, from onDraw or from a message. */
  private class Probe(context: Context, val event: (String) -> Unit) : View(context) {
    var more = 0
    var byMessage = false

    override fun onDraw(canvas: Canvas) {
      event("draw")
      canvas.drawColor(Color.MAGENTA)
      if (more == 0) return
      more--
      if (!byMessage) invalidate()
      else Handler(Looper.getMainLooper()).post { event("message"); invalidate() }
    }
  }
}

@Composable
private fun Layer() {
  Box(Modifier.fillMaxSize().graphicsLayer { alpha = 0.99f }.background(androidx.compose.ui.graphics.Color.Blue))
}

@Composable
private fun Field(event: (String) -> Unit) {
  var value by remember { mutableStateOf(TextFieldValue("")) }
  var layout by remember { mutableStateOf<TextLayoutResult?>(null) }
  LaunchedEffect(value, layout) {
    val length = layout?.layoutInput?.text?.length ?: return@LaunchedEffect
    event("effect ${value.selection.end}/$length")
  }
  BasicTextField(
    value,
    onValueChange = { value = it.copy(selection = TextRange(it.text.length)) },
    modifier = Modifier.fillMaxWidth(),
    onTextLayout = {
      event("layout ${it.layoutInput.text.length}")
      layout = it
    },
  )
}
