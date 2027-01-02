package dev.apksim.composeapp

import android.Manifest
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Build
import android.os.ParcelFileDescriptor
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The simulated microphone's input and timing (`-e mic synthetic -- --mic synthetic`), beyond the acceptance test in
 * [AudioRecordProbeTest]: WAV files, sample formats, channels, and how reads wait, end and start again.
 */
@RunWith(AndroidJUnit4::class)
class MicrophoneTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val context = instrumentation.targetContext
  private val wav = File(context.cacheDir, "mic.wav")

  @Before
  fun microphone() {
    val onApksim = Build.FINGERPRINT == "robolectric" || Build.FINGERPRINT.startsWith("apksim/standalone/")
    assumeTrue(onApksim && InstrumentationRegistry.getArguments().getString("mic") == "synthetic")
    shell("pm grant ${context.packageName} ${Manifest.permission.RECORD_AUDIO}")
  }

  @After
  fun tidy() {
    wav.delete()
  }

  @Test
  fun aFileIsHeardOnceThenSilence() {
    val sound = ShortArray(400) { (it * 50 - 10_000).toShort() }
    hear(wavOf(16_000, 1, sound))
    record(16_000, AudioFormat.CHANNEL_IN_MONO) { r ->
      val got = ShortArray(500)
      assertEquals(500, r.read(got, 0, 500))
      assertArrayEquals(sound, got.copyOf(400))
      assertTrue(got.drop(400).all { it == 0.toShort() })
    }
  }

  /** A stereo file is mixed into the one microphone there is, which both channels of a stereo recorder hear. */
  @Test
  fun channelsAreMixedAndCopied() {
    hear(wavOf(16_000, 2, ShortArray(400) { if (it % 2 == 0) 1000 else 3000 }))
    record(16_000, AudioFormat.CHANNEL_IN_STEREO) { r ->
      val got = ShortArray(400)
      assertEquals(400, r.read(got, 0, 400))
      assertTrue(got.all { it == 2000.toShort() })
    }
  }

  /** A ramp of 100 a frame is one of 50 at twice the rate. */
  @Test
  fun aFileIsResampledToTheRecordersRate() {
    hear(wavOf(8_000, 1, ShortArray(200) { (it * 100).toShort() }))
    record(16_000, AudioFormat.CHANNEL_IN_MONO) { r ->
      val got = ShortArray(300)
      assertEquals(300, r.read(got, 0, 300))
      assertArrayEquals(ShortArray(300) { (it * 50).toShort() }, got)
    }
  }

  @Test
  fun floatsBytesAndDirectBuffersHoldTheSameSound() {
    val want = AudioRecordProbeTest.generateSyntheticPcm(256)
    record(16_000, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_FLOAT) { r ->
      val got = FloatArray(256)
      assertEquals(256, r.read(got, 0, 256, AudioRecord.READ_BLOCKING))
      assertArrayEquals(FloatArray(256) { want[it] / 32768f }, got, 0f)
    }
    record(16_000, AudioFormat.CHANNEL_IN_MONO) { r ->
      val bytes = ByteArray(258)
      assertEquals(256, r.read(bytes, 2, 256))
      val direct = ByteBuffer.allocateDirect(256).order(ByteOrder.nativeOrder())
      direct.position(10)
      assertEquals(256, r.read(direct, 256))
      assertEquals(10, direct.position())
      direct.clear()
      val got = ShortArray(256)
      ByteBuffer.wrap(bytes, 2, 256).slice().order(ByteOrder.LITTLE_ENDIAN).asShortBuffer().get(got, 0, 128)
      direct.asShortBuffer().get(got, 128, 128)
      assertArrayEquals(want, got)
    }
  }

  /** A blocking read lasts as long as its sound; one that does not block answers what there is. */
  @Test
  fun readsKeepTheMicrophonesPace() {
    val r = recorder(16_000, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
    try {
      val from = System.nanoTime()  // before the recording: a slow machine only makes the reads later, never too early
      fun heardBy() = (System.nanoTime() - from) * 16 / 1_000_000  // frames of 16 kHz sound since then
      r.startRecording()
      val got = ShortArray(4_800)
      val early = r.read(got, 0, 4_800, AudioRecord.READ_NON_BLOCKING)
      assertTrue("$early frames after ${heardBy()}", early in 0..heardBy())
      assertEquals(4_800, r.read(got, 0, 4_800, AudioRecord.READ_BLOCKING))
      assertTrue("${early + 4_800} frames after ${heardBy()}", early + 4_800 <= heardBy())
    } finally {
      r.release()
    }
  }

  @Test
  fun stopEndsABlockedReadAndStartBeginsAgain() {
    val r = recorder(16_000, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
    try {
      r.startRecording()
      val count = AtomicInteger(-100)
      val reader = thread(name = "mic-read") { count.set(r.read(ShortArray(160_000), 0, 160_000)) }
      Thread.sleep(200)
      r.stop()
      reader.join(2_000)
      assertFalse("read() still blocked after stop()", reader.isAlive)
      assertTrue("read ${count.get()} of 10 s", count.get() in 1 until 160_000)
      r.startRecording()
      val got = ShortArray(256)
      assertEquals(256, r.read(got, 0, 256))
      assertArrayEquals(AudioRecordProbeTest.generateSyntheticPcm(256), got)
    } finally {
      r.release()
    }
  }

  /** A read of a recording that was stopped does not wait for the sound of the one started right after it. */
  @Test
  fun startRightAfterStopDoesNotKeepABlockedRead() {
    val r = recorder(16_000, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
    try {
      repeat(20) { round ->
        r.startRecording()
        val reader = thread(name = "mic-read") { r.read(ShortArray(160_000), 0, 160_000) }
        // Until it is in the read: it waits there. (A device's is in native code then, which does not say so.)
        for (i in 1..100) if (reader.state != Thread.State.WAITING && reader.state != Thread.State.TIMED_WAITING) Thread.sleep(1)
        r.stop()
        r.startRecording()
        reader.join(2_000)
        assertFalse("round $round: read() waits for the next recording", reader.isAlive)
        r.stop()
      }
    } finally {
      r.release()
    }
  }

  @Test
  fun aBufferThatIsNotDirectGetsNothing() {
    record(16_000, AudioFormat.CHANNEL_IN_MONO) { r -> assertEquals(0, r.read(ByteBuffer.allocate(256), 256)) }
  }

  /** `mic off` is Android's microphone privacy toggle: the app records, and hears nothing. */
  @Test
  fun offIsSilenceAndABadFileChangesNothing() {
    assertTrue(shell("apksim mic off").contains("mic: off"))
    record(16_000, AudioFormat.CHANNEL_IN_MONO) { r ->
      val got = ShortArray(256) { 7 }
      assertEquals(256, r.read(got, 0, 256))
      assertTrue(got.all { it == 0.toShort() })
    }
    wav.writeText("this is no sound at all")
    assertTrue(shell("apksim mic file ${wav.path}").contains("not a WAV file"))
    assertTrue(shell("apksim mic").contains("mic: off"))
  }

  /** Also when the app reads as far as the first switch only after the second. */
  @Test
  fun eachSwitchIsHeardFromWhenItWasMade() {
    shell("apksim mic off")
    record(16_000, AudioFormat.CHANNEL_IN_MONO) { r ->
      Thread.sleep(150)
      shell("apksim mic synthetic")
      val before = ShortArray(1_600)
      assertEquals(1_600, r.read(before, 0, 1_600))
      assertTrue(before.all { it == 0.toShort() })
      Thread.sleep(150)
      shell("apksim mic off")
      val rest = ShortArray(16_000)
      assertEquals(16_000, r.read(rest, 0, 16_000))
      val from = rest.indexOfFirst { it != 0.toShort() }
      assertTrue("heard from frame $from", from >= 700)
      assertArrayEquals(AudioRecordProbeTest.generateSyntheticPcm(2_000), rest.copyOfRange(from, from + 2_000))
      assertTrue("still heard after it was off", rest.takeLast(1_000).all { it == 0.toShort() })
    }
  }

  private fun hear(file: ByteArray) {
    wav.writeBytes(file)
    val answer = shell("apksim mic file ${wav.path}")
    assertTrue(answer, answer.contains("mic: file"))
  }

  private fun record(rate: Int, channels: Int, encoding: Int = AudioFormat.ENCODING_PCM_16BIT, use: (AudioRecord) -> Unit) {
    val r = recorder(rate, channels, encoding)
    try {
      assertEquals(AudioRecord.STATE_INITIALIZED, r.state)
      r.startRecording()
      use(r)
      r.stop()
    } finally {
      r.release()
    }
  }

  @Suppress("MissingPermission")
  private fun recorder(rate: Int, channels: Int, encoding: Int) =
    AudioRecord(MediaRecorder.AudioSource.MIC, rate, channels, encoding, maxOf(4096, AudioRecord.getMinBufferSize(rate, channels, encoding)))

  private fun wavOf(rate: Int, channels: Int, samples: ShortArray): ByteArray {
    val size = samples.size * 2
    val b = ByteBuffer.allocate(44 + size).order(ByteOrder.LITTLE_ENDIAN)
    b.put("RIFF".toByteArray()).putInt(36 + size).put("WAVEfmt ".toByteArray()).putInt(16).putShort(1).putShort(channels.toShort())
    b.putInt(rate).putInt(rate * channels * 2).putShort((channels * 2).toShort()).putShort(16).put("data".toByteArray()).putInt(size)
    samples.forEach { b.putShort(it) }
    return b.array()
  }

  private fun shell(command: String): String =
    ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand(command)).use { it.readBytes().decodeToString() }
}
