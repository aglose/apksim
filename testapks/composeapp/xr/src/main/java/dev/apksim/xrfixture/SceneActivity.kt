package dev.apksim.xrfixture

import android.content.Intent
import android.graphics.Color
import android.os.Bundle
import android.util.Log
import android.view.Gravity
import android.view.View
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.TextView
import androidx.activity.ComponentActivity
import androidx.lifecycle.lifecycleScope
import androidx.xr.arcore.Anchor
import androidx.xr.arcore.AnchorCreateSuccess
import androidx.xr.arcore.ArDevice
import androidx.xr.arcore.Plane
import androidx.xr.runtime.AnchorPersistenceMode
import androidx.xr.runtime.DeviceTrackingMode
import androidx.xr.runtime.PlaneTrackingMode
import androidx.xr.runtime.Session
import androidx.xr.runtime.SessionConfigureSuccess
import androidx.xr.runtime.SessionCreateSuccess
import androidx.xr.runtime.math.FloatSize2d
import androidx.xr.runtime.math.IntSize2d
import androidx.xr.runtime.math.Pose
import androidx.xr.runtime.math.Quaternion
import androidx.xr.runtime.math.Vector3
import androidx.xr.scenecore.MovableComponent
import androidx.xr.scenecore.PanelEntity
import androidx.xr.scenecore.PointerCaptureComponent
import androidx.xr.scenecore.ResizableComponent
import androidx.xr.scenecore.SpatialCapability
import androidx.xr.scenecore.createBundleForFullSpaceLaunch
import androidx.xr.scenecore.scene
import kotlinx.coroutines.launch

/** The activity's own panel in Home Space, and three more in Full Space: one to press and type in, a movable one, a turned one. */
class SceneActivity : ComponentActivity() {
  private lateinit var status: TextView
  private lateinit var planes: TextView
  private lateinit var head: TextView
  private lateinit var anchors: TextView
  private var session: Session? = null
  private var presses = 0
  private var fullNext = 0  // once: asked for in onCreate, twice: in onResume
  private var fullOnResume = false
  private var homeOnStop = false

  override fun onCreate(state: Bundle?) {
    super.onCreate(state)
    status = text("starting")
    planes = text("planes: none")
    head = text("head: unknown")
    anchors = text("anchors: none")
    setContentView(column(Color.WHITE, text("XR fixture"), status, planes, head, anchors,
      button("Full Space") { session?.scene?.requestFullSpaceMode() },
      button("Home Space") { session?.scene?.requestHomeSpaceMode() },
      button("Anchor") { anchor() },
      button("Full next time") { fullNext++ },
      button("Home on stop") { homeOnStop = true },
      button("New intent") { intent = Intent(this, SceneActivity::class.java) },
      button("Compose") { startActivity(Intent(this, ComposeActivity::class.java)) }))
    val made = Session.create(this)
    if (made !is SessionCreateSuccess) {
      status.text = "no session: $made"
      return
    }
    open(made.session)
    when (state?.getInt("full")) {
      1 -> made.session.scene.requestFullSpaceMode()
      2 -> fullOnResume = true
    }
  }

  override fun onResume() {
    super.onResume()
    if (fullOnResume) session?.scene?.requestFullSpaceMode()
    fullOnResume = false
  }

  override fun onSaveInstanceState(state: Bundle) {
    super.onSaveInstanceState(state)
    state.putInt("full", fullNext)
  }

  override fun onStop() {
    if (homeOnStop) session?.scene?.requestHomeSpaceMode()
    super.onStop()
  }

  private fun open(session: Session) {
    this.session = session
    val configured = session.configure(session.config.copy(
      planeTracking = PlaneTrackingMode.HORIZONTAL_AND_VERTICAL,
      deviceTracking = DeviceTrackingMode.SPATIAL_LAST_KNOWN,
      anchorPersistence = AnchorPersistenceMode.LOCAL))
    val scene = session.scene
    fun show() {
      status.text = "spatial: " + scene.spatialCapabilities.contains(SpatialCapability.SPATIAL_3D_CONTENT)
    }
    show()
    scene.addSpatialCapabilitiesChangedListener { show() }
    scene.spatialEnvironment.addPassthroughOpacityChangedListener { status.text = "passthrough: $it" }
    if (configured !is SessionConfigureSuccess) {
      planes.text = "not configured: $configured"
      return
    }

    val space = scene.activitySpace  // an entity without a parent is not shown
    val pressed = text("pressed 0")
    val typed = EditText(this).apply { hint = "Type here" }
    lateinit var controls: PanelEntity
    controls = PanelEntity.create(session, column(Color.rgb(220, 235, 255), pressed, button("Press") {
      pressed.text = "pressed ${++presses}"
    }, typed, button("Half") { scene.spatialEnvironment.preferredPassthroughOpacity = 0.5f },
      button("Ask") { android.app.AlertDialog.Builder(this).setMessage("Really?").show() },
      button("Straight to panels") {
        startActivity(Intent(this, ComposeActivity::class.java), createBundleForFullSpaceLaunch(session, Bundle()))
      }, button("Capture and leave") {
        // Paused once the next activity is in front, and stopped with this one.
        controls.addComponent(PointerCaptureComponent.create(session, mainExecutor, { Log.i("xrfixture", "capture: $it") }, {}))
        startActivity(Intent(this, ComposeActivity::class.java))
        finish()
      }), IntSize2d(640, 680), "Controls", Pose(Vector3(-0.95f, 0f, 0.1f)), space)

    val moved = text("not moved")
    val movable = PanelEntity.create(session, column(Color.rgb(255, 240, 210), text("Movable"), moved),
      FloatSize2d(0.4f, 0.3f), "Movable", Pose(Vector3(0.75f, 0f, 0.1f)), space)
    movable.addComponent(MovableComponent.createSystemMovable(session))
    movable.addComponent(ResizableComponent.create(session) { event ->
      movable.size = FloatSize2d(event.newSize.width, event.newSize.height)
      moved.text = "%.2f x %.2f".format(event.newSize.width, event.newSize.height)
    })

    PanelEntity.create(session, column(Color.rgb(215, 245, 215), text("Turned")), FloatSize2d(0.4f, 0.2f), "Turned",
      Pose(Vector3(0f, 0.6f, 0.1f), Quaternion.fromEulerAngles(0f, 35f, 0f)), space)

    lifecycleScope.launch {
      Plane.subscribe(session).collect { all ->
        planes.text = "planes: " + all.map { it.state.value.label.toString() }.sorted().joinToString()
      }
    }
    lifecycleScope.launch {
      ArDevice.getInstance(session).state.collect {
        val at = it.devicePose.translation
        head.text = "head: %.1f %.1f %.1f".format(at.x, at.y, at.z)
      }
    }
    showAnchors()
  }

  /** Puts an anchor half a metre in front of the start and saves it: a later launch finds it. */
  private fun anchor() {
    val session = session ?: return
    val made = Anchor.create(session, Pose(Vector3(0f, 0f, -0.5f)))
    if (made !is AnchorCreateSuccess) {
      anchors.text = "no anchor: $made"
      return
    }
    lifecycleScope.launch {
      made.anchor.persist()
      showAnchors()
    }
  }

  private fun showAnchors() {
    anchors.text = "anchors: ${Anchor.getPersistedAnchorUuids(session ?: return).size}"
  }

  private fun text(text: String) = TextView(this).apply {
    this.text = text
    textSize = 18f
    setTextColor(Color.BLACK)
  }

  private fun button(label: String, press: () -> Unit) = Button(this).apply {
    text = label
    isAllCaps = false
    setOnClickListener { press() }
  }

  private fun column(color: Int, vararg views: View) = LinearLayout(this).apply {
    orientation = LinearLayout.VERTICAL
    gravity = Gravity.CENTER
    setBackgroundColor(color)
    views.forEach(::addView)
  }
}
