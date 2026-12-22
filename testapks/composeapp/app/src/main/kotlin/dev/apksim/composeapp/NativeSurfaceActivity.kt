package dev.apksim.composeapp

import android.app.Activity
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.SurfaceTexture
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Surface
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.TextureView
import android.widget.LinearLayout
import android.widget.TextView

/**
 * `apksim://nativegl`: views drawn by native code alone, as a Flutter engine, a game or a video player draws them. The
 * top half is a SurfaceView a native thread renders into through EGL (ANativeWindow_fromSurface,
 * eglCreateWindowSurface, a frame per eglSwapBuffers: blue, the top left quarter red, a white bar that moves), the
 * bottom half a TextureView drawn once in software (ANativeWindow_lock: green, the top left quarter red). The label
 * says how many frames the thread has shown, its window's format and the one the SurfaceView's Surface had before
 * ("native: frames N format F own O", "native: failed ..." when it could not). The picture's alpha is 0, which an opaque SurfaceView (the default) ignores.
 * `apksim://nativegl?translucent` gives the SurfaceView's holder a format with alpha once there is a window on it.
 * scripts/native-gl-check.py reads the screen; NativeEglTest uses the TextureView with `auto` false, which starts
 * neither.
 */
class NativeSurfaceActivity : Activity() {
  lateinit var texture: TextureView
    private set
  private var renderer = 0L
  private var ownFormat = 0
  private val handler = Handler(Looper.getMainLooper())

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    val auto = intent.getBooleanExtra("auto", true)
    val label = TextView(this).apply {
      textSize = 16f
      setTextColor(Color.WHITE)
      setBackgroundColor(Color.BLACK)
      text = "native: waiting"
    }
    val surface = SurfaceView(this)
    texture = TextureView(this)
    val root = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
    root.addView(label)
    root.addView(surface, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f))
    root.addView(texture, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f))
    setContentView(root)
    if (!auto) return
    val poll = object : Runnable {
      override fun run() {
        if (renderer == 0L) return
        val frames = EglFixture.frames(renderer)
        label.text = if (frames < 0) "native: failed ${stop()}" else "native: frames $frames format ${EglFixture.format(renderer)} own $ownFormat"
        if (frames >= 0) handler.postDelayed(this, 250)
      }
    }
    surface.holder.addCallback(object : SurfaceHolder.Callback {
      override fun surfaceCreated(holder: SurfaceHolder) {
        val change = Runnable { holder.setFormat(PixelFormat.TRANSLUCENT) }
        ownFormat = EglFixture.ownFormat(holder.surface, if (intent.data?.query == "translucent") change else null)
        renderer = EglFixture.start(holder.surface, alpha = 0f)
        if (renderer == 0L) label.text = "native: failed to start"
        handler.post(poll)
      }

      override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {}

      override fun surfaceDestroyed(holder: SurfaceHolder) {
        stop()
      }
    })
    texture.surfaceTextureListener = object : TextureView.SurfaceTextureListener {
      override fun onSurfaceTextureAvailable(st: SurfaceTexture, width: Int, height: Int) {
        val s = Surface(st)
        val drawn = EglFixture.software(s)
        s.release()
        if (drawn != "ok") label.text = "native: failed $drawn"
      }

      override fun onSurfaceTextureSizeChanged(st: SurfaceTexture, width: Int, height: Int) {}

      override fun onSurfaceTextureDestroyed(st: SurfaceTexture) = true

      override fun onSurfaceTextureUpdated(st: SurfaceTexture) {}
    }
  }

  /** Stops the render thread before the surface goes, as an engine must. */
  private fun stop(): String {
    val r = renderer
    renderer = 0
    handler.removeCallbacksAndMessages(null)
    return if (r == 0L) "ok" else EglFixture.stop(r)
  }

  override fun onDestroy() {
    stop()
    super.onDestroy()
  }
}
