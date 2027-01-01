package dev.apksim.composeapp

import android.media.AudioFormat
import android.media.AudioTrack
import android.media.MediaPlayer
import android.media.MediaSync
import android.media.PlaybackParams
import android.media.SyncParams
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import org.junit.After
import org.junit.Assert.*
import org.junit.Assume.assumeNoException
import org.junit.Test
import org.junit.runner.RunWith

/**
 * MediaPlayer's playback and sync params (issue 1633): getPlaybackParams() was null. What is expected here is the
 * documentation's, CTS's (MediaPlayerTest) and AOSP's (NuPlayer); it has not been run on a device. The times are
 * loose enough for one, and compared with the clock: a busy machine ends a wait late (issue 1870).
 */
@RunWith(AndroidJUnit4::class)
class MediaPlayerParamsTest {
  private val context = InstrumentationRegistry.getInstrumentation().targetContext
  private val player = MediaPlayer()

  @After fun release() = player.release()

  /** Silence: 16-bit mono at 8 kHz. */
  private fun source(ms: Int): String {
    val bytes = 16 * ms
    val b = ByteBuffer.allocate(44 + bytes).order(ByteOrder.LITTLE_ENDIAN)
    b.put("RIFF".toByteArray()).putInt(36 + bytes).put("WAVEfmt ".toByteArray()).putInt(16)
      .putShort(1).putShort(1).putInt(8000).putInt(16000).putShort(2).putShort(16)
      .put("data".toByteArray()).putInt(bytes)
    return File(context.cacheDir, "silence-$ms.wav").apply { writeBytes(b.array()) }.path
  }

  private fun prepared(ms: Int) {
    player.setDataSource(source(ms))
    player.prepare()
  }

  /** Time goes by and the player's events run, on the main thread too (where apksim runs a test). */
  private fun pass(ms: Long) {
    CountDownLatch(1).await(ms, TimeUnit.MILLISECONDS)
  }

  /**
   * The player went on from [from] at [speed] since [asked] (the answer came by [answered]): it is where the clock says
   * now, or at its end, [behind] ms less at most, for its start, or [ahead] ms more.
   */
  private fun assertPosition(from: Int, speed: Float, asked: Long, answered: Long, behind: Long, ahead: Long = 200): Int {
    val least = SystemClock.uptimeMillis() - answered
    val at = player.currentPosition
    val most = SystemClock.uptimeMillis() - asked
    val lowest = (from + (least - behind) * speed).toInt().coerceAtMost(player.duration - 100)
    assertTrue("at $speed the position $least to $most ms after $from is $at", at in lowest..(from + (most + ahead) * speed).toInt())
    return at
  }

  /** When something ran on the main thread, which tells of the player's end too: late on a busy machine. */
  private class Ran {
    private val time = AtomicLong()
    private val done = CountDownLatch(1)
    fun now() { time.set(SystemClock.uptimeMillis()); done.countDown() }
    fun await(): Long { assertTrue(done.await(10, TimeUnit.SECONDS)); return time.get() }
  }

  /** The player's [end] is [length] ms after the speed was set: not 200 ms sooner, nor 800 ms after what was due then. */
  private fun assertEnds(end: Ran, length: Long, asked: Long, answered: Long) {
    val due = Ran()
    Handler(Looper.getMainLooper()).postAtTime({ due.now() }, answered + length)
    val took = end.await() - asked
    val late = due.await() - answered - length
    assertTrue("$length ms took $took ms, on a main thread $late ms late", took in length - 200..length + 800 + late + answered - asked)
  }

  private fun speed(value: Float) = PlaybackParams().setSpeed(value)

  private fun assertSpeed(expected: Float) = assertEquals(expected, player.playbackParams.speed, 0.001f)

  @Test fun anAppReadsAndSetsTheSpeedInOnPrepared() {
    val done = CountDownLatch(1)
    val failure = AtomicReference<Throwable>()
    player.setDataSource(source(200))
    player.setOnPreparedListener {
      try {
        val params = it.playbackParams
        assertEquals(1f, params.speed, 0f)
        assertEquals(1f, params.pitch, 0f)
        assertEquals(PlaybackParams.AUDIO_FALLBACK_MODE_FAIL, params.audioFallbackMode)  // AUDIO_PLAYBACK_RATE_DEFAULT
        params.speed = 3f
        assertSpeed(1f)  // a copy
        it.playbackParams = speed(1.5f)
        assertTrue(it.isPlaying)
        assertSpeed(1.5f)
        it.start()
        assertSpeed(1.5f)
        assertEquals(1.5f, it.timestamp!!.mediaClockRate, 0.001f)
      } catch (t: Throwable) {
        failure.set(t)
      }
      done.countDown()
    }
    player.prepareAsync()
    assertTrue(done.await(5, TimeUnit.SECONDS))
    failure.get()?.let { throw it }
  }

  @Test fun theSpeedMovesThePositionAndTheEnd() {
    for ((speed, length) in listOf(2f to 1000L, 0.5f to 4000L)) {
      player.reset()
      prepared(2000)
      val end = Ran()
      player.setOnCompletionListener { end.now() }
      var asked = SystemClock.uptimeMillis()
      player.playbackParams = speed(speed)
      val answered = SystemClock.uptimeMillis()
      pass(600)
      assertPosition(0, speed, asked, answered, 300)
      assertEnds(end, length, asked, answered)
      assertTrue("ended at ${player.currentPosition}", player.currentPosition in 1900..2100)
      assertSpeed(0f)  // the end pauses
      asked = SystemClock.uptimeMillis()
      player.playbackParams = speed(speed)
      assertTrue(player.isPlaying)
      assertPosition(0, speed, asked, SystemClock.uptimeMillis(), 300)  // playing again from the start
    }
  }

  @Test fun aNewSpeedGoesOnFromThePositionReached() {
    val completions = AtomicInteger()
    val end = Ran()
    prepared(3000)
    player.setOnCompletionListener { completions.incrementAndGet(); end.now() }
    player.start()
    pass(1000)
    val asked = SystemClock.uptimeMillis()
    val before = player.currentPosition
    player.playbackParams = speed(4f)
    val answered = SystemClock.uptimeMillis()
    assertPosition(before, 4f, asked, answered, 25, ahead = 100)
    player.start()  // playing already: nothing starts over and the end comes once
    assertEnds(end, (3000L - before) / 4, asked, answered)
    pass(1500)
    assertEquals(1, completions.get())
  }

  @Test fun seekAndReprepareKeepTheRate() {
    prepared(20000)
    player.playbackParams = speed(2f)
    val sought = CountDownLatch(1)
    player.setOnSeekCompleteListener { sought.countDown() }
    val asked = SystemClock.uptimeMillis()
    player.seekTo(5000)
    assertTrue(sought.await(5, TimeUnit.SECONDS))
    val answered = SystemClock.uptimeMillis()
    pass(2000)
    val read = SystemClock.uptimeMillis()
    val at = assertPosition(5000, 2f, asked, answered, 700)  // about 7000 at 1x, and 7600 is the least
    player.stop()
    val stopped = player.currentPosition
    val most = at + 2 * (SystemClock.uptimeMillis() - read) + 400
    assertTrue("stopping keeps the position: $at, then $stopped", stopped in at - 100..most)
    player.prepare()
    assertFalse(player.isPlaying)
    assertTrue("re-preparing rewinds, to ${player.currentPosition}", player.currentPosition < 100)
    player.start()
    assertSpeed(2f)
  }

  @Test fun startingAgainWhilePlayingChangesNothing() {
    prepared(20000)
    val asked = SystemClock.uptimeMillis()
    player.start()
    val answered = SystemClock.uptimeMillis()
    pass(1000)
    player.start()
    assertPosition(0, 1f, asked, answered, 700)
  }

  @Test fun speedZeroPausesAndStartResumesAtTheSpeedBefore() {
    prepared(10000)
    player.playbackParams = speed(0f)
    assertFalse(player.isPlaying)
    assertSpeed(0f)
    player.playbackParams = speed(2f)
    assertTrue(player.isPlaying)
    pass(300)
    player.playbackParams = speed(0f)
    assertFalse(player.isPlaying)
    assertSpeed(0f)
    pass(200)
    val at = player.currentPosition
    pass(500)
    assertEquals(at, player.currentPosition)
    player.playbackParams = PlaybackParams().setPitch(1.25f)  // the speed is still 0
    assertFalse(player.isPlaying)
    assertSpeed(0f)
    player.start()
    assertSpeed(2f)
    assertEquals(1.25f, player.playbackParams.pitch, 0.001f)
    player.pause()
    assertSpeed(0f)
    player.start()
    assertSpeed(2f)
  }

  /** Issue 1749: an app that resumes with a speed, and never calls start(), plays on and hears of the end. */
  @Test fun aSpeedResumesAPausedPlayer() {
    val done = CountDownLatch(1)
    prepared(2000)
    player.setOnCompletionListener { done.countDown() }
    player.start()
    pass(300)
    player.pause()
    val at = player.currentPosition
    val asked = SystemClock.uptimeMillis()
    player.playbackParams = speed(2f)
    val answered = SystemClock.uptimeMillis()
    assertTrue(player.isPlaying)
    assertSpeed(2f)
    assertPosition(at, 2f, asked, answered, 50)
    assertTrue("no completion", done.await(5, TimeUnit.SECONDS))
  }

  @Test fun fieldsNotSetKeepTheirValue() {
    player.setDataSource(source(5000))
    val original = speed(1.5f)
    player.playbackParams = original
    original.speed = 2f
    assertSpeed(1.5f)
    player.prepare()
    assertFalse("params set before prepare() start nothing", player.isPlaying)
    player.playbackParams = PlaybackParams()  // no field set
    assertFalse(player.isPlaying)
    player.playbackParams = PlaybackParams().setPitch(1.2f).setAudioFallbackMode(PlaybackParams.AUDIO_FALLBACK_MODE_MUTE)
    assertTrue("any field set starts a prepared player whose speed is not 0", player.isPlaying)
    val params = player.playbackParams
    assertEquals(1.5f, params.speed, 0.001f)
    assertEquals(1.2f, params.pitch, 0.001f)
    assertEquals(PlaybackParams.AUDIO_FALLBACK_MODE_MUTE, params.audioFallbackMode)
  }

  @Test fun statesWithoutAPlayerThrowAndResetForgets() {
    assertThrows(IllegalStateException::class.java) { player.playbackParams }
    assertThrows(IllegalStateException::class.java) { player.playbackParams = speed(1.5f) }
    assertThrows(IllegalStateException::class.java) { player.syncParams }
    prepared(1000)
    player.playbackParams = speed(1.5f)
    player.stop()
    assertSpeed(0f)
    assertThrows(IllegalStateException::class.java) { player.playbackParams = speed(1f) }
    player.reset()
    assertThrows(IllegalStateException::class.java) { player.playbackParams }
    prepared(1000)
    assertSpeed(1f)
    player.release()
    assertThrows(IllegalStateException::class.java) { player.playbackParams }
    assertThrows(IllegalStateException::class.java) { player.playbackParams = speed(1f) }
  }

  // Negative and NaN speeds are left out: PlaybackParams itself ignores them in Android 17's framework.
  @Test fun unsupportedValuesThrowAndChangeNothing() {
    prepared(5000)
    player.playbackParams = speed(1.5f)
    for (bad in listOf(speed(0.001f), speed(25f), PlaybackParams().setPitch(0.001f), PlaybackParams().setPitch(25f))) {
      assertThrows(IllegalArgumentException::class.java) { player.playbackParams = bad }
    }
    assertTrue(player.isPlaying)
    assertSpeed(1.5f)
    assertEquals(1f, player.playbackParams.pitch, 0.001f)
  }

  /** An event an app's test adds is due before the end is queued: queueing the end must not drop it. apksim only. */
  @Test fun anOverdueEventStillRuns() {
    val shadow = try {
      Class.forName("org.robolectric.shadows.ShadowMediaPlayer", true, MediaPlayer::class.java.classLoader)
    } catch (e: ClassNotFoundException) {
      assumeNoException(e)
      return
    }
    val infoClass = shadow.classLoader!!.loadClass("org.robolectric.shadows.ShadowMediaPlayer\$MediaInfo")
    val sourceClass = shadow.classLoader!!.loadClass("org.robolectric.shadows.util.DataSource")
    val int = Int::class.javaPrimitiveType
    val info = infoClass.getConstructor(int, int).newInstance(1000, 0)
    infoClass.getMethod("scheduleInfoAtOffset", int, int, int).invoke(info, 100, 7, 8)
    val path = source(1000)
    shadow.getMethod("addMediaInfo", sourceClass, infoClass)
      .invoke(null, sourceClass.getMethod("toDataSource", String::class.java).invoke(null, path), info)
    val infos = AtomicInteger()
    val done = CountDownLatch(1)
    player.setOnInfoListener { _, what, extra -> if (what == 7 && extra == 8) infos.incrementAndGet(); true }
    player.setOnCompletionListener { done.countDown() }
    player.setDataSource(path)
    player.prepare()
    player.start()
    SystemClock.sleep(200)  // no event runs meanwhile
    assertTrue(done.await(10, TimeUnit.SECONDS))
    assertEquals(1, infos.get())
  }

  /** AudioTrack's were null too. */
  @Test fun anAudioTrackKeepsItsParams() {
    val format = AudioFormat.Builder().setEncoding(AudioFormat.ENCODING_PCM_16BIT).setSampleRate(44100)
      .setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build()
    val track = AudioTrack.Builder().setAudioFormat(format).build()
    try {
      val params = track.playbackParams
      assertEquals(1f, params.speed, 0f)
      assertEquals(1f, params.pitch, 0f)
      assertEquals(PlaybackParams.AUDIO_FALLBACK_MODE_FAIL, params.audioFallbackMode)
      val set = speed(1.5f)
      track.playbackParams = set
      set.speed = 2f
      assertEquals(1.5f, track.playbackParams.speed, 0.001f)
      assertEquals(1f, track.playbackParams.pitch, 0.001f)
      track.playbackParams = PlaybackParams().setPitch(1.2f)
      assertEquals(1.5f, track.playbackParams.speed, 0.001f)
      assertEquals(1.2f, track.playbackParams.pitch, 0.001f)
    } finally {
      track.release()
    }
  }

  /** The third class with these getters, which had them already. */
  @Test fun aMediaSyncHasParams() {
    val sync = MediaSync()
    try {
      assertNotNull(sync.playbackParams)
      assertNotNull(sync.syncParams)
    } finally {
      sync.release()
    }
  }

  /** Each turn of a loop used to queue its end twice, so after some twenty turns the main thread did nothing else. */
  @Test fun aShortLoopKeepsPlaying() {
    val completions = AtomicInteger()
    prepared(100)
    player.setOnCompletionListener { completions.incrementAndGet() }
    player.isLooping = true
    player.start()
    pass(3000)
    player.playbackParams = speed(4f)
    pass(1000)
    val ran = CountDownLatch(1)
    Handler(Looper.getMainLooper()).post { ran.countDown() }
    assertTrue("the main thread is not free", ran.await(1, TimeUnit.SECONDS))
    assertTrue(player.isPlaying)
    assertTrue("${player.currentPosition}", player.currentPosition <= 200)
    assertEquals(0, completions.get())
  }

  @Test fun syncParamsAreKeptUntilPlaybackStarts() {
    prepared(1000)
    val defaults = player.syncParams
    assertEquals(SyncParams.SYNC_SOURCE_DEFAULT, defaults.syncSource)
    assertEquals(SyncParams.AUDIO_ADJUST_MODE_DEFAULT, defaults.audioAdjustMode)
    assertEquals(0.044f, defaults.tolerance, 0.0001f)
    assertThrows(IllegalStateException::class.java) { defaults.frameRate }  // not set
    player.syncParams = SyncParams().setSyncSource(SyncParams.SYNC_SOURCE_AUDIO).setFrameRate(30f)
    assertEquals(SyncParams.SYNC_SOURCE_AUDIO, player.syncParams.syncSource)
    assertEquals(0.044f, player.syncParams.tolerance, 0.0001f)
    assertEquals(30f, player.syncParams.frameRate, 0f)
    player.syncParams = SyncParams().setTolerance(0.1f)
    assertEquals(SyncParams.SYNC_SOURCE_AUDIO, player.syncParams.syncSource)
    assertEquals(0.1f, player.syncParams.tolerance, 0.0001f)
    assertThrows(IllegalStateException::class.java) { player.syncParams.frameRate }  // hint only for the last call
    // NuPlayer's Renderer, there from the first start, supports no sync settings.
    player.start()
    assertEquals(SyncParams.SYNC_SOURCE_DEFAULT, player.syncParams.syncSource)
    assertThrows(IllegalStateException::class.java) { player.syncParams = SyncParams().setTolerance(0.1f) }
    assertThrows(IllegalArgumentException::class.java) {
      player.syncParams = SyncParams().setSyncSource(SyncParams.SYNC_SOURCE_VSYNC)
    }
  }
}
