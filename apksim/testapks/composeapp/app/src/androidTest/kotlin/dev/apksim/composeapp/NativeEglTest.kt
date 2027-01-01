package dev.apksim.composeapp

import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ImageFormat
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.SurfaceTexture
import android.hardware.HardwareBuffer
import android.media.ImageReader
import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.GLES20
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.Surface
import android.view.TextureView
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.CountDownLatch
import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.Timeout
import org.junit.runner.RunWith

/**
 * Native EGL, GLES and ANativeWindow (testapks/loader-fixture/eglfixture.c), as a Flutter engine, a game or a video
 * player's native code uses them: libEGL.so, libGLESv2.so/libGLESv3.so and libandroid.so's ANativeWindow_*. Each passes
 * on a device. On the Mac they run on ANGLE and in the Linux image on Mesa (native/nativegl.c), and a window surface's
 * frames reach the view that shows the Surface.
 */
@RunWith(AndroidJUnit4::class)
class NativeEglTest {
  private val apksim = System.getProperties().stringPropertyNames().any { it.startsWith("apksim.") }

  @get:Rule val timeout: Timeout = Timeout.seconds(60)

  // A Mac has EGL for native code with a GLES library (ANGLE) only, and one without skips these (scripts/native-loader-check.sh
  // says so, and fails where one was found and they did not run). The Linux image has Mesa, always.
  @Before fun nativeEglIsHere() {
    val mac = System.getProperty("os.name").orEmpty().startsWith("Mac")
    assumeTrue("no EGL for native code on this machine", !(apksim && mac) || EglFixture.available())
  }

  // A context on a pbuffer, drawn into and read back; functions with arguments on the stack; eglGetProcAddress.
  @Test fun aNativeContextDrawsIntoAPbuffer() = assertEquals("ok", EglFixture.offscreen())

  // What an engine that resolves its own multisampling does each frame (issue 1141: Rive's views stayed blank).
  @Test fun aMultisampledFramebufferKeepsWhatIsDrawn() = assertEquals("ok", EglFixture.multisampled())

  // The same in three contexts at once, each on a thread of its own.
  @Test fun multisampledFramebuffersOnSeveralThreads() {
    val threads = List(3) { FutureTask { EglFixture.multisampled() }.also { Thread(it).start() } }
    assertEquals(List(3) { "ok" }, threads.map { it.get(40, TimeUnit.SECONDS) })
  }

  // eglCreateWindowSurface on a TextureView's Surface: the view shows what the frame before eglSwapBuffers drew.
  @Test fun aWindowSurfacesFramesReachTheTextureView() = onTexture { view, surface ->
    val drawn = EglFixture.window(surface)
    assertTrue(drawn, drawn.startsWith("ok "))
    assertEquals("the window's size", "ok ${view.width}x${view.height}", drawn)
    awaitQuarters(view, Color.BLUE)
  }

  // An engine asks for four samples first (Flutter's Impeller), and takes one where no config has them. Mesa has such
  // configs for pbuffers, into which nothing can be drawn: a black view.
  @Test fun aWindowAskedForFourSamplesIsDrawn() = onTexture { view, surface ->
    assertEquals("ok ${view.width}x${view.height}", EglFixture.window(surface, samples = 4))
    awaitQuarters(view, Color.BLUE)
  }

  // Buffers of an odd width the app fixed, scaled to the view, with the app's own glReadPixels padding its rows.
  @Test fun aFixedOddSizeKeepsItsRows() = onTexture { view, surface ->
    assertEquals("ok 333x177", EglFixture.window(surface, 333, 177))
    awaitQuarters(view, Color.BLUE)
  }

  // ANativeWindow_lock and unlockAndPost: a 32x24 buffer drawn in software, scaled to the view.
  @Test fun aLockedWindowsPixelsReachTheTextureView() = onTexture { view, surface ->
    assertEquals("ok", EglFixture.software(surface))
    awaitQuarters(view, Color.GREEN)
  }

  // RGBX_8888's fourth byte means nothing, and players leave it 0: the pixels cover what is behind them all the same.
  // The view is not opaque here, so that it is the format that makes them so.
  @Test fun anRgbxBufferIsOpaque() = onTexture { view, surface ->
    InstrumentationRegistry.getInstrumentation().runOnMainSync { view.isOpaque = false }
    assertEquals("ok", EglFixture.software(surface, rgbx = true))
    awaitQuarters(view, Color.GREEN)
  }

  // An opaque TextureView (the default) shows a frame cleared to alpha 0 as if it had none.
  @Test fun anOpaqueTextureViewIgnoresAlpha() = onTexture { view, surface ->
    val drawn = EglFixture.window(surface, alpha = 0f)
    assertTrue(drawn, drawn.startsWith("ok "))
    awaitQuarters(view, Color.BLUE)
  }

  // The display is the process's, and goes with its last user: Java's EGL14 here, then two of native code.
  @Test fun aTerminateLeavesTheOthersDrawing() = onTexture { view, surface ->
    val display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
    val version = IntArray(2)
    assertTrue(EGL14.eglInitialize(display, version, 0, version, 1))
    val renderer = EglFixture.start(surface)
    try {
      awaitQuarters(view, Color.BLUE)
      assertTrue(EGL14.eglTerminate(display))
      val before = EglFixture.frames(renderer)
      val deadline = SystemClock.elapsedRealtime() + 20_000
      while (EglFixture.frames(renderer) in 0..before + 3 && SystemClock.elapsedRealtime() < deadline) Thread.sleep(20)
      assertTrue("frames after Java's eglTerminate: ${EglFixture.frames(renderer)}, $before before it", EglFixture.frames(renderer) > before + 3)
    } finally {
      assertEquals("ok", EglFixture.stop(renderer))
    }
    assertEquals("ok", EglFixture.users(surface, last = false))
  }

  // What an app leaves behind goes with the display. On a device its own renderer (HWUI) may be another user of it.
  @Test fun theLastTerminateFreesWhatIsLeft() {
    assumeTrue("the process may have other users of the display", apksim)
    val display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
    repeat(1000) { EGL14.eglTerminate(display) }  // the users other tests left
    onTexture { _, surface -> assertEquals("ok", EglFixture.users(surface, last = true)) }
    assertEquals("ok", EglFixture.offscreen())
  }

  // A picture the view is reading keeps its pixels while the render thread shows more of them, and when its window goes.
  // On apksim only: a device's TextureView draws into no Canvas of the app's.
  @Test fun aPictureBeingReadIsNotDrawnInto() = onTexture { view, surface ->
    assumeTrue(apksim)
    val renderer = EglFixture.start(surface)
    assertTrue("the render thread did not start", renderer != 0L)
    val deadline = SystemClock.elapsedRealtime() + 20_000
    fun await(frames: Int) {
      while (EglFixture.frames(renderer) in 0 until frames && SystemClock.elapsedRealtime() < deadline) Thread.sleep(5)
    }
    await(3)
    var stopped = "not read"
    var kept = false
    val output = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
    InstrumentationRegistry.getInstrumentation().runOnMainSync {
      view.draw(object : Canvas(output) {
        override fun drawBitmap(bitmap: Bitmap, src: Rect?, dst: Rect, paint: Paint?) {
          val before = bitmap.copy(Bitmap.Config.ARGB_8888, false)
          await(EglFixture.frames(renderer) + 12)
          stopped = EglFixture.stop(renderer)
          kept = !bitmap.isRecycled && bitmap.sameAs(before)
        }
      })
    }
    assertEquals("ok", stopped)
    assertTrue("the picture changed or was freed while it was read", kept)
  }

  // Native code's eglTerminate is the display's last: Java's window on a view goes with it, and so do its pictures.
  @Test fun javasWindowGoesWithTheDisplayNativeCodeEnds() = onTexture { view, _ ->
    assumeTrue("the process may have other users of the display", apksim)
    val display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
    repeat(1000) { EGL14.eglTerminate(display) }  // the users other tests left
    val unseen = SurfaceTexture(false).apply { setDefaultBufferSize(64, 64) }
    val renderer = EglFixture.start(Surface(unseen))
    assertTrue("the render thread did not start", renderer != 0L)
    val deadline = SystemClock.elapsedRealtime() + 20_000
    while (EglFixture.frames(renderer) == 0 && SystemClock.elapsedRealtime() < deadline) Thread.sleep(5)
    assertTrue("the render thread drew nothing", EglFixture.frames(renderer) > 0)
    val pictures = mutableListOf<Bitmap>()
    val java = FutureTask {
      val version = IntArray(2)
      check(EGL14.eglInitialize(display, version, 0, version, 1))
      val configs = arrayOfNulls<EGLConfig>(1)
      check(EGL14.eglChooseConfig(display, intArrayOf(EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT, EGL14.EGL_NONE), 0, configs, 0, 1, IntArray(1), 0))
      val context = EGL14.eglCreateContext(display, configs[0], EGL14.EGL_NO_CONTEXT, intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE), 0)
      val window = EGL14.eglCreateWindowSurface(display, configs[0], view.surfaceTexture, intArrayOf(EGL14.EGL_NONE), 0)
      check(EGL14.eglMakeCurrent(display, window, window, context))
      repeat(2) {
        GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
        check(EGL14.eglSwapBuffers(display, window))
        view.draw(object : Canvas(Bitmap.createBitmap(8, 8, Bitmap.Config.ARGB_8888)) {
          override fun drawBitmap(bitmap: Bitmap, src: Rect?, dst: Rect, paint: Paint?) { pictures += bitmap }
        })
      }
      EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
      EGL14.eglTerminate(display)
    }
    Thread(java).start()
    try {
      java.get(20, TimeUnit.SECONDS)
      assertTrue("two frames, two pictures", pictures.size == 2 && pictures[0] !== pictures[1])
      assertTrue("native code still uses the display", !pictures[0].isRecycled)
    } finally {
      assertEquals("ok", EglFixture.stop(renderer))
    }
    assertTrue("its window's pictures outlived the display", pictures[0].isRecycled)
    assertTrue("the view keeps the last one", !pictures[1].isRecycled)
  }

  // RGBA_8888 for a TextureView, opaque or not (a SurfaceView's: scripts/native-gl-check.py).
  @Test fun aTextureViewsWindowIsRgba() = onTexture { _, surface -> assertEquals(1, EglFixture.ownFormat(surface)) }

  // A JNI method that failed tidies up with its exception pending: the caller gets it.
  @Test fun aPendingExceptionIsTheCallers() = onTexture { _, surface ->
    val thrown = runCatching { EglFixture.throwAndRelease(surface) }.exceptionOrNull()
    assertTrue("$thrown", thrown is IllegalStateException && thrown.message == "the app's own")
  }

  // ANativeWindow_fromSurface twice on one Surface: one window, whose size and format both references see.
  @Test fun aSurfaceAskedForTwiceIsOneWindow() = onTexture { _, surface -> assertEquals("ok", EglFixture.sameWindow(surface)) }

  // The next EGL surface of a window may be made before the last one is gone (a device refuses it, or has the same).
  @Test fun aWindowKeepsItsSizeForTheSurfaceThatIsLeft() = onTexture { _, surface -> assertEquals("ok", EglFixture.twoSurfaces(surface)) }

  // Threads that each ask for the window, draw into it and let it go: one window, and one of them has its buffer at a time.
  @Test fun aWindowIsSharedByThreads() = onTexture { _, surface -> assertEquals("ok", EglFixture.shared(surface)) }

  // eglDestroySurface on another thread while a frame is shown and the window has changed size. Which moment of the swap
  // it meets is chance, so it is tried many times, until enough have met one: on a busy computer that takes more of them.
  @Test fun aSurfaceDestroyedDuringASwapLeavesNoError() = onTexture { _, surface ->
    val result = EglFixture.destroyedWhileSwapping(surface, 200, 21)
    assertTrue(result, result.startsWith("ok "))
    assertTrue("$result met a swap", met(result) > 20)
  }

  private fun met(result: String) = result.removePrefix("ok ").substringBefore(' ').toInt()

  // The same with the end of the display, which takes the surface with it. No round may crash or keep the next one from drawing.
  @Test fun aDisplayEndedDuringASwapIsMadeAgain() {
    assumeTrue("the process may have other users of the display", apksim)
    val display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
    repeat(1000) { EGL14.eglTerminate(display) }  // the users other tests left
    onTexture { view, surface ->
      val result = EglFixture.endedWhileSwapping(surface, 100, 11)
      assertTrue(result, result.startsWith("ok "))
      assertTrue("$result met a swap", met(result) > 10)
      awaitQuarters(view, Color.BLUE)
    }
  }

  // A render thread, as an engine's: frames until it is stopped, and the surface freed for the next producer.
  @Test fun aRenderThreadDrawsUntilItIsStopped() = onTexture { view, surface ->
    val renderer = EglFixture.start(surface)
    assertTrue("the render thread did not start", renderer != 0L)
    try {
      val deadline = SystemClock.elapsedRealtime() + 20_000
      while (EglFixture.frames(renderer) in 0..2 && SystemClock.elapsedRealtime() < deadline) Thread.sleep(20)
      assertTrue("frames: ${EglFixture.frames(renderer)}", EglFixture.frames(renderer) >= 3)
      awaitQuarters(view, Color.BLUE)
    } finally {
      assertEquals("ok", EglFixture.stop(renderer))
    }
    assertEquals("ok", EglFixture.software(surface))
    awaitQuarters(view, Color.GREEN)
  }

  // An ImageReader's frame as a texture, as a Flutter engine shows a plugin's: AHardwareBuffer, EGLImage, samplerExternalOES.
  @Test fun aHardwareBufferIsAnExternalTexture() {
    val usage = HardwareBuffer.USAGE_GPU_SAMPLED_IMAGE or HardwareBuffer.USAGE_GPU_COLOR_OUTPUT
    ImageReader.newInstance(32, 24, ImageFormat.PRIVATE, 3, usage).use { reader ->
      quarters(reader.surface)
      val deadline = SystemClock.elapsedRealtime() + 20_000
      var image = reader.acquireNextImage()
      while (image == null && SystemClock.elapsedRealtime() < deadline) {
        Thread.sleep(10)
        image = reader.acquireNextImage()
      }
      image.use { it.hardwareBuffer!!.use { buffer -> assertEquals("ok", EglFixture.external(buffer)) } }
    }
  }

  // The ways a shader declares its external sampler, the draws, and a program from a binary: each samples its own texture.
  @Test fun aProgramSamplesTheTextureItDeclares() = assertEquals("ok", EglFixture.externalPrograms())

  // A SurfaceTexture no view shows, attached to a texture of a native context.
  @Test fun aSurfaceTexturesFrameIsAnExternalTexture() = onFrame { assertEquals("ok", EglFixture.surfaceTexture(it)) }

  // The same through Java's EGL14 and GLES20, on a unit that has a 2D texture bound last.
  @Test fun javasGlesSamplesAnExternalTexture() = onFrame { texture ->
    val display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
    val version = IntArray(2)
    assertTrue(EGL14.eglInitialize(display, version, 0, version, 1))
    try {
      val configs = arrayOfNulls<EGLConfig>(1)
      assertTrue(EGL14.eglChooseConfig(display, intArrayOf(EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT, EGL14.EGL_SURFACE_TYPE,
        EGL14.EGL_PBUFFER_BIT, EGL14.EGL_RED_SIZE, 8, EGL14.EGL_GREEN_SIZE, 8, EGL14.EGL_BLUE_SIZE, 8, EGL14.EGL_NONE), 0, configs, 0, 1, IntArray(1), 0))
      val context = EGL14.eglCreateContext(display, configs[0], EGL14.EGL_NO_CONTEXT, intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE), 0)
      val surface = EGL14.eglCreatePbufferSurface(display, configs[0], intArrayOf(EGL14.EGL_WIDTH, 16, EGL14.EGL_HEIGHT, 16, EGL14.EGL_NONE), 0)
      assertTrue(EGL14.eglMakeCurrent(display, surface, surface, context))
      try {
        drawExternal(texture)
      } finally {
        EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
        EGL14.eglDestroySurface(display, surface)
        EGL14.eglDestroyContext(display, context)
      }
    } finally {
      EGL14.eglTerminate(display)
    }
  }

  private fun drawExternal(texture: SurfaceTexture) {
    val names = IntArray(2)
    GLES20.glGenTextures(2, names, 0)
    texture.attachToGLContext(names[0])
    texture.updateTexImage()
    GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, names[1])
    GLES20.glTexImage2D(GLES20.GL_TEXTURE_2D, 0, GLES20.GL_RGBA, 1, 1, 0, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, bytes(0, -1, 0, -1))
    val program = GLES20.glCreateProgram()
    for ((type, source) in listOf(
      GLES20.GL_VERTEX_SHADER to "attribute vec2 position; varying vec2 at; uniform mat4 matrix;\n" +
        "void main() { gl_Position = vec4(position, 0.0, 1.0); at = (matrix * vec4(position * 0.5 + 0.5, 0.0, 1.0)).xy; }",
      GLES20.GL_FRAGMENT_SHADER to "#extension GL_OES_EGL_image_external : require\n" +
        "precision mediump float; varying vec2 at; uniform samplerExternalOES image; void main() { gl_FragColor = texture2D(image, at); }")) {
      val shader = GLES20.glCreateShader(type)
      GLES20.glShaderSource(shader, source)
      GLES20.glCompileShader(shader)
      GLES20.glAttachShader(program, shader)
    }
    GLES20.glBindAttribLocation(program, 0, "position")
    GLES20.glLinkProgram(program)
    val ok = IntArray(1)
    GLES20.glGetProgramiv(program, GLES20.GL_LINK_STATUS, ok, 0)
    assertEquals(GLES20.glGetProgramInfoLog(program), 1, ok[0])
    GLES20.glUseProgram(program)
    val matrix = FloatArray(16).also { texture.getTransformMatrix(it) }
    GLES20.glUniformMatrix4fv(GLES20.glGetUniformLocation(program, "matrix"), 1, false, matrix, 0)
    val corners = ByteBuffer.allocateDirect(24).order(ByteOrder.nativeOrder()).asFloatBuffer()
    corners.put(floatArrayOf(-1f, -1f, 3f, -1f, -1f, 3f)).rewind()
    GLES20.glVertexAttribPointer(0, 2, GLES20.GL_FLOAT, false, 0, corners)
    GLES20.glEnableVertexAttribArray(0)
    GLES20.glViewport(0, 0, 16, 16)
    GLES20.glDrawArrays(GLES20.GL_TRIANGLES, 0, 3)
    val seen = listOf(3 to 12, 12 to 12, 3 to 3, 12 to 3).map { (x, y) ->  // OpenGL's first row is the last
      val p = ByteBuffer.allocateDirect(4)
      GLES20.glReadPixels(x, y, 1, 1, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, p)
      Color.rgb(p[0].toInt() and 255, p[1].toInt() and 255, p[2].toInt() and 255)
    }
    assertTrue("the frame's quarters: ${seen.joinToString { "#%08x".format(it) }}", near(seen[0], Color.RED) && seen.drop(1).all { near(it, Color.BLUE) })
    assertEquals(GLES20.GL_NO_ERROR, GLES20.glGetError())
    texture.detachFromGLContext()
  }

  private fun bytes(vararg values: Byte): ByteBuffer = ByteBuffer.allocateDirect(values.size).put(values).apply { rewind() }

  /** Runs [body] with a SurfaceTexture no view shows, whose queue has a frame of [quarters]. */
  private fun onFrame(body: (SurfaceTexture) -> Unit) {
    val texture = SurfaceTexture(false)
    texture.setDefaultBufferSize(32, 24)
    val surface = Surface(texture)
    val came = CountDownLatch(1)
    texture.setOnFrameAvailableListener({ came.countDown() }, Handler(Looper.getMainLooper()))
    quarters(surface)
    assertTrue("no frame", came.await(20, TimeUnit.SECONDS))
    body(texture)
    surface.release()
    texture.release()
  }

  /** 32x24: blue with the top left quarter red. */
  private fun quarters(surface: Surface) {
    val c = surface.lockHardwareCanvas()
    c.drawColor(Color.BLUE)
    c.drawRect(0f, 0f, 16f, 12f, Paint().apply { color = Color.RED })
    surface.unlockCanvasAndPost(c)
  }

  // Canvas frames into a view's Surface: SurfaceTexture's, which TextureView.lockCanvas draws into as well.
  @Test fun aCanvasDrawsIntoTheTextureView() = onTexture { view, surface ->
    fun draw(c: Canvas, rest: Int) {
      c.drawColor(rest)
      c.drawRect(0f, 0f, c.width / 2f, c.height / 2f, Paint().apply { color = Color.RED })
    }
    surface.lockCanvas(null).let { draw(it, Color.GREEN); surface.unlockCanvasAndPost(it) }
    awaitQuarters(view, Color.GREEN)
    surface.lockHardwareCanvas().let { draw(it, Color.BLUE); surface.unlockCanvasAndPost(it) }
    awaitQuarters(view, Color.BLUE)
    surface.release()  // one producer at a time
    view.lockCanvas()!!.let { draw(it, Color.GREEN); view.unlockCanvasAndPost(it) }
    awaitQuarters(view, Color.GREEN)
  }

  /** Runs [body] with a TextureView on screen and a Surface of its SurfaceTexture. */
  private fun onTexture(body: (TextureView, Surface) -> Unit) {
    val context = InstrumentationRegistry.getInstrumentation().targetContext
    val intent = Intent(context, NativeSurfaceActivity::class.java).putExtra("auto", false)
    ActivityScenario.launch<NativeSurfaceActivity>(intent).use { scenario ->
      lateinit var view: TextureView
      scenario.onActivity { view = it.texture }
      val deadline = SystemClock.elapsedRealtime() + 20_000
      while (!view.isAvailable && SystemClock.elapsedRealtime() < deadline) {
        InstrumentationRegistry.getInstrumentation().waitForIdleSync()
        Thread.sleep(20)
      }
      assertTrue("the TextureView never got its SurfaceTexture", view.isAvailable)
      val surface = Surface(view.surfaceTexture)
      try {
        body(view, surface)
      } finally {
        surface.release()
      }
    }
  }

  /** Waits until the view shows [rest] with its top left quarter red. */
  private fun awaitQuarters(view: TextureView, rest: Int) {
    val deadline = SystemClock.elapsedRealtime() + 20_000
    var seen = ""
    while (SystemClock.elapsedRealtime() < deadline) {
      var bitmap: Bitmap? = null
      InstrumentationRegistry.getInstrumentation().runOnMainSync { bitmap = view.bitmap }
      val b = bitmap
      if (b != null) {
        val w = b.width
        val h = b.height
        val at = listOf(b.getPixel(w / 4, h / 4), b.getPixel(w * 3 / 4, h / 4), b.getPixel(w / 4, h * 3 / 4), b.getPixel(w * 3 / 4, h * 3 / 4))
        b.recycle()
        if (near(at[0], Color.RED) && at.drop(1).all { near(it, rest) }) return
        seen = at.joinToString { "#%08x".format(it) }
      }
      Thread.sleep(50)
    }
    throw AssertionError("the view shows $seen at its quarters, not red then #%08x".format(rest))
  }

  private fun near(colour: Int, want: Int): Boolean =
    Math.abs(Color.red(colour) - Color.red(want)) <= 8 && Math.abs(Color.green(colour) - Color.green(want)) <= 8 &&
      Math.abs(Color.blue(colour) - Color.blue(want)) <= 8
}
