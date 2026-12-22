package dev.apksim.composeapp

import android.app.Activity
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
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
 *
 * `apksim://nativegl?draw=canvas` and `?draw=hardware` show the same two pictures drawn from Kotlin instead, with
 * lockCanvas or lockHardwareCanvas on the SurfaceView's holder (a thread of its own) and on the TextureView.
 *
 * `apksim://nativegl?draw=both` has native code and a Canvas draw each view once, one right after the other: the
 * SurfaceView shows native code's picture (green), which came last there, and the TextureView the Canvas's (blue).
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
    when (val draw = intent.data?.getQueryParameter("draw")) {
      null -> {}
      "both" -> return drawBoth(surface.holder, label)
      else -> return drawOnCanvases(surface.holder, label, draw == "hardware")
    }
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

  private fun drawBoth(holder: SurfaceHolder, label: TextView) {
    holder.addCallback(object : SurfaceHolder.Callback {
      override fun surfaceCreated(holder: SurfaceHolder) {
        val c = holder.lockCanvas()!!
        quarters(c, Color.BLUE)
        holder.unlockCanvasAndPost(c)
        val drawn = EglFixture.software(holder.surface)
        if (drawn != "ok") label.text = "both: failed $drawn"
      }

      override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {}

      override fun surfaceDestroyed(holder: SurfaceHolder) {}
    })
    texture.surfaceTextureListener = object : TextureView.SurfaceTextureListener {
      override fun onSurfaceTextureAvailable(st: SurfaceTexture, width: Int, height: Int) {
        val s = Surface(st)
        val drawn = EglFixture.software(s)
        s.release()
        val c = texture.lockCanvas()!!
        quarters(c, Color.BLUE)
        texture.unlockCanvasAndPost(c)
        handler.postDelayed({ label.text = "both: $drawn" }, 500)
      }

      override fun onSurfaceTextureSizeChanged(st: SurfaceTexture, width: Int, height: Int) {}

      override fun onSurfaceTextureDestroyed(st: SurfaceTexture) = true

      override fun onSurfaceTextureUpdated(st: SurfaceTexture) {}
    }
  }

  @Volatile private var painter: Thread? = null

  /** [back] with the top left quarter red. */
  private fun quarters(c: Canvas, back: Int) {
    c.drawColor(back)
    c.drawRect(0f, 0f, c.width / 2f, c.height / 2f, Paint().apply { color = Color.RED })
  }

  private fun drawOnCanvases(holder: SurfaceHolder, label: TextView, hardware: Boolean) {
    fun paint() {
      var frames = 0
      while (painter === Thread.currentThread()) {
        val c = (if (hardware) holder.lockHardwareCanvas() else holder.lockCanvas()) ?: break
        quarters(c, Color.BLUE)
        val x = (frames * 4 % (c.width - 8)).toFloat()
        c.drawRect(x, c.height * 7 / 8f, x + 8, c.height.toFloat(), Paint().apply { color = Color.WHITE })
        holder.unlockCanvasAndPost(c)
        frames++
        if (frames % 10 == 0) handler.post { label.text = "canvas: frames $frames" }
        Thread.sleep(8)
      }
    }
    holder.addCallback(object : SurfaceHolder.Callback {
      override fun surfaceCreated(holder: SurfaceHolder) {
        painter = Thread(::paint, "painter").apply { start() }
      }

      override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {}

      override fun surfaceDestroyed(holder: SurfaceHolder) {
        painter.also { painter = null }?.join()
      }
    })
    texture.surfaceTextureListener = object : TextureView.SurfaceTextureListener {
      override fun onSurfaceTextureAvailable(st: SurfaceTexture, width: Int, height: Int) {
        val c = texture.lockCanvas()
        if (c == null) {
          label.text = "canvas: failed, the TextureView gave none"
          return
        }
        quarters(c, Color.GREEN)
        texture.unlockCanvasAndPost(c)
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
