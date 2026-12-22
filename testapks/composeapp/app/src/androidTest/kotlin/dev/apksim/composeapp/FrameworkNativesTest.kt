package dev.apksim.composeapp

import android.content.Context
import android.media.MediaCodec
import android.media.MediaCodecList
import android.media.MediaFormat
import android.os.SystemClock
import android.view.InputDevice
import android.view.MotionEvent
import android.view.View
import android.widget.FrameLayout
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assume.assumeNotNull
import org.junit.Test
import org.junit.runner.RunWith

/** Framework natives whose default answer (0, null) misled the code that asked, found by the `gaps` tripwire in CI. */
@RunWith(AndroidJUnit4::class)
class FrameworkNativesTest {
  private val context = ApplicationProvider.getApplicationContext<Context>()

  /**
   * A view group looks for the child under a mouse event at its cursor position, not at its pointer's. Unanswered, that
   * was (0, 0): a wheel over a list below a toolbar went to the toolbar, or to nothing.
   */
  @Test
  fun aMouseWheelReachesTheViewUnderIt() {
    val hits = mutableListOf<String>()
    val root = FrameLayout(context)
    fun child(name: String, top: Int) = root.addView(View(context).apply {
      setOnGenericMotionListener { _, e -> hits += "$name ${e.x.toInt()},${e.y.toInt()}"; true }
    }, FrameLayout.LayoutParams(100, 50).apply { topMargin = top })
    child("top", 0)
    child("below", 50)
    val exactly = { px: Int -> View.MeasureSpec.makeMeasureSpec(px, View.MeasureSpec.EXACTLY) }
    root.measure(exactly(100), exactly(100))
    root.layout(0, 0, 100, 100)

    val now = SystemClock.uptimeMillis()
    val props = MotionEvent.PointerProperties().apply { id = 0; toolType = MotionEvent.TOOL_TYPE_MOUSE }
    val coords = MotionEvent.PointerCoords().apply { x = 40f; y = 80f; setAxisValue(MotionEvent.AXIS_VSCROLL, -1f) }
    val wheel = MotionEvent.obtain(now, now, MotionEvent.ACTION_SCROLL, 1, arrayOf(props), arrayOf(coords), 0, 0, 1f, 1f, 0, 0, InputDevice.SOURCE_MOUSE, 0)
    root.dispatchGenericMotionEvent(wheel)
    wheel.recycle()
    assertEquals(listOf("below 40,30"), hits)
  }

  /** getName and getCanonicalName were null for a codec made by type, where the API says they never are. */
  @Test
  fun aCodecMadeByTypeHasItsName() {
    val type = MediaFormat.MIMETYPE_AUDIO_AAC
    val listed = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.filter { !it.isEncoder && type in it.supportedTypes }
    assumeNotNull(listed.firstOrNull())
    val codec = MediaCodec.createDecoderByType(type)
    try {
      assertNotNull(codec.name)
      assertNotNull("${codec.name} is not listed", listed.find { it.name == codec.name })
      assertNotNull(codec.canonicalName)
    } finally {
      codec.release()
    }
  }

  /** So does one whose type has no codec in apksim (a phone has all three; MediaCodecsTest has the encoders that are listed), and it is not a decoder's name for an encoder. */
  @Test
  fun aCodecOfAnotherTypeHasANameToo() {
    val decoders = MediaCodecList(MediaCodecList.ALL_CODECS).codecInfos.filter { !it.isEncoder }.map { it.name }
    fun check(what: String, codec: MediaCodec, encoder: Boolean) {
      try {
        assertNotNull("$what: name", codec.name)
        assertNotNull("$what: canonicalName", codec.canonicalName)
        if (encoder) assertFalse("$what is the decoder ${codec.name}", codec.name in decoders)
      } finally {
        codec.release()
      }
    }
    check("FLAC decoder", MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_AUDIO_FLAC), false)
    check("VP8 encoder", MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_VP8), true)
    check("FLAC encoder", MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_FLAC), true)
  }
}
