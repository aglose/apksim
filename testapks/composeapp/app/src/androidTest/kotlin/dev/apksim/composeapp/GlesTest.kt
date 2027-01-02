package dev.apksim.composeapp

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.Rect
import android.graphics.SurfaceTexture
import android.media.ImageReader
import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.EGLContext
import android.opengl.EGLExt
import android.opengl.EGLSurface
import android.opengl.GLES20
import android.opengl.GLES30
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.view.Surface
import android.view.TextureView
import android.view.ViewGroup
import androidx.activity.ComponentActivity
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.nio.ByteBuffer
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import javax.microedition.khronos.egl.EGL10
import javax.microedition.khronos.egl.EGLConfig as EGLConfig10
import javax.microedition.khronos.egl.EGLContext as EGLContext10
import java.nio.ByteOrder
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Offscreen GLES 2, as a 3D viewer's device test renders: a pbuffer, a shader program, one triangle, read back with
 * glReadPixels. On apksim this reaches a real GLES (ANGLE on a Mac, Mesa on Linux), not Robolectric's stand-ins.
 */
@RunWith(AndroidJUnit4::class)
class GlesTest {
  @Test
  fun drawsATriangleIntoAPbuffer() {
    val dpy = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
    assertNotEquals(EGL14.EGL_NO_DISPLAY, dpy)
    val version = IntArray(2)
    assertTrue("eglInitialize: ${EGL14.eglGetError()}", EGL14.eglInitialize(dpy, version, 0, version, 1))
    try {
      val configs = arrayOfNulls<EGLConfig>(1)
      val count = IntArray(1)
      val attribs = intArrayOf(
        EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT, EGL14.EGL_SURFACE_TYPE, EGL14.EGL_PBUFFER_BIT,
        EGL14.EGL_RED_SIZE, 8, EGL14.EGL_GREEN_SIZE, 8, EGL14.EGL_BLUE_SIZE, 8, EGL14.EGL_ALPHA_SIZE, 8, EGL14.EGL_NONE)
      assertTrue(EGL14.eglChooseConfig(dpy, attribs, 0, configs, 0, 1, count, 0))
      assertEquals("configs", 1, count[0])
      val ctx = EGL14.eglCreateContext(dpy, configs[0], EGL14.EGL_NO_CONTEXT,
        intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE), 0)
      assertNotEquals("eglCreateContext: ${EGL14.eglGetError()}", EGL14.EGL_NO_CONTEXT, ctx)
      val surface = EGL14.eglCreatePbufferSurface(dpy, configs[0],
        intArrayOf(EGL14.EGL_WIDTH, SIZE, EGL14.EGL_HEIGHT, SIZE, EGL14.EGL_NONE), 0)
      assertNotEquals("eglCreatePbufferSurface: ${EGL14.eglGetError()}", EGL14.EGL_NO_SURFACE, surface)
      assertTrue(EGL14.eglMakeCurrent(dpy, surface, surface, ctx))
      try {
        android.util.Log.i("GlesTest", "EGL ${version[0]}.${version[1]}, ${GLES20.glGetString(GLES20.GL_RENDERER)}")
        val nativeVersion = LoaderFixture.glVersion()
        assertTrue("native GL version: $nativeVersion", nativeVersion?.startsWith("OpenGL ES") == true)
        assertEquals(GLES20.glGetString(GLES20.GL_VERSION), nativeVersion)
        drawAndCheck()
      } finally {
        EGL14.eglMakeCurrent(dpy, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
        assertEquals(null, LoaderFixture.glVersion())
        EGL14.eglDestroySurface(dpy, surface)
        EGL14.eglDestroyContext(dpy, ctx)
      }
    } finally {
      EGL14.eglTerminate(dpy)
    }
  }

  /**
   * A pbuffer from one short-lived thread after another, each leaving its context current, as a video player's
   * placeholder surface does per player. On a Mac ANGLE's desktop OpenGL display crashed the process here: it knew a
   * thread by an address the next thread got again.
   */
  @Test
  fun threadsThatComeAndGoEachGetAPbuffer() {
    val failed = java.util.Collections.synchronizedList(mutableListOf<String>())
    repeat(60) { n ->
      (0 until 3).map {
        Thread {
          try {
            val dpy = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
            val version = IntArray(2)
            check(EGL14.eglInitialize(dpy, version, 0, version, 1)) { "eglInitialize" }
            val configs = arrayOfNulls<EGLConfig>(1)
            EGL14.eglChooseConfig(dpy, intArrayOf(EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT, EGL14.EGL_SURFACE_TYPE,
              EGL14.EGL_PBUFFER_BIT, EGL14.EGL_NONE), 0, configs, 0, 1, IntArray(1), 0)
            val ctx = EGL14.eglCreateContext(dpy, configs[0], EGL14.EGL_NO_CONTEXT,
              intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE), 0)
            val surface = EGL14.eglCreatePbufferSurface(dpy, configs[0],
              intArrayOf(EGL14.EGL_WIDTH, 1, EGL14.EGL_HEIGHT, 1, EGL14.EGL_NONE), 0)
            check(surface != EGL14.EGL_NO_SURFACE) { "eglCreatePbufferSurface: ${EGL14.eglGetError()}" }
            check(EGL14.eglMakeCurrent(dpy, surface, surface, ctx)) { "eglMakeCurrent: ${EGL14.eglGetError()}" }
            GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
            GLES20.glFinish()
            EGL14.eglDestroySurface(dpy, surface)
            EGL14.eglDestroyContext(dpy, ctx)
          } catch (e: IllegalStateException) {
            failed += "thread $n: ${e.message}"
          }
        }.apply { start() }
      }.forEach { it.join() }
    }
    assertEquals(emptyList<String>(), failed.toList())
  }

  /**
   * The display counts its users, as Android's does: a context works after another user's eglTerminate, and one nobody
   * destroyed is freed by the last. That is on apksim only: on a device the app's own renderer may be a user too.
   */
  @Test
  fun theDisplayGoesWithItsLastUser() {
    val dpy = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
    val apksim = System.getProperties().stringPropertyNames().any { it.startsWith("apksim.") }
    if (apksim) repeat(1000) { EGL14.eglTerminate(dpy) }  // the users other tests left
    val version = IntArray(2)
    repeat(2) { assertTrue("eglInitialize: ${EGL14.eglGetError()}", EGL14.eglInitialize(dpy, version, 0, version, 1)) }
    assertEquals(1, version[0])
    val configs = arrayOfNulls<EGLConfig>(1)
    assertTrue(EGL14.eglChooseConfig(dpy, intArrayOf(EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT, EGL14.EGL_SURFACE_TYPE,
      EGL14.EGL_PBUFFER_BIT, EGL14.EGL_NONE), 0, configs, 0, 1, IntArray(1), 0))
    val ctx = EGL14.eglCreateContext(dpy, configs[0], EGL14.EGL_NO_CONTEXT, intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE), 0)
    val surface = EGL14.eglCreatePbufferSurface(dpy, configs[0], intArrayOf(EGL14.EGL_WIDTH, 1, EGL14.EGL_HEIGHT, 1, EGL14.EGL_NONE), 0)
    assertTrue(EGL14.eglTerminate(dpy))
    assertTrue("eglMakeCurrent after another user's eglTerminate: ${EGL14.eglGetError()}", EGL14.eglMakeCurrent(dpy, surface, surface, ctx))
    GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
    assertEquals(GLES20.GL_NO_ERROR, GLES20.glGetError())
    EGL14.eglMakeCurrent(dpy, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
    assertTrue(EGL14.eglTerminate(dpy))
    if (apksim) assertTrue("eglTerminate of a display nobody uses", EGL14.eglTerminate(dpy))
    assertTrue(EGL14.eglInitialize(dpy, version, 0, version, 1))
    try {
      if (apksim) assertTrue("the context outlived the display", !EGL14.eglMakeCurrent(dpy, surface, surface, ctx))
    } finally {
      EGL14.eglMakeCurrent(dpy, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
      EGL14.eglTerminate(dpy)
    }
  }

  /**
   * A thread that ends with a context current lets go of it. On a Mac it stayed current for good, and ANGLE's display does not
   * end while one is: a context made after that was still there after the last eglTerminate.
   */
  @Test
  fun aThreadThatEndsLetsGoOfItsContext() {
    assumeTrue(Build.FINGERPRINT == "robolectric")
    val dpy = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
    repeat(1000) { EGL14.eglTerminate(dpy) }  // the users other tests left
    val version = IntArray(2)
    val configs = arrayOfNulls<EGLConfig>(1)
    val none = EGL14.EGL_NO_SURFACE
    fun context(): Pair<EGLContext, EGLSurface> {
      assertTrue(EGL14.eglInitialize(dpy, version, 0, version, 1))
      assertTrue(EGL14.eglChooseConfig(dpy, intArrayOf(EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT, EGL14.EGL_SURFACE_TYPE,
        EGL14.EGL_PBUFFER_BIT, EGL14.EGL_NONE), 0, configs, 0, 1, IntArray(1), 0))
      return EGL14.eglCreateContext(dpy, configs[0], EGL14.EGL_NO_CONTEXT, intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE), 0) to
        EGL14.eglCreatePbufferSurface(dpy, configs[0], intArrayOf(EGL14.EGL_WIDTH, 1, EGL14.EGL_HEIGHT, 1, EGL14.EGL_NONE), 0)
    }
    val (left, itsSurface) = context()
    onAThread { assertTrue(EGL14.eglMakeCurrent(dpy, itsSurface, itsSurface, left)) }
    EGL14.eglTerminate(dpy)
    // The system's thread ends a moment after Java's, so the first look may be too early.
    val until = System.nanoTime() + 3_000_000_000
    var there: Boolean
    do {
      val (ctx, surface) = context()
      EGL14.eglTerminate(dpy)
      assertTrue(EGL14.eglInitialize(dpy, version, 0, version, 1))
      there = EGL14.eglMakeCurrent(dpy, surface, surface, ctx) || EGL14.eglMakeCurrent(dpy, none, none, ctx)
      EGL14.eglMakeCurrent(dpy, none, none, EGL14.EGL_NO_CONTEXT)
      EGL14.eglTerminate(dpy)
      if (there) Thread.sleep(20)
    } while (there && System.nanoTime() < until)
    assertTrue("the display did not end after such a thread", !there)
  }

  /** Makes an ES 3 context and a pbuffer, or a surface on [window], current on this thread for [body]. */
  private fun <T> inEs3Context(window: Any? = null, body: () -> T): T {
    val dpy = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
    val version = IntArray(2)
    check(EGL14.eglInitialize(dpy, version, 0, version, 1)) { "eglInitialize" }
    val configs = arrayOfNulls<EGLConfig>(1)
    val attribs = intArrayOf(EGL14.EGL_RENDERABLE_TYPE, 0x40 /* EGL_OPENGL_ES3_BIT_KHR */, EGL14.EGL_SURFACE_TYPE, EGL14.EGL_PBUFFER_BIT or EGL14.EGL_WINDOW_BIT,
      EGL14.EGL_RED_SIZE, 8, EGL14.EGL_GREEN_SIZE, 8, EGL14.EGL_BLUE_SIZE, 8, EGL14.EGL_ALPHA_SIZE, 8, EGL14.EGL_NONE)
    check(EGL14.eglChooseConfig(dpy, attribs, 0, configs, 0, 1, IntArray(1), 0)) { "eglChooseConfig" }
    val ctx = EGL14.eglCreateContext(dpy, configs[0], EGL14.EGL_NO_CONTEXT,
      intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 3, EGL14.EGL_NONE), 0)
    val surface = if (window != null) EGL14.eglCreateWindowSurface(dpy, configs[0], window, intArrayOf(EGL14.EGL_NONE), 0)
      else EGL14.eglCreatePbufferSurface(dpy, configs[0], intArrayOf(EGL14.EGL_WIDTH, SIZE, EGL14.EGL_HEIGHT, SIZE, EGL14.EGL_NONE), 0)
    check(EGL14.eglMakeCurrent(dpy, surface, surface, ctx)) { "eglMakeCurrent: ${EGL14.eglGetError()}" }
    try {
      return body()
    } finally {
      EGL14.eglMakeCurrent(dpy, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
      EGL14.eglDestroySurface(dpy, surface)
      EGL14.eglDestroyContext(dpy, ctx)
      EGL14.eglTerminate(dpy)
    }
  }

  /**
   * The context is the thread's, whoever asks (issue 897): native code reads the version, the extensions and the errors
   * Java reads, and nothing on a thread without a context or once it is released.
   */
  @Test
  fun nativeCodeAsksTheContextJavaMadeCurrent() {
    val none = listOf<String?>("0.0")
    assertEquals("before", none, MissingFixture.glQueries().toList())
    inEs3Context {
      val n = IntArray(3)
      GLES20.glGetIntegerv(GLES30.GL_MAJOR_VERSION, n, 0)
      GLES20.glGetIntegerv(GLES30.GL_MINOR_VERSION, n, 1)
      GLES20.glGetIntegerv(GLES30.GL_NUM_EXTENSIONS, n, 2)
      val java = listOf<String?>("${n[0]}.${n[1]}") + (0 until n[2]).map { GLES30.glGetStringi(GLES20.GL_EXTENSIONS, it) }
      assertTrue("version and extensions: $java", n[0] == 3 && n[2] > 0 && java.none { it.isNullOrEmpty() })
      assertEquals(java, MissingFixture.glQueries().toList())
      GLES20.glEnable(0x7fff)
      assertEquals("Java's error, in native code", GLES20.GL_INVALID_ENUM, MissingFixture.glError())
      assertEquals("and only once", GLES20.GL_NO_ERROR, GLES20.glGetError())
      var other = emptyList<String?>()
      Thread { other = MissingFixture.glQueries().toList() }.apply { start() }.join()
      assertEquals("on a thread without a context", none, other)
    }
    assertEquals("released", none, MissingFixture.glQueries().toList())
    assertEquals("released", GLES20.GL_NO_ERROR, MissingFixture.glError())
  }

  /**
   * A multisampled framebuffer invalidated, cleared, resolved, drawn on (behind what its depth buffer has) and resolved
   * again (issue 1141). The Android emulator's ANGLE lost the picture at each step: native/msaaresolve.c. On a Mac in CI by
   * native-loader-check.sh.
   */
  @Test
  fun aMultisampledFramebufferKeepsWhatIsDrawn() = inEs3Context {
    val side = 600  // a small one kept its samples by luck
    val names = IntArray(6)
    GLES20.glGenFramebuffers(3, names, 0)
    GLES20.glGenRenderbuffers(3, names, 3)
    val (ms, first, second) = names
    fun target(framebuffer: Int, attachment: Int, renderbuffer: Int, format: Int, samples: Int) {
      GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, framebuffer)
      GLES20.glBindRenderbuffer(GLES20.GL_RENDERBUFFER, renderbuffer)
      GLES30.glRenderbufferStorageMultisample(GLES20.GL_RENDERBUFFER, samples, format, side, side)
      GLES20.glFramebufferRenderbuffer(GLES20.GL_FRAMEBUFFER, attachment, GLES20.GL_RENDERBUFFER, renderbuffer)
    }
    val depth = IntArray(1).also { GLES20.glGenRenderbuffers(1, it, 0) }[0]
    target(first, GLES20.GL_COLOR_ATTACHMENT0, names[4], GLES30.GL_RGBA8, 0)
    target(second, GLES20.GL_COLOR_ATTACHMENT0, names[5], GLES30.GL_RGBA8, 0)
    target(ms, GLES20.GL_COLOR_ATTACHMENT0, names[3], GLES30.GL_RGBA8, 4)
    target(ms, GLES30.GL_DEPTH_STENCIL_ATTACHMENT, depth, GLES30.GL_DEPTH24_STENCIL8, 4)
    assertEquals(GLES20.GL_FRAMEBUFFER_COMPLETE, GLES20.glCheckFramebufferStatus(GLES20.GL_FRAMEBUFFER))
    fun resolve(to: Int) {
      GLES20.glBindFramebuffer(GLES30.GL_DRAW_FRAMEBUFFER, to)
      GLES30.glBlitFramebuffer(0, 0, side, side, 0, 0, side, side, GLES20.GL_COLOR_BUFFER_BIT, GLES20.GL_NEAREST)
      val bound = IntArray(3)
      GLES20.glGetIntegerv(GLES30.GL_READ_FRAMEBUFFER_BINDING, bound, 0)
      GLES20.glGetIntegerv(GLES30.GL_DRAW_FRAMEBUFFER_BINDING, bound, 1)
      GLES20.glGetIntegerv(GLES20.GL_RENDERBUFFER_BINDING, bound, 2)
      assertEquals("what is bound after a resolve", listOf(ms, to, depth), bound.toList())
      GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, ms)
    }
    fun colours(framebuffer: Int): Map<Int, Int> {
      GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, framebuffer)
      val pixels = ByteBuffer.allocateDirect(side * side * 4).order(ByteOrder.LITTLE_ENDIAN)
      GLES20.glReadPixels(0, 0, side, side, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, pixels)
      GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, ms)
      return pixels.asIntBuffer().let { b -> (0 until b.limit()).groupingBy { b[it] }.eachCount() }
    }
    val red = 0xff0000ff.toInt()
    val green = 0xff00ff00.toInt()
    GLES30.glInvalidateFramebuffer(GLES20.GL_FRAMEBUFFER, 1, intArrayOf(GLES20.GL_COLOR_ATTACHMENT0), 0)
    GLES20.glClearColor(1f, 0f, 0f, 1f)
    GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT or GLES20.GL_DEPTH_BUFFER_BIT)
    GLES20.glEnable(GLES20.GL_SCISSOR_TEST)
    GLES20.glScissor(0, 0, side, side / 2)
    GLES20.glClearDepthf(0.25f)  // the lower half is near
    GLES20.glClear(GLES20.GL_DEPTH_BUFFER_BIT)
    GLES20.glDisable(GLES20.GL_SCISSOR_TEST)
    resolve(first)
    assertEquals("invalidated, cleared and resolved", mapOf(red to side * side), colours(first))
    GLES20.glViewport(0, 0, side, side)
    GLES20.glEnable(GLES20.GL_DEPTH_TEST)
    GLES20.glUseProgram(greenProgram())
    val corners = ByteBuffer.allocateDirect(24).order(ByteOrder.nativeOrder()).asFloatBuffer().put(floatArrayOf(-1f, -1f, 3f, -1f, -1f, 3f)).apply { rewind() }
    GLES20.glVertexAttribPointer(0, 2, GLES20.GL_FLOAT, false, 0, corners)
    GLES20.glEnableVertexAttribArray(0)
    GLES20.glDrawArrays(GLES20.GL_TRIANGLES, 0, 3)
    resolve(second)
    assertEquals("drawn on and resolved again", mapOf(red to side * side / 2, green to side * side / 2), colours(second))
    assertEquals(GLES20.GL_NO_ERROR, GLES20.glGetError())
  }

  private fun greenProgram(): Int {
    val program = GLES20.glCreateProgram()
    GLES20.glAttachShader(program, shader(GLES20.GL_VERTEX_SHADER, "attribute vec2 position; void main() { gl_Position = vec4(position, 0.0, 1.0); }"))
    GLES20.glAttachShader(program, shader(GLES20.GL_FRAGMENT_SHADER, "precision mediump float; void main() { gl_FragColor = vec4(0.0, 1.0, 0.0, 1.0); }"))
    GLES20.glBindAttribLocation(program, 0, "position")
    GLES20.glLinkProgram(program)
    return program
  }

  /** Native code draws in Java's context, on several threads at once with one of their own each. */
  @Test
  fun nativeCodeDrawsInTheContextJavaMadeCurrent() {
    assertEquals("ok", inEs3Context { MissingFixture.glDraw() })
    val results = java.util.Collections.synchronizedList(mutableListOf<String>())
    repeat(10) {
      (0 until 3).map { Thread { results += try { inEs3Context { MissingFixture.glDraw() } } catch (e: IllegalStateException) { "${e.message}" } }.apply { start() } }.forEach { it.join() }
    }
    assertEquals(List(30) { "ok" }, results.toList())
  }

  /** What native code draws into a view's window is what the view shows, once Java swaps it (issues 897 and 900). */
  @Test
  fun aViewShowsWhatNativeCodeDraws() = withView { view ->
    onAThread {
      inEs3Context(view.surfaceTexture) {
        assertEquals("ok", MissingFixture.glDraw())  // green, at the end
        swap()
        assertEquals("native code's context after a swap", "3.", MissingFixture.glQueries()[0]?.take(2))
      }
    }
    assertEquals(Color.GREEN, checkNotNull(view.getBitmap(SIZE, SIZE)).getPixel(8, 8))
  }

  /** Another user's eglTerminate leaves a view's window working: the display has a user left (issue 900's windows). */
  @Test
  fun aViewsWindowOutlivesAnotherUsersEglTerminate() = withView { view ->
    onAThread {
      inEs3Context(view.surfaceTexture) {
        val dpy = EGL14.eglGetCurrentDisplay()
        val version = IntArray(2)
        assertTrue(EGL14.eglInitialize(dpy, version, 0, version, 1))
        assertTrue(EGL14.eglTerminate(dpy))
        GLES20.glClearColor(0f, 1f, 0f, 1f)
        GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
        swap()
      }
    }
    assertEquals(Color.GREEN, checkNotNull(view.getBitmap(SIZE, SIZE)).getPixel(8, 8))
  }

  /**
   * A picture of EGL's that is being read keeps its pixels while more are drawn, resized and the window destroyed, as a
   * Canvas's does (SurfaceCanvasTest); it goes with its window, and the last one with the view.
   */
  @Test
  fun aPictureBeingReadIsNotDrawnInto() = withView { view ->
    val texture = checkNotNull(view.surfaceTexture)
    val output = Bitmap.createBitmap(SIZE, SIZE, Bitmap.Config.ARGB_8888)
    val read = mutableListOf<Bitmap>()
    fun draw(meanwhile: () -> Unit) = view.draw(object : Canvas(output) {
      override fun drawBitmap(bitmap: Bitmap, src: Rect?, dst: Rect, paint: Paint?) {
        read += bitmap
        meanwhile()
        super.drawBitmap(bitmap, src, dst, paint)
      }
    })
    fun frames(vararg colors: Int) = colors.forEach {
      GLES20.glClearColor(Color.red(it) / 255f, Color.green(it) / 255f, Color.blue(it) / 255f, 1f)
      GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
      swap()
    }
    onAThread {
      inEs3Context(texture) {
        frames(Color.RED)
        draw {
          frames(*IntArray(12) { Color.BLUE })
          texture.setDefaultBufferSize(SIZE / 2, SIZE / 2)
          frames(*IntArray(6) { Color.GREEN })
        }
      }
    }
    assertEquals("the picture that was read", Color.RED, output.getPixel(8, 8))
    assertTrue("it is freed with its window", read[0].isRecycled)
    draw {}
    assertEquals("the last one", Color.GREEN, output.getPixel(8, 8))
    assertTrue("its window is gone, and the view still has it", !read[1].isRecycled)
    (view.parent as ViewGroup).removeView(view)
    assertTrue("until the view goes too", read[1].isRecycled)
  }

  /** A TextureView of [SIZE] pixels. A software draw makes its texture on apksim; a device needs a hardware one. */
  private fun withView(body: (TextureView) -> Unit) {
    assumeTrue(Build.FINGERPRINT == "robolectric")
    ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
      scenario.onActivity { activity ->
        val view = TextureView(activity)
        activity.setContentView(view)
        view.layout(0, 0, SIZE, SIZE)
        view.draw(Canvas())
        body(view)
      }
    }
  }

  private fun onAThread(body: () -> Unit) {
    val task = java.util.concurrent.FutureTask(body, Unit)
    Thread(task).start()
    task.get(20, java.util.concurrent.TimeUnit.SECONDS)
  }

  private fun swap() = assertTrue(EGL14.eglSwapBuffers(EGL14.eglGetCurrentDisplay(), EGL14.eglGetCurrentSurface(EGL14.EGL_DRAW)))

  /**
   * WebRTC's EglBase asks for a config without a surface type, which EGL takes to mean window surfaces (on apksim a window
   * surface is a pbuffer of its size). Mesa's surfaceless EGL has no window configs, so apksim must still find one.
   */
  @Test
  fun aConfigWithoutASurfaceTypeIsFound() {
    val dpy = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
    val version = IntArray(2)
    assertTrue(EGL14.eglInitialize(dpy, version, 0, version, 1))
    try {
      val configs = arrayOfNulls<EGLConfig>(1)
      val count = IntArray(1)
      val plain = intArrayOf(EGL14.EGL_RED_SIZE, 8, EGL14.EGL_GREEN_SIZE, 8, EGL14.EGL_BLUE_SIZE, 8,
        EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT, 0x3142 /* EGL_RECORDABLE_ANDROID */, 1, EGL14.EGL_NONE)
      assertTrue(EGL14.eglChooseConfig(dpy, plain, 0, configs, 0, 1, count, 0))
      assertEquals("configs", 1, count[0])
    } finally {
      EGL14.eglTerminate(dpy)
    }
  }

  /**
   * A chooser that asks for no alpha size gets configs with and without one to pick from, as on a device: libGDX's looks
   * for exactly 8, 8, 8 and 0. ANGLE's all have alpha, so a game's GLSurfaceView found none and ended the app.
   */
  @Test
  fun configsWithAndWithoutAlphaAreOffered() {
    val dpy = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
    val version = IntArray(2)
    assertTrue(EGL14.eglInitialize(dpy, version, 0, version, 1))
    try {
      val attributes = intArrayOf(EGL14.EGL_RED_SIZE, 4, EGL14.EGL_GREEN_SIZE, 4, EGL14.EGL_BLUE_SIZE, 4,
        EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT, EGL14.EGL_NONE)
      val all = IntArray(1)
      assertTrue(EGL14.eglChooseConfig(dpy, attributes, 0, null, 0, 0, all, 0))
      val configs = arrayOfNulls<EGLConfig>(all[0])
      val count = IntArray(1)
      assertTrue(EGL14.eglChooseConfig(dpy, attributes, 0, configs, 0, configs.size, count, 0))
      assertEquals("as many as were counted", all[0], count[0])
      fun size(config: EGLConfig?, attribute: Int) = IntArray(1).also { assertTrue(EGL14.eglGetConfigAttrib(dpy, config, attribute, it, 0)) }[0]
      val rgb8 = configs.filter { c -> listOf(EGL14.EGL_RED_SIZE, EGL14.EGL_GREEN_SIZE, EGL14.EGL_BLUE_SIZE).all { size(c, it) == 8 } }
      assertTrue("RGBA 8888", rgb8.any { size(it, EGL14.EGL_ALPHA_SIZE) == 8 })
      val opaque = rgb8.firstOrNull { size(it, EGL14.EGL_ALPHA_SIZE) == 0 && size(it, EGL14.EGL_DEPTH_SIZE) >= 16 }
      assertNotNull("RGBX 8888 with depth", opaque)
      assertEquals("buffer size", 24, size(opaque, EGL14.EGL_BUFFER_SIZE))
      val surface = EGL14.eglCreatePbufferSurface(dpy, opaque, intArrayOf(EGL14.EGL_WIDTH, 8, EGL14.EGL_HEIGHT, 8, EGL14.EGL_NONE), 0)
      val context = EGL14.eglCreateContext(dpy, opaque, EGL14.EGL_NO_CONTEXT, intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE), 0)
      assertTrue(EGL14.eglMakeCurrent(dpy, surface, surface, context))
      GLES20.glClearColor(0f, 1f, 0f, 1f)
      GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
      val pixels = ByteBuffer.allocateDirect(4)
      GLES20.glReadPixels(4, 4, 1, 1, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, pixels)
      assertEquals("green", 0xff, pixels.get(1).toInt() and 0xff)
      // A window, as a game has. Its surface keeps the config, to be made again when the window's size changes (EglWindow).
      val texture = SurfaceTexture(false)
      texture.setDefaultBufferSize(16, 12)
      val producer = Surface(texture)
      val window = EGL14.eglCreateWindowSurface(dpy, opaque, producer, intArrayOf(EGL14.EGL_NONE), 0)
      assertNotEquals(EGL14.EGL_NO_SURFACE, window)
      assertTrue(EGL14.eglMakeCurrent(dpy, window, window, context))
      assertEquals(16 to 12, querySize(dpy, window))
      GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
      texture.setDefaultBufferSize(32, 24)
      assertTrue(EGL14.eglSwapBuffers(dpy, window))
      assertEquals("the window's new size", 32 to 24, querySize(dpy, window))
      EGL14.eglMakeCurrent(dpy, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
      EGL14.eglDestroySurface(dpy, window)
      producer.release()
      texture.release()
      EGL14.eglDestroySurface(dpy, surface)
      EGL14.eglDestroyContext(dpy, context)
    } finally {
      EGL14.eglTerminate(dpy)
    }
  }

  /**
   * libGDX takes a config with four samples when there is one (its chooser reads them all back), and Mesa has some for a
   * pbuffer that nothing can be drawn into: a game's GLSurfaceView stayed black. What is handed out can be drawn into.
   */
  @Test
  fun aConfigWithSamplesCanBeDrawnInto() {
    val dpy = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
    val version = IntArray(2)
    assertTrue(EGL14.eglInitialize(dpy, version, 0, version, 1))
    try {
      val attributes = intArrayOf(EGL14.EGL_RED_SIZE, 8, EGL14.EGL_GREEN_SIZE, 8, EGL14.EGL_BLUE_SIZE, 8, EGL14.EGL_SAMPLES, 4,
        EGL14.EGL_SURFACE_TYPE, EGL14.EGL_PBUFFER_BIT, EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT, EGL14.EGL_NONE)
      val configs = arrayOfNulls<EGLConfig>(1)
      val all = IntArray(1)
      val count = IntArray(1)
      assertTrue(EGL14.eglChooseConfig(dpy, attributes, 0, null, 0, 0, all, 0))
      assertTrue(EGL14.eglChooseConfig(dpy, attributes, 0, configs, 0, 1, count, 0))
      assertEquals("configs that fit, of ${all[0]}", minOf(1, all[0]), count[0])
      if (count[0] == 0) return
      val surface = EGL14.eglCreatePbufferSurface(dpy, configs[0], intArrayOf(EGL14.EGL_WIDTH, 8, EGL14.EGL_HEIGHT, 8, EGL14.EGL_NONE), 0)
      val context = EGL14.eglCreateContext(dpy, configs[0], EGL14.EGL_NO_CONTEXT, intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE), 0)
      assertTrue(EGL14.eglMakeCurrent(dpy, surface, surface, context))
      GLES20.glClearColor(0f, 1f, 0f, 1f)
      GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
      val pixels = ByteBuffer.allocateDirect(4)
      GLES20.glReadPixels(4, 4, 1, 1, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, pixels)
      assertEquals("glGetError", GLES20.GL_NO_ERROR, GLES20.glGetError())
      assertEquals("green", 0xff, pixels.get(1).toInt() and 0xff)
      EGL14.eglMakeCurrent(dpy, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
      EGL14.eglDestroySurface(dpy, surface)
      EGL14.eglDestroyContext(dpy, context)
    } finally {
      EGL14.eglTerminate(dpy)
    }
  }

  /**
   * The legacy EGL10 API, as an older camera preview renders into a SurfaceTexture (issue 574): its implementation class
   * initialised through an unshadowed native and ended the app. A window surface made from a SurfaceTexture, a context
   * (version 2), clear, read back, swap.
   */
  @Test
  fun egl10RendersIntoAWindowSurfaceOfASurfaceTexture() {
    val egl = EGLContext10.getEGL() as EGL10
    val dpy = egl.eglGetDisplay(EGL10.EGL_DEFAULT_DISPLAY)
    assertNotEquals(EGL10.EGL_NO_DISPLAY, dpy)
    val version = IntArray(2)
    assertTrue("eglInitialize: ${egl.eglGetError()}", egl.eglInitialize(dpy, version))
    val texture = android.graphics.SurfaceTexture(0)
    texture.setDefaultBufferSize(64, 64)
    try {
      val configs = arrayOfNulls<EGLConfig10>(1)
      val count = IntArray(1)
      val attribs = intArrayOf(EGL10.EGL_RED_SIZE, 8, EGL10.EGL_GREEN_SIZE, 8, EGL10.EGL_BLUE_SIZE, 8,
        EGL10.EGL_ALPHA_SIZE, 8, 0x3040 /* EGL_RENDERABLE_TYPE */, 4 /* ES2 */, EGL10.EGL_NONE)
      assertTrue(egl.eglChooseConfig(dpy, attribs, configs, 1, count))
      assertEquals("configs", 1, count[0])
      val ctx = egl.eglCreateContext(dpy, configs[0], EGL10.EGL_NO_CONTEXT,
        intArrayOf(0x3098 /* EGL_CONTEXT_CLIENT_VERSION */, 2, EGL10.EGL_NONE))
      assertNotEquals("eglCreateContext: ${egl.eglGetError()}", EGL10.EGL_NO_CONTEXT, ctx)
      val surface = egl.eglCreateWindowSurface(dpy, configs[0], texture, null)
      assertNotEquals("eglCreateWindowSurface: ${egl.eglGetError()}", EGL10.EGL_NO_SURFACE, surface)
      val size = IntArray(2)
      assertTrue(egl.eglQuerySurface(dpy, surface, EGL10.EGL_WIDTH, size))
      assertEquals("EGL10 SurfaceTexture width", 64, size[0])
      assertTrue(egl.eglQuerySurface(dpy, surface, EGL10.EGL_HEIGHT, size))
      assertEquals("EGL10 SurfaceTexture height", 64, size[0])
      assertTrue(egl.eglMakeCurrent(dpy, surface, surface, ctx))
      try {
        assertEquals(ctx, egl.eglGetCurrentContext())
        GLES20.glClearColor(0f, 1f, 0f, 1f)
        GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
        val px = ByteBuffer.allocateDirect(4).order(ByteOrder.nativeOrder())
        GLES20.glReadPixels(0, 0, 1, 1, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, px)
        assertEquals("green", 255, px.get(1).toInt() and 0xff)
        assertEquals("red", 0, px.get(0).toInt() and 0xff)
        assertTrue(egl.eglSwapBuffers(dpy, surface))
      } finally {
        egl.eglMakeCurrent(dpy, EGL10.EGL_NO_SURFACE, EGL10.EGL_NO_SURFACE, EGL10.EGL_NO_CONTEXT)
        egl.eglDestroySurface(dpy, surface)
        egl.eglDestroyContext(dpy, ctx)
      }
    } finally {
      texture.release()
      egl.eglTerminate(dpy)
    }
  }

  /**
   * Java EGL14 drawing into ImageReader.getSurface() (issue 1146): buffer size matches the reader,
   * OnImageAvailableListener fires on swap, pixels arrive right-side-up with format alpha rules, and
   * eglPresentationTimeANDROID sets the image timestamp.
   */
  @Test
  fun javaEglDrawsIntoAnImageReader() {
    val ht = HandlerThread("gles-reader").apply { start() }
    val reader = ImageReader.newInstance(64, 48, PixelFormat.RGBA_8888, 3)
    val rgbx = ImageReader.newInstance(32, 24, PixelFormat.RGBX_8888, 2)
    val rgb565 = ImageReader.newInstance(32, 24, PixelFormat.RGB_565, 2)
    val direct = ImageReader.newInstance(16, 16, PixelFormat.RGBA_8888, 2)
    val dpy = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
    val version = IntArray(2)
    assertTrue(EGL14.eglInitialize(dpy, version, 0, version, 1))
    try {
      val configs = arrayOfNulls<EGLConfig>(1)
      val count = IntArray(1)
      val attribs = intArrayOf(
        EGL14.EGL_RED_SIZE, 8, EGL14.EGL_GREEN_SIZE, 8, EGL14.EGL_BLUE_SIZE, 8, EGL14.EGL_ALPHA_SIZE, 8,
        EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT, EGL14.EGL_NONE)
      assertTrue(EGL14.eglChooseConfig(dpy, attribs, 0, configs, 0, 1, count, 0))
      val ctx = EGL14.eglCreateContext(dpy, configs[0], EGL14.EGL_NO_CONTEXT,
        intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE), 0)
      try {
        val arrived = CountDownLatch(1)
        val heard = AtomicInteger()
        reader.setOnImageAvailableListener({
          heard.incrementAndGet()
          arrived.countDown()
        }, Handler(ht.looper))

        val s = EGL14.eglCreateWindowSurface(dpy, configs[0], reader.surface, intArrayOf(EGL14.EGL_NONE), 0)
        assertNotEquals(EGL14.EGL_NO_SURFACE, s)
        try {
          assertEquals(64 to 48, querySize(dpy, s))
          assertTrue(EGL14.eglMakeCurrent(dpy, s, s, ctx))
          // Premultiplied blue with 0.5 alpha background, red opaque top-left quarter (GL y=24..48 is top half).
          GLES20.glDisable(GLES20.GL_SCISSOR_TEST)
          GLES20.glClearColor(0f, 0f, 0.5f, 0.5f)
          GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
          GLES20.glEnable(GLES20.GL_SCISSOR_TEST)
          GLES20.glScissor(0, 24, 32, 24)
          GLES20.glClearColor(1f, 0f, 0f, 1f)
          GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
          GLES20.glDisable(GLES20.GL_SCISSOR_TEST)
          assertTrue(EGLExt.eglPresentationTimeANDROID(dpy, s, 123_456_789L))
          assertTrue(EGL14.eglSwapBuffers(dpy, s))

          assertTrue("OnImageAvailableListener never fired", arrived.await(10, TimeUnit.SECONDS))
          assertTrue("heard=$heard", heard.get() >= 1)
          reader.acquireNextImage().use { img ->
            assertTrue("acquireNextImage returned null", img != null)
            assertEquals(64, img!!.width)
            assertEquals(48, img.height)
            assertEquals(123_456_789L, img.timestamp)
            val bmp = imageToBitmap(img)
            try {
              assertEquals("top-left red", Color.RED, bmp.getPixel(8, 6))
              val br = bmp.getPixel(56, 42)
              assertEquals("bottom-right blue", Color.BLUE and 0x00ffffff, br and 0x00ffffff)
              val alpha = Color.alpha(br)
              assertTrue("bottom-right alpha preserved (~128), got $alpha", alpha in 126..130)
            } finally {
              bmp.recycle()
            }
          }

          // Closing the reader stops further swaps from crashing or failing.
          reader.close()
          assertTrue(EGL14.eglSwapBuffers(dpy, s))
        } finally {
          EGL14.eglMakeCurrent(dpy, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
          EGL14.eglDestroySurface(dpy, s)
        }

        // RGBX_8888 forces opaque alpha even with an alpha EGLConfig.
        val sRgbx = EGL14.eglCreateWindowSurface(dpy, configs[0], rgbx.surface, intArrayOf(EGL14.EGL_NONE), 0)
        try {
          assertEquals(32 to 24, querySize(dpy, sRgbx))
          assertTrue(EGL14.eglMakeCurrent(dpy, sRgbx, sRgbx, ctx))
          GLES20.glClearColor(0f, 1f, 0f, 0.25f)
          GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
          assertTrue(EGLExt.eglPresentationTimeANDROID(dpy, sRgbx, 555_000L))
          assertTrue(EGL14.eglSwapBuffers(dpy, sRgbx))
          rgbx.acquireNextImage().use { img ->
            assertTrue("RGBX image null", img != null)
            assertEquals(555_000L, img!!.timestamp)
            val bmp = imageToBitmap(img)
            try {
              assertEquals("RGBX green opaque", Color.GREEN, bmp.getPixel(4, 4))
            } finally {
              bmp.recycle()
            }
          }
        } finally {
          EGL14.eglMakeCurrent(dpy, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
          EGL14.eglDestroySurface(dpy, sRgbx)
        }

        // RGB_565 delivers a 2-byte-per-pixel image.
        val s565 = EGL14.eglCreateWindowSurface(dpy, configs[0], rgb565.surface, intArrayOf(EGL14.EGL_NONE), 0)
        try {
          assertEquals(32 to 24, querySize(dpy, s565))
          assertTrue(EGL14.eglMakeCurrent(dpy, s565, s565, ctx))
          GLES20.glClearColor(0f, 1f, 0f, 1f)
          GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
          assertTrue(EGL14.eglSwapBuffers(dpy, s565))
          rgb565.acquireNextImage().use { img ->
            assertTrue("RGB_565 image null", img != null)
            assertEquals(32, img!!.width)
            assertEquals(24, img.height)
            assertEquals(2, img.planes[0].pixelStride)
          }
        } finally {
          EGL14.eglMakeCurrent(dpy, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
          EGL14.eglDestroySurface(dpy, s565)
        }

        // Listener destroying the EGLSurface from its handler thread must not deadlock with eglSwapBuffers.
        val sDirect = EGL14.eglCreateWindowSurface(dpy, configs[0], direct.surface, intArrayOf(EGL14.EGL_NONE), 0)
        val destroyed = CountDownLatch(1)
        direct.setOnImageAvailableListener({ r ->
          r.acquireNextImage()?.close()
          EGL14.eglDestroySurface(dpy, sDirect)
          destroyed.countDown()
        }, Handler(ht.looper))
        assertTrue(EGL14.eglMakeCurrent(dpy, sDirect, sDirect, ctx))
        GLES20.glClearColor(1f, 1f, 0f, 1f)
        GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
        assertTrue(EGL14.eglSwapBuffers(dpy, sDirect))
        EGL14.eglMakeCurrent(dpy, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
        assertTrue("listener deadlocked on eglDestroySurface", destroyed.await(5, TimeUnit.SECONDS))
      } finally {
        EGL14.eglDestroyContext(dpy, ctx)
      }
    } finally {
      reader.close()
      rgbx.close()
      rgb565.close()
      direct.close()
      ht.quitSafely()
      EGL14.eglTerminate(dpy)
    }
  }

  /**
   * Java EGL14 drawing into a standalone SurfaceTexture read with updateTexImage (issue 1146):
   * buffer size follows setDefaultBufferSize (including resize between swaps), OnFrameAvailableListener
   * fires, timestamp comes from eglPresentationTimeANDROID, and sampling via samplerExternalOES returns
   * the drawn pixels right-side-up.
   */
  @Test
  fun javaEglDrawsIntoAStandaloneSurfaceTexture() {
    val ht = HandlerThread("gles-st").apply { start() }
    val texture = SurfaceTexture(false)
    texture.setDefaultBufferSize(64, 48)
    val producerSurface = Surface(texture)
    val dpy = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
    val version = IntArray(2)
    assertTrue(EGL14.eglInitialize(dpy, version, 0, version, 1))
    try {
      val configs = arrayOfNulls<EGLConfig>(1)
      val count = IntArray(1)
      val attribs = intArrayOf(
        EGL14.EGL_RED_SIZE, 8, EGL14.EGL_GREEN_SIZE, 8, EGL14.EGL_BLUE_SIZE, 8, EGL14.EGL_ALPHA_SIZE, 8,
        EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT, EGL14.EGL_NONE)
      assertTrue(EGL14.eglChooseConfig(dpy, attribs, 0, configs, 0, 1, count, 0))

      val firstFrame = CountDownLatch(1)
      val proceed = CountDownLatch(1)
      val allFrames = CountDownLatch(3) // 1st draw + resize trigger swap + 2nd draw at new size
      val heard = AtomicInteger()
      texture.setOnFrameAvailableListener({
        heard.incrementAndGet()
        firstFrame.countDown()
        allFrames.countDown()
      }, Handler(ht.looper))

      // Producer draws on its own thread & context into new Surface(texture).
      var producerWinSize1 = 0 to 0
      var producerWinSize2 = 0 to 0
      val producerError = arrayOfNulls<Throwable>(1)
      val producer = Thread {
        try {
          val pCtx = EGL14.eglCreateContext(dpy, configs[0], EGL14.EGL_NO_CONTEXT,
            intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE), 0)
          val s = EGL14.eglCreateWindowSurface(dpy, configs[0], producerSurface, intArrayOf(EGL14.EGL_NONE), 0)
          try {
            producerWinSize1 = querySize(dpy, s)
            check(EGL14.eglMakeCurrent(dpy, s, s, pCtx))
            GLES20.glClearColor(0f, 0f, 1f, 1f)
            GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
            GLES20.glEnable(GLES20.GL_SCISSOR_TEST)
            GLES20.glScissor(0, 24, 32, 24)
            GLES20.glClearColor(1f, 0f, 0f, 1f)
            GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
            GLES20.glDisable(GLES20.GL_SCISSOR_TEST)
            check(EGLExt.eglPresentationTimeANDROID(dpy, s, 987_654_321L))
            check(EGL14.eglSwapBuffers(dpy, s))

            check(proceed.await(10, TimeUnit.SECONDS))
            // Resize via setDefaultBufferSize: takes effect after the next swap.
            texture.setDefaultBufferSize(32, 24)
            check(EGL14.eglSwapBuffers(dpy, s))
            producerWinSize2 = querySize(dpy, s)
            GLES20.glClearColor(0f, 1f, 0f, 1f)
            GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
            check(EGLExt.eglPresentationTimeANDROID(dpy, s, 1_111_222_333L))
            check(EGL14.eglSwapBuffers(dpy, s))
          } finally {
            EGL14.eglMakeCurrent(dpy, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
            EGL14.eglDestroySurface(dpy, s)
            EGL14.eglDestroyContext(dpy, pCtx)
          }
        } catch (t: Throwable) {
          producerError[0] = t
          firstFrame.countDown()
        }
      }
      producer.start()
      try {
        assertTrue("OnFrameAvailableListener never fired", firstFrame.await(10, TimeUnit.SECONDS))
        producerError[0]?.let { throw AssertionError("producer failed", it) }

        // Consumer reads the SurfaceTexture in its own GL context and samples it via samplerExternalOES.
        val cCtx = EGL14.eglCreateContext(dpy, configs[0], EGL14.EGL_NO_CONTEXT,
          intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE), 0)
        val pbuf = EGL14.eglCreatePbufferSurface(dpy, configs[0],
          intArrayOf(EGL14.EGL_WIDTH, 16, EGL14.EGL_HEIGHT, 16, EGL14.EGL_NONE), 0)
        try {
          assertTrue(EGL14.eglMakeCurrent(dpy, pbuf, pbuf, cCtx))
          val exts = " " + (GLES20.glGetString(GLES20.GL_EXTENSIONS) ?: "") + " "
          assertTrue("GL_OES_EGL_image_external missing: $exts", exts.contains(" GL_OES_EGL_image_external "))
          val tex = IntArray(1)
          GLES20.glGenTextures(1, tex, 0)
          texture.attachToGLContext(tex[0])
          texture.updateTexImage()
          assertEquals(987_654_321L, texture.timestamp)

          val program = externalSampleProgram()
          val quarters1 = sampleQuarters(program, texture)
          assertEquals("top-left red", Color.RED, quarters1[0])
          assertEquals("top-right blue", Color.BLUE, quarters1[1])
          assertEquals("bottom-left blue", Color.BLUE, quarters1[2])
          assertEquals("bottom-right blue", Color.BLUE, quarters1[3])

          proceed.countDown()
          producer.join(10_000)
          producerError[0]?.let { throw AssertionError("producer failed", it) }
          assertTrue("expected all 3 frames", allFrames.await(10, TimeUnit.SECONDS))
          assertEquals(64 to 48, producerWinSize1)
          assertEquals(32 to 24, producerWinSize2)

          // Drain the resize-trigger frame, then read the resized green frame.
          texture.updateTexImage()
          texture.updateTexImage()
          assertEquals(1_111_222_333L, texture.timestamp)
          val quarters2 = sampleQuarters(program, texture)
          assertTrue("resized green frame: $quarters2", quarters2.all { it == Color.GREEN })
          GLES20.glDeleteProgram(program)
          texture.detachFromGLContext()
        } finally {
          EGL14.eglMakeCurrent(dpy, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
          EGL14.eglDestroySurface(dpy, pbuf)
          EGL14.eglDestroyContext(dpy, cCtx)
        }
      } finally {
        proceed.countDown()
        producer.join(10_000)
      }
    } finally {
      producerSurface.release()
      texture.release()
      ht.quitSafely()
      EGL14.eglTerminate(dpy)
    }
  }

  private fun imageToBitmap(image: android.media.Image): Bitmap {
    val plane = image.planes[0]
    val rows = ByteBuffer.allocate(plane.rowStride * image.height).apply { put(plane.buffer); rewind() }
    val padded = Bitmap.createBitmap(plane.rowStride / plane.pixelStride, image.height, Bitmap.Config.ARGB_8888)
    padded.copyPixelsFromBuffer(rows)
    if (padded.width == image.width) return padded
    val cropped = Bitmap.createBitmap(padded, 0, 0, image.width, image.height)
    padded.recycle()
    return cropped
  }

  private fun querySize(dpy: android.opengl.EGLDisplay, s: EGLSurface): Pair<Int, Int> {
    val w = IntArray(1)
    val h = IntArray(1)
    assertTrue(EGL14.eglQuerySurface(dpy, s, EGL14.EGL_WIDTH, w, 0))
    assertTrue(EGL14.eglQuerySurface(dpy, s, EGL14.EGL_HEIGHT, h, 0))
    return w[0] to h[0]
  }

  private fun externalSampleProgram(): Int {
    val program = GLES20.glCreateProgram()
    GLES20.glAttachShader(program, shader(GLES20.GL_VERTEX_SHADER,
      "attribute vec2 position; varying vec2 at; uniform mat4 matrix;\n" +
        "void main() { gl_Position = vec4(position, 0.0, 1.0); at = (matrix * vec4(position * 0.5 + 0.5, 0.0, 1.0)).xy; }"))
    GLES20.glAttachShader(program, shader(GLES20.GL_FRAGMENT_SHADER,
      "#extension GL_OES_EGL_image_external : require\n" +
        "precision mediump float; varying vec2 at; uniform samplerExternalOES image; void main() { gl_FragColor = texture2D(image, at); }"))
    GLES20.glBindAttribLocation(program, 0, "position")
    GLES20.glLinkProgram(program)
    val ok = IntArray(1)
    GLES20.glGetProgramiv(program, GLES20.GL_LINK_STATUS, ok, 0)
    assertEquals(GLES20.glGetProgramInfoLog(program), GLES20.GL_TRUE, ok[0])
    return program
  }

  private fun sampleQuarters(program: Int, texture: SurfaceTexture): List<Int> {
    GLES20.glUseProgram(program)
    val matrix = FloatArray(16).also { texture.getTransformMatrix(it) }
    GLES20.glUniformMatrix4fv(GLES20.glGetUniformLocation(program, "matrix"), 1, false, matrix, 0)
    val corners = ByteBuffer.allocateDirect(24).order(ByteOrder.nativeOrder()).asFloatBuffer()
    corners.put(floatArrayOf(-1f, -1f, 3f, -1f, -1f, 3f)).rewind()
    GLES20.glVertexAttribPointer(0, 2, GLES20.GL_FLOAT, false, 0, corners)
    GLES20.glEnableVertexAttribArray(0)
    GLES20.glViewport(0, 0, 16, 16)
    GLES20.glDrawArrays(GLES20.GL_TRIANGLES, 0, 3)
    return listOf(3 to 12, 12 to 12, 3 to 3, 12 to 3).map { (x, y) ->
      val p = ByteBuffer.allocateDirect(4)
      GLES20.glReadPixels(x, y, 1, 1, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, p)
      Color.rgb(p[0].toInt() and 0xff, p[1].toInt() and 0xff, p[2].toInt() and 0xff)
    }
  }

  private fun drawAndCheck() {
    GLES20.glViewport(0, 0, SIZE, SIZE)
    GLES20.glClearColor(0f, 0f, 1f, 1f)
    GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
    val program = GLES20.glCreateProgram()
    GLES20.glAttachShader(program, shader(GLES20.GL_VERTEX_SHADER,
      "attribute vec2 pos; void main() { gl_Position = vec4(pos, 0.0, 1.0); }"))
    GLES20.glAttachShader(program, shader(GLES20.GL_FRAGMENT_SHADER,
      "precision mediump float; uniform vec4 color; void main() { gl_FragColor = color; }"))
    GLES20.glBindAttribLocation(program, 0, "pos")
    GLES20.glLinkProgram(program)
    val linked = IntArray(1)
    GLES20.glGetProgramiv(program, GLES20.GL_LINK_STATUS, linked, 0)
    assertEquals(GLES20.glGetProgramInfoLog(program), GLES20.GL_TRUE, linked[0])
    GLES20.glUseProgram(program)
    GLES20.glUniform4f(GLES20.glGetUniformLocation(program, "color"), 1f, 0f, 0f, 1f)
    // A triangle over the lower left half of the pbuffer (below the diagonal from top left to bottom right).
    val vertices = ByteBuffer.allocateDirect(6 * 4).order(ByteOrder.nativeOrder()).asFloatBuffer()
    vertices.put(floatArrayOf(-1f, -1f, 1f, -1f, -1f, 1f)).position(0)
    GLES20.glVertexAttribPointer(0, 2, GLES20.GL_FLOAT, false, 0, vertices)
    GLES20.glEnableVertexAttribArray(0)
    GLES20.glDrawArrays(GLES20.GL_TRIANGLES, 0, 3)
    GLES20.glFinish()
    assertEquals("glGetError", GLES20.GL_NO_ERROR, GLES20.glGetError())

    val pixels = ByteBuffer.allocateDirect(SIZE * SIZE * 4).order(ByteOrder.nativeOrder())
    GLES20.glReadPixels(0, 0, SIZE, SIZE, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, pixels)
    // glReadPixels rows start at the bottom: (8, 8) is inside the triangle, (SIZE - 8, SIZE - 8) outside it.
    assertEquals("inside the triangle", 0xffff0000.toInt(), rgba(pixels, 8, 8))
    assertEquals("outside the triangle", 0xff0000ff.toInt(), rgba(pixels, SIZE - 8, SIZE - 8))
    GLES20.glDeleteProgram(program)
  }

  private fun shader(type: Int, source: String): Int {
    val s = GLES20.glCreateShader(type)
    GLES20.glShaderSource(s, source)
    GLES20.glCompileShader(s)
    val ok = IntArray(1)
    GLES20.glGetShaderiv(s, GLES20.GL_COMPILE_STATUS, ok, 0)
    assertEquals(GLES20.glGetShaderInfoLog(s), GLES20.GL_TRUE, ok[0])
    return s
  }

  /** The pixel as 0xAARRGGBB. */
  private fun rgba(pixels: ByteBuffer, x: Int, y: Int): Int {
    val i = (y * SIZE + x) * 4
    fun b(k: Int) = pixels.get(i + k).toInt() and 0xff
    return (b(3) shl 24) or (b(0) shl 16) or (b(1) shl 8) or b(2)
  }

  private companion object {
    const val SIZE = 64
  }
}
