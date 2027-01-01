package dev.apksim.composeapp

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ColorSpace
import android.graphics.HardwareRenderer
import android.graphics.ImageFormat
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.Rect
import android.graphics.RenderNode
import android.graphics.SurfaceTexture
import android.hardware.HardwareBuffer
import android.media.Image
import android.media.ImageReader
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaSync
import android.media.PlaybackParams
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.Parcel
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.util.Log
import android.view.PixelCopy
import android.view.Surface
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.lang.ref.WeakReference
import java.nio.ByteBuffer
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.atomic.AtomicInteger
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.Timeout
import org.junit.runner.RunWith

/**
 * Surfaces that no view shows: an ImageReader's and a SurfaceTexture's, drawn into with a Canvas, and what their
 * consumer gets. A Flutter engine composes platform views and plugins' textures this way.
 */
@RunWith(AndroidJUnit4::class)
class SurfaceProducerTest {
  @get:Rule val timeout: Timeout = Timeout.seconds(60)

  private val thread = HandlerThread("surface-producer-test").apply { start() }
  private val handler = Handler(thread.looper)

  @After fun tearDown() {
    thread.quitSafely()
  }

  private fun waitFor(what: String, done: () -> Boolean) {
    val until = System.nanoTime() + 10_000_000_000L
    while (!done()) {
      if (System.nanoTime() > until) fail("timed out waiting for $what")
      SystemClock.sleep(5)
      Thread.sleep(5)
    }
  }

  /** A new reader whose frames [events] counts; closed at the end. */
  private fun reader(format: Int, images: Int, body: (ImageReader, AtomicInteger) -> Unit) {
    ImageReader.newInstance(W, H, format, images).use { r ->
      val events = AtomicInteger()
      r.setOnImageAvailableListener({ events.incrementAndGet() }, handler)
      body(r, events)
    }
  }

  /** Left half [left], right half red. */
  private fun halves(c: Canvas, left: Int) {
    c.drawColor(Color.RED)
    c.drawRect(0f, 0f, W / 2f, H.toFloat(), Paint().apply { color = left })
  }

  private fun software(surface: Surface, left: Int) {
    val c = surface.lockCanvas(null)
    assertEquals("the canvas's size", "${W}x$H", "${c.width}x${c.height}")
    halves(c, left)
    surface.unlockCanvasAndPost(c)
  }

  private fun hardware(surface: Surface, left: Int) {
    val c = surface.lockHardwareCanvas()
    halves(c, left)
    surface.unlockCanvasAndPost(c)
  }

  /** Through a Bitmap, as apps read a drawn image: apksim has the bytes of both blue first on a Mac, a device red first. */
  private fun assertHalves(image: Image, left: Int) {
    assertEquals("${W}x$H", "${image.width}x${image.height}")
    assertEquals(PixelFormat.RGBA_8888, image.format)
    val plane = image.planes.single()
    val rows = ByteBuffer.allocate(plane.rowStride * H).apply { put(plane.buffer); rewind() }
    val padded = Bitmap.createBitmap(plane.rowStride / plane.pixelStride, H, Bitmap.Config.ARGB_8888)
    padded.copyPixelsFromBuffer(rows)
    assertHalves(Bitmap.createBitmap(padded, 0, 0, W, H), left)
  }

  /** From the bytes, red first: what a Canvas drew (software lockCanvas) has them so here too. */
  private fun assertCanvasHalves(image: Image, left: Int) {
    assertEquals("${W}x$H", "${image.width}x${image.height}")
    val plane = image.planes.single()
    fun pixel(x: Int, y: Int): Int {
      val b = plane.buffer
      val at = y * plane.rowStride + x * plane.pixelStride
      return Color.argb(b.get(at + 3).toInt() and 255, b.get(at).toInt() and 255, b.get(at + 1).toInt() and 255, b.get(at + 2).toInt() and 255)
    }
    assertEquals("the left half", Integer.toHexString(left), Integer.toHexString(pixel(2, H - 1)))
    assertEquals("the right half", Integer.toHexString(Color.RED), Integer.toHexString(pixel(W - 2, 0)))
  }

  private fun assertHalves(b: Bitmap, left: Int) {
    val soft = b.copy(Bitmap.Config.ARGB_8888, false)
    assertEquals("the left half", Integer.toHexString(left), Integer.toHexString(soft.getPixel(2, H - 1)))
    assertEquals("the right half", Integer.toHexString(Color.RED), Integer.toHexString(soft.getPixel(W - 2, 0)))
  }

  @Test fun aReaderNothingDrewIntoHasNoImage() {
    for (format in intArrayOf(PixelFormat.RGBA_8888, ImageFormat.PRIVATE)) reader(format, 3) { r, _ ->
      assertNull(r.acquireNextImage())
      assertNull(r.acquireLatestImage())
      assertTrue(r.surface.isValid)
      assertNull(r.acquireLatestImage())
    }
  }

  // An app's listener may find its reader closed by another thread since it was called.
  @Test fun aClosedReaderHasNoImage() = reader(PixelFormat.RGBA_8888, 1) { r, _ ->
    software(r.surface, Color.BLUE)
    val image = r.acquireNextImage()
    r.close()
    assertThrows(IllegalStateException::class.java) { image.width }
    assertNull(r.acquireNextImage())
    assertNull(r.acquireLatestImage())
  }

  // One the app drops without close() goes with the garbage collector, and what was drawn into it.
  @Test fun aReaderLeftOpenGoesWithTheCollector() {
    fun leave() = WeakReference(ImageReader.newInstance(W, H, PixelFormat.RGBA_8888, 2).also { software(it.surface, Color.BLUE) })
    val left = leave()
    waitFor("the reader to go") {
      System.gc()
      left.get() == null
    }
  }

  @Test fun aCanvasDrawsIntoAReader() = reader(PixelFormat.RGBA_8888, 3) { r, events ->
    software(r.surface, Color.BLUE)
    waitFor("the first image") { events.get() == 1 }
    val image = r.acquireNextImage()
    assertCanvasHalves(image, Color.BLUE)
    assertTrue("a timestamp", image.timestamp > 0)
    image.close()
    assertNull(r.acquireNextImage())

    // The latest of two; the one before it is let go. A dirty rectangle leaves the rest as it was drawn last.
    software(r.surface, Color.GREEN)
    val dirty = Rect(0, 0, W / 2, H)
    val c = r.surface.lockCanvas(dirty)
    halves(c, Color.WHITE)
    r.surface.unlockCanvasAndPost(c)
    waitFor("two more images") { events.get() == 3 }
    r.acquireLatestImage().use { assertCanvasHalves(it, Color.WHITE) }
    assertNull(r.acquireLatestImage())
    SystemClock.sleep(50)
    assertEquals("one call for each frame", 3, events.get())
  }

  // What the app read is the next frame's too: a buffer for each left hundreds of megabytes a second to the collector.
  @Test fun aFrameWhosePlanesWereReadIsDrawnIntoAgain() {
    assumeTrue(Build.FINGERPRINT == "robolectric")  // a closed Image's plane is not to be read
    for (draw in listOf<(Surface, Int) -> Unit>(::software, ::hardware)) reader(PixelFormat.RGBA_8888, 2) { r, _ ->
      fun plane(): ByteBuffer = r.acquireNextImage().use { it.planes[0].buffer }
      draw(r.surface, Color.BLUE)
      val first = plane()
      val blue = first.getInt(0)
      var frames = 1
      while (first.getInt(0) == blue && frames++ < 20) {
        draw(r.surface, Color.GREEN)
        plane()
      }
      assertNotEquals("the first image's memory after $frames frames", blue, first.getInt(0))
    }
  }

  // The framework logs one when the handle lockCanvas got is not the Surface's own.
  @Test fun aPostedCanvasLogsNoWarning() = reader(PixelFormat.RGBA_8888, 3) { r, _ ->
    fun log() = ParcelFileDescriptor.AutoCloseInputStream(
      InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand("logcat -d -v tag -s Surface"),
    ).bufferedReader().readLines()
    log()  // apksim keeps the lines from the first look on
    val marker = "posted ${System.nanoTime()}"
    Log.w("Surface", "before $marker")
    val texture = SurfaceTexture(false).apply { setDefaultBufferSize(W, H) }
    val surface = Surface(texture)
    for (left in intArrayOf(Color.BLUE, Color.GREEN)) for (to in listOf(r.surface, surface)) software(to, left)
    // A Surface released while it is locked is not posted to.
    val late = surface.lockCanvas(null)
    surface.release()
    halves(late, Color.WHITE)
    assertThrows(IllegalStateException::class.java) { surface.unlockCanvasAndPost(late) }
    texture.release()
    Log.w("Surface", "after $marker")
    var lines = emptyList<String>()
    waitFor("the log") { log().also { lines = it }.any { it.endsWith("after $marker") } }
    lines = lines.dropWhile { !it.endsWith("before $marker") }
    assertEquals("$lines", emptyList<String>(), lines.filter { "mLockedObject" in it })
  }

  @Test fun aHardwareCanvasDrawsIntoAReader() = reader(PixelFormat.RGBA_8888, 3) { r, events ->
    for ((i, left) in listOf(Color.BLUE, Color.GREEN).withIndex()) {
      hardware(r.surface, left)
      waitFor("image ${i + 1}") { events.get() == i + 1 }
      r.acquireLatestImage().use { assertHalves(it, left) }
    }
    assertNull(r.acquireLatestImage())
    SystemClock.sleep(50)
    assertEquals("one call for each frame", 2, events.get())
  }

  // A device's producer waits while the reader is full; here its oldest image goes, and so must the call for it.
  @Test fun aFullReaderCallsItsListenerOnceForEachImage() {
    assumeTrue(Build.FINGERPRINT == "robolectric")
    ImageReader.newInstance(W, H, PixelFormat.RGBA_8888, 2).use { r ->
      val busy = CountDownLatch(1)
      handler.post { busy.await() }
      val images = CopyOnWriteArrayList<Boolean>()
      var last: Int? = null
      r.setOnImageAvailableListener({
        val image = it.acquireNextImage()
        images.add(image != null)
        image?.use { i -> last = Bitmap.createBitmap(W, H, Bitmap.Config.ARGB_8888).apply { copyPixelsFromBuffer(i.planes[0].buffer) }.getPixel(2, 2) }
      }, handler)
      for (left in intArrayOf(Color.BLUE, Color.BLUE, Color.BLUE, Color.GREEN)) hardware(r.surface, left)
      busy.countDown()
      waitFor("the images") { images.size >= 2 }
      hardware(r.surface, Color.WHITE)
      waitFor("the next one") { last == Color.WHITE }
      SystemClock.sleep(50)
      assertEquals("whether each call had an image", listOf(true, true, true), images)
    }
    // One that takes no image at its calls still hears of each new frame.
    reader(PixelFormat.RGBA_8888, 2) { r, events ->
      for (i in 1..4) {
        hardware(r.surface, Color.BLUE)
        waitFor("call $i") { events.get() == i }
      }
    }
  }

  // The calls that were on their way to a listener are not the next one's: its first would never come.
  @Test fun aNewListenerIsCalledThoughTheOldOnesCallsWereLost() {
    assumeTrue(Build.FINGERPRINT == "robolectric")
    ImageReader.newInstance(W, H, PixelFormat.RGBA_8888, 2).use { r ->
      val gone = HandlerThread("gone").apply { start() }
      val busy = CountDownLatch(1)
      val late = AtomicInteger()
      Handler(gone.looper).post { busy.await() }
      r.setOnImageAvailableListener({ late.incrementAndGet() }, Handler(gone.looper))
      repeat(3) { hardware(r.surface, Color.BLUE) }
      gone.quit()
      busy.countDown()
      gone.join()
      assertEquals("calls after quit", 0, late.get())
      val events = AtomicInteger()
      r.setOnImageAvailableListener({ it.acquireLatestImage()?.close(); events.incrementAndGet() }, handler)
      hardware(r.surface, Color.GREEN)
      waitFor("the new listener's call") { events.get() == 1 }
    }
  }

  @Test fun aHardwareRendererDrawsIntoAReader() = reader(PixelFormat.RGBA_8888, 3) { r, events ->
    val node = RenderNode("content").apply { setPosition(0, 0, W, H) }
    halves(node.beginRecording(), Color.BLUE)
    node.endRecording()
    val renderer = HardwareRenderer()
    renderer.setSurface(r.surface)
    renderer.setContentRoot(node)
    renderer.createRenderRequest().setWaitForPresent(true).syncAndDraw()
    waitFor("the image") { events.get() == 1 }
    r.acquireNextImage().use { assertHalves(it, Color.BLUE) }
    renderer.destroy()
  }

  @Test fun anOpaqueReadersImagesAreHardwareBuffers() {
    val usage = HardwareBuffer.USAGE_GPU_SAMPLED_IMAGE or HardwareBuffer.USAGE_GPU_COLOR_OUTPUT
    ImageReader.newInstance(W, H, ImageFormat.PRIVATE, 4, usage).use { r ->
      val ids = HashSet<Long>()
      for (left in intArrayOf(Color.BLUE, Color.GREEN)) {
        hardware(r.surface, left)
        var image: Image? = null
        waitFor("an image") { r.acquireNextImage().also { image = it } != null }
        assertEquals("planes", 0, image!!.planes.size)
        val buffer = image!!.hardwareBuffer!!
        assertEquals("${W}x$H", "${buffer.width}x${buffer.height}")
        assertTrue("usage ${buffer.usage}", buffer.usage and HardwareBuffer.USAGE_GPU_SAMPLED_IMAGE != 0L)
        ids.add(buffer.id)
        val bitmap = Bitmap.wrapHardwareBuffer(buffer, ColorSpace.get(ColorSpace.Named.SRGB))!!
        assertFalse("mutable", bitmap.isMutable)
        // The Bitmap keeps the buffer after its image and its HardwareBuffer are closed.
        buffer.close()
        assertTrue(buffer.isClosed)
        assertHalves(bitmap, left)
        image!!.close()
      }
      assertEquals("two frames are two buffers", 2, ids.size)
    }
  }

  @Test fun aHardwareBufferIsWhatItWasCreatedAs() {
    val usage = HardwareBuffer.USAGE_GPU_SAMPLED_IMAGE or HardwareBuffer.USAGE_GPU_COLOR_OUTPUT or HardwareBuffer.USAGE_CPU_WRITE_OFTEN
    HardwareBuffer.create(4, 3, HardwareBuffer.RGBA_8888, 1, usage).use { a ->
      HardwareBuffer.create(4, 3, HardwareBuffer.RGBA_8888, 1, usage).use { b ->
        assertNotEquals("ids", a.id, b.id)
        assertEquals("4x3x1 format 1 usage $usage", "${a.width}x${a.height}x${a.layers} format ${a.format} usage ${a.usage}")
      }
    }
    val red = Bitmap.createBitmap(W, H, Bitmap.Config.ARGB_8888)
    halves(Canvas(red), Color.BLUE)
    red.copy(Bitmap.Config.HARDWARE, false).hardwareBuffer.use { buffer ->
      assertEquals("${W}x$H", "${buffer.width}x${buffer.height}")
      assertHalves(Bitmap.wrapHardwareBuffer(buffer, null)!!, Color.BLUE)
    }
  }

  // An app may leave the closing to the garbage collector. A parcel names a buffer by its id: while anything holds it, it is
  // the same one to who reads the parcel.
  @Test fun aHardwareBufferLeftOpenGoesWithTheCollector() {
    assumeTrue(Build.FINGERPRINT == "robolectric")
    val parcel = Parcel.obtain()
    fun read(): Long {
      parcel.setDataPosition(0)
      return HardwareBuffer.CREATOR.createFromParcel(parcel).use { it.id }
    }
    fun leave(): Long = HardwareBuffer.create(4, 3, HardwareBuffer.RGBA_8888, 1, HardwareBuffer.USAGE_CPU_READ_OFTEN).run {
      writeToParcel(parcel, 0)
      assertEquals("the buffer while it is open", id, read())
      id
    }
    val left = leave()
    waitFor("the buffer to go") {
      System.gc()
      read() != left
    }
    parcel.recycle()
  }

  /** As a Surface sent to a service in the same process: the copy draws into the same texture, and has an end of its own. */
  @Test fun aSurfaceTexturesSurfaceStaysValidThroughAParcel() {
    val texture = SurfaceTexture(false)
    texture.setDefaultBufferSize(W, H)
    val frames = AtomicInteger()
    texture.setOnFrameAvailableListener({ frames.incrementAndGet() }, handler)
    val surface = Surface(texture)
    val parcel = Parcel.obtain()
    val copy = try {
      surface.writeToParcel(parcel, 0)
      parcel.writeInt(7)  // what follows is read from where the Surface ends
      parcel.setDataPosition(0)
      Surface.CREATOR.createFromParcel(parcel).also { assertEquals(7, parcel.readInt()) }
    } finally {
      parcel.recycle()
    }
    assertTrue("the copy is valid", copy.isValid)
    software(copy, Color.BLUE)
    waitFor("the copy's frame") { frames.get() == 1 }
    copy.release()
    assertTrue("the first is as it was", surface.isValid)
    software(surface, Color.GREEN)
    surface.release()
    texture.release()
  }

  /** As a Surface a service returns: the framework releases the first as soon as it is written. */
  @Test fun aSurfaceReturnedThroughAParcelStaysValid() {
    val texture = SurfaceTexture(false)
    texture.setDefaultBufferSize(W, H)
    val frames = AtomicInteger()
    texture.setOnFrameAvailableListener({ frames.incrementAndGet() }, handler)
    val surface = Surface(texture)
    val parcel = Parcel.obtain()
    val copy = try {
      surface.writeToParcel(parcel, android.os.Parcelable.PARCELABLE_WRITE_RETURN_VALUE)
      assertFalse("the first is released", surface.isValid)
      parcel.setDataPosition(0)
      Surface.CREATOR.createFromParcel(parcel)
    } finally {
      parcel.recycle()
    }
    assertTrue("the copy is valid", copy.isValid)
    software(copy, Color.BLUE)
    waitFor("the copy's frame") { frames.get() == 1 }
    copy.release()
    texture.release()
  }

  /** Reading a parcel into a Surface that has a texture lets go of that one, as nothing else will. */
  @Test fun aSurfaceReadIntoAnotherReplacesIt() {
    val textures = List(2) { SurfaceTexture(false).apply { setDefaultBufferSize(W, H) } }
    val frames = List(2) { AtomicInteger() }
    textures.forEachIndexed { i, texture -> texture.setOnFrameAvailableListener({ frames[i].incrementAndGet() }, handler) }
    val (sent, read) = textures.map { Surface(it) }
    val parcel = Parcel.obtain()
    val before = apksimsHandles(read)
    try {
      sent.writeToParcel(parcel, 0)
      repeat(3) {
        parcel.setDataPosition(0)
        read.readFromParcel(parcel)
      }
    } finally {
      parcel.recycle()
    }
    assertEquals("the handles kept", before, apksimsHandles(read))
    software(read, Color.BLUE)
    waitFor("a frame for the texture that was sent") { frames[0].get() == 1 }
    assertEquals("frames for the texture it had", 0, frames[1].get())
    read.release()
    sent.release()
    textures.forEach { it.release() }
  }

  /** What a parcel gives back for [surface], written with [flags]. */
  private fun parceled(surface: Surface, flags: Int): Surface {
    val parcel = Parcel.obtain()
    try {
      surface.writeToParcel(parcel, flags)
      parcel.setDataPosition(0)
      return Surface.CREATOR.createFromParcel(parcel)
    } finally {
      parcel.recycle()
    }
  }

  /** A reader's Surface is no texture's, and its copies have ends of their own too. */
  @Test fun aReadersSurfaceStaysValidThroughAParcel() = reader(PixelFormat.RGBA_8888, 2) { r, _ ->
    val copy = parceled(r.surface, 0)
    software(copy, Color.BLUE)
    r.acquireNextImage().use { assertCanvasHalves(it, Color.BLUE) }
    copy.release()
    assertFalse("the copy is released", copy.isValid)
    assertThrows(IllegalStateException::class.java) { copy.lockCanvas(null) }
    val shot = Bitmap.createBitmap(W, H, Bitmap.Config.ARGB_8888)
    assertThrows(IllegalArgumentException::class.java) { PixelCopy.request(copy, shot, {}, handler) }
    assertTrue("the first is as it was", r.surface.isValid)
    software(r.surface, Color.GREEN)
    r.acquireNextImage().use { assertCanvasHalves(it, Color.GREEN) }
  }

  /** A copy that lets go with a canvas locked takes the canvas with it. Only checked on apksim: a device may keep its queue connected. */
  @Test fun aReadersSurfaceIsNotLeftLockedByItsCopy() = reader(PixelFormat.RGBA_8888, 2) { r, _ ->
    assumeTrue(Build.FINGERPRINT == "robolectric" || Build.FINGERPRINT.startsWith("apksim/standalone/"))
    val copy = parceled(r.surface, 0)
    val canvas = copy.lockCanvas(null)
    copy.release()
    assertThrows(IllegalStateException::class.java) { copy.unlockCanvasAndPost(canvas) }
    assertNull("a frame nobody posted", r.acquireNextImage())
    software(r.surface, Color.GREEN)
    r.acquireNextImage().use { assertCanvasHalves(it, Color.GREEN) }
  }

  @Test fun aReadersSurfaceReturnedThroughAParcelStaysValid() = reader(PixelFormat.RGBA_8888, 2) { r, _ ->
    val copy = parceled(r.surface, android.os.Parcelable.PARCELABLE_WRITE_RETURN_VALUE)
    assertFalse("the first is released", r.surface.isValid)
    assertTrue("the copy is valid", copy.isValid)
    software(copy, Color.BLUE)
    r.acquireNextImage().use { assertCanvasHalves(it, Color.BLUE) }
    copy.release()
  }

  /** Reading into a copy lets go of what the copy had, and of nothing else. */
  @Test fun aReadersSurfaceReadIntoAnotherReplacesIt() = reader(PixelFormat.RGBA_8888, 2) { first, _ ->
    reader(PixelFormat.RGBA_8888, 2) { second, _ ->
      val copy = parceled(first.surface, 0)
      val parcel = Parcel.obtain()
      try {
        second.surface.writeToParcel(parcel, 0)
        parcel.setDataPosition(0)
        copy.readFromParcel(parcel)
      } finally {
        parcel.recycle()
      }
      assertTrue("the one it was a copy of", first.surface.isValid)
      software(copy, Color.BLUE)
      second.acquireNextImage().use { assertCanvasHalves(it, Color.BLUE) }
      assertNull(first.acquireNextImage())
      copy.release()
      assertTrue("the one that was sent", second.surface.isValid)
    }
  }

  /** How many Surfaces made from a texture apksim's default engine keeps, or 0 elsewhere. */
  private fun apksimsHandles(surface: Surface): Int {
    val shadow = runCatching { Surface::class.java.getDeclaredField("__robo_data__") }.getOrNull() ?: return 0
    val handles = shadow.get(surface).javaClass.getDeclaredField("TEXTURES").apply { isAccessible = true }
    return (handles.get(null) as Map<*, *>).size
  }

  @Test fun aCanvasDrawsIntoASurfaceTexture() {
    val texture = SurfaceTexture(false)
    val events = AtomicInteger()
    texture.setOnFrameAvailableListener({ events.incrementAndGet() }, handler)
    texture.setDefaultBufferSize(W, H)
    val matrix = FloatArray(16)
    texture.getTransformMatrix(matrix)
    assertArrayEquals("the matrix before a frame", FloatArray(16) { if (it % 5 == 0) 1f else 0f }, matrix, 0f)
    val surface = Surface(texture)
    software(surface, Color.BLUE)
    waitFor("a frame") { events.get() == 1 }
    hardware(surface, Color.GREEN)
    waitFor("the next frame") { events.get() == 2 }
    assertFalse(texture.isReleased)
    surface.release()
    texture.release()
    assertTrue(texture.isReleased)
  }

  /** Decodes frames of res/raw/video1080.mp4 (H.264, as the Linux image has no decoder for clip.mp4's HEVC) into [surface] until [done]; the video's size. [rendered]: their times, in ns. */
  private fun decodeInto(surface: Surface, rendered: MutableList<Long> = ArrayList(), started: (MediaCodec) -> Unit = {}, done: () -> Boolean): String {
    val context = InstrumentationRegistry.getInstrumentation().targetContext
    val extractor = MediaExtractor()
    context.resources.openRawResourceFd(R.raw.video1080).use { extractor.setDataSource(it.fileDescriptor, it.startOffset, it.length) }
    val track = (0 until extractor.trackCount).first { extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)!!.startsWith("video/") }
    extractor.selectTrack(track)
    val format = extractor.getTrackFormat(track)
    val codec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
    try {
      codec.configure(format, surface, null, 0)
      codec.start()
      started(codec)
      val info = MediaCodec.BufferInfo()
      var ended = false
      waitFor("decoded frames") {
        val input = if (ended) -1 else codec.dequeueInputBuffer(0)
        if (input >= 0) {
          val n = extractor.readSampleData(codec.getInputBuffer(input)!!, 0)
          ended = n < 0
          codec.queueInputBuffer(input, 0, maxOf(n, 0), extractor.sampleTime, if (ended) MediaCodec.BUFFER_FLAG_END_OF_STREAM else 0)
          extractor.advance()
        }
        val output = codec.dequeueOutputBuffer(info, 0)
        if (output >= 0) {
          if (info.size > 0) rendered.add(info.presentationTimeUs * 1000)
          codec.releaseOutputBuffer(output, true)
        }
        done()
      }
    } finally {
      codec.release()
      extractor.release()
    }
    return "${format.getInteger(MediaFormat.KEY_WIDTH)}x${format.getInteger(MediaFormat.KEY_HEIGHT)}"
  }

  // As a Flutter app's video player: the codec's Surface is an opaque ImageReader's, or a SurfaceTexture's.
  @Test fun aDecodedVideoReachesAReaderAndASurfaceTexture() {
    val usage = HardwareBuffer.USAGE_GPU_SAMPLED_IMAGE
    ImageReader.newInstance(W, H, ImageFormat.PRIVATE, 4, usage).use { r ->
      var picture: Bitmap? = null
      var size = ""
      val video = decodeInto(r.surface) {
        r.acquireLatestImage()?.use { image ->
          size = "${image.width}x${image.height}"
          image.hardwareBuffer!!.use { picture = Bitmap.wrapHardwareBuffer(it, null) }
        }
        picture != null
      }
      assertEquals("a picture is as large as the video, not the reader", video, size)
      val b = picture!!.copy(Bitmap.Config.ARGB_8888, false)
      val colours = (0 until 64).map { b.getPixel((it % 8 * 2 + 1) * b.width / 16, (it / 8 * 2 + 1) * b.height / 16) }.toSet()
      assertTrue("the picture is one colour: $colours", colours.size > 1)
    }
    val texture = SurfaceTexture(false)
    val events = AtomicInteger()
    texture.setOnFrameAvailableListener({ events.incrementAndGet() }, handler)
    val surface = Surface(texture)
    decodeInto(surface) { events.get() >= 3 }
    surface.release()
    texture.release()
  }

  /** The ways an app lets go of a Surface it has given away. */
  private val letGo = listOf<(Surface) -> Unit>({ it.release() }, { parceled(it, android.os.Parcelable.PARCELABLE_WRITE_RETURN_VALUE).release() })

  /** A SurfaceTexture, its Surface and the count of its frames. */
  private fun texture(body: (SurfaceTexture, Surface, AtomicInteger) -> Unit) {
    val texture = SurfaceTexture(false).apply { setDefaultBufferSize(W, H) }
    val events = AtomicInteger()
    texture.setOnFrameAvailableListener({ events.incrementAndGet() }, handler)
    val surface = Surface(texture)
    try {
      body(texture, surface, events)
    } finally {
      surface.release()
      texture.release()
    }
  }

  // A device's codec has a reference of its own to the buffer queue (android_media_MediaCodec.cpp, native_configure).
  @Test fun aCodecDrawsOnWhenTheAppReleasesItsSurface() = letGo.forEach { release ->
    ImageReader.newInstance(W, H, ImageFormat.PRIVATE, 4, HardwareBuffer.USAGE_GPU_SAMPLED_IMAGE).use { r ->
      var images = 0
      decodeInto(r.surface, started = { release(r.surface) }) {
        r.acquireLatestImage()?.use { images++ }
        images >= 3
      }
      assertFalse(r.surface.isValid)
      assertThrows(IllegalStateException::class.java) { r.surface.lockCanvas(null) }
    }
    texture { _, first, before ->
      decodeInto(first, started = { release(first) }) { before.get() >= 3 }
      assertThrows(IllegalStateException::class.java) { first.lockCanvas(null) }
    }
    texture { _, first, _ ->
      texture { _, second, after ->
        decodeInto(first, started = { codec ->
          codec.setOutputSurface(second)
          release(second)
        }) { after.get() >= 3 }
      }
    }
  }

  @Test fun aMediaSyncDrawsOnWhenTheAppReleasesItsSurface() = letGo.forEach { release ->
    texture { _, surface, events ->
      val sync = MediaSync()
      try {
        sync.setSurface(surface)
        val input = sync.createInputSurface()
        release(surface)
        sync.playbackParams = PlaybackParams().setSpeed(1f)
        decodeInto(input, started = { release(input) }) { events.get() >= 2 }
      } finally {
        sync.release()
      }
    }
  }

  // The codec's own reference ends with it, and is none to the consumer.
  @Test fun aReleasedCodecKeepsNoConsumer() {
    fun leave(): List<WeakReference<out Any>> {
      val r = ImageReader.newInstance(W, H, ImageFormat.PRIVATE, 4, HardwareBuffer.USAGE_GPU_SAMPLED_IMAGE)
      var images = 0
      decodeInto(r.surface, started = { r.surface.release() }) {
        r.acquireLatestImage()?.use { images++ }
        images >= 2
      }
      val texture = SurfaceTexture(false)
      val events = AtomicInteger()
      texture.setOnFrameAvailableListener({ events.incrementAndGet() }, handler)
      val surface = Surface(texture)
      decodeInto(surface, started = { surface.release() }) { events.get() >= 2 }
      texture.setOnFrameAvailableListener(null)
      return listOf(WeakReference(r), WeakReference(texture))
    }
    val left = leave()
    waitFor("the consumers to go") {
      System.gc()
      left.all { it.get() == null }
    }
  }

  // Nor does one that is still configured.
  @Test fun aConfiguredCodecKeepsNoConsumer() {
    assumeTrue(Build.FINGERPRINT == "robolectric")  // ART's producers have a reference to theirs
    val codecs = ArrayList<MediaCodec>()
    fun configure(surface: Surface) {
      val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, W, H)
      codecs += MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_VIDEO_AVC).apply { configure(format, surface, null, 0) }
      surface.release()
    }
    fun leave(): List<WeakReference<out Any>> {
      val r = ImageReader.newInstance(W, H, ImageFormat.PRIVATE, 4, HardwareBuffer.USAGE_GPU_SAMPLED_IMAGE)
      val texture = SurfaceTexture(false)
      configure(r.surface)
      configure(Surface(texture))
      return listOf(WeakReference(r), WeakReference(texture))
    }
    val left = leave()
    try {
      waitFor("the consumers to go") {
        System.gc()
        left.all { it.get() == null }
      }
    } finally {
      codecs.forEach { it.release() }
    }
  }

  @Test fun aDecodedPictureHasItsOwnTime() {
    ImageReader.newInstance(W, H, ImageFormat.PRIVATE, 4, HardwareBuffer.USAGE_GPU_SAMPLED_IMAGE).use { r ->
      val rendered = ArrayList<Long>()
      val times = ArrayList<Long>()
      decodeInto(r.surface, rendered) {
        r.acquireNextImage()?.use { times.add(it.timestamp) }
        times.size >= 5
      }
      assertEquals(rendered.take(5), times)
      assertEquals("$times", 5, times.toSet().size)
    }
  }

  // A device's codec waits while the reader is full; here the oldest picture goes, from a YUV reader as from an opaque one.
  @Test fun aFullReaderKeepsTheLastDecodedPicture() {
    assumeTrue(Build.FINGERPRINT == "robolectric")
    for (format in intArrayOf(ImageFormat.YUV_420_888, ImageFormat.PRIVATE)) reader(format, 2) { r, events ->
      val rendered = ArrayList<Long>()
      decodeInto(r.surface, rendered) { rendered.size >= 10 }
      assertEquals("format $format", rendered.last(), r.acquireLatestImage().use { it.timestamp })
      waitFor("calls for the pictures after the first two") { events.get() > 2 }
    }
  }

  companion object {
    private const val W = 20
    private const val H = 10
  }
}
