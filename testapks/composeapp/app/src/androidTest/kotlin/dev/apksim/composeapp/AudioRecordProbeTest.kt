package dev.apksim.composeapp

import android.Manifest
import android.content.pm.PackageManager
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Build
import android.os.ParcelFileDescriptor
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.lang.reflect.Proxy
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import kotlin.concurrent.thread
import kotlin.math.abs
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Repeatable mono PCM AudioRecord probe for a future synthetic microphone simulation (issue #1013).
 *
 * Separates two things explicitly:
 * 1. Current no-input runtime behavior on apksim today (device discovery, init, bounded read,
 *    permission granted/denied state, and teardown).
 * 2. The deterministic mono 16-bit PCM generator, acceptance assertion (rejects silence, untouched
 *    buffers, and wrong patterns), and the opt-in end-to-end gate (`-e mic synthetic`) reserved for
 *    when apksim wires synthetic microphone input.
 */
@RunWith(AndroidJUnit4::class)
class AudioRecordProbeTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val context = instrumentation.targetContext
  private val am = context.getSystemService(AudioManager::class.java)
  private val onApksim = Build.FINGERPRINT == "robolectric"
  private val onSimulator = onApksim || Build.FINGERPRINT.startsWith("apksim/standalone/")
  private val micMode = InstrumentationRegistry.getArguments().getString("mic")
  private var recordAudioGrantedInitially = false
  private var installedRobolectricSource = false

  @Before
  fun savePermissionState() {
    installedRobolectricSource = false
    recordAudioGrantedInitially =
      context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
  }

  @After
  fun restorePermissionState() {
    if (onApksim && installedRobolectricSource) clearRobolectricSource()
    val op = if (recordAudioGrantedInitially) "grant" else "revoke"
    shell("pm $op ${context.packageName} ${Manifest.permission.RECORD_AUDIO}")
  }

  /** Today apksim exposes output devices (speaker/earpiece) and declares no microphone input. */
  @Test
  fun currentNoInputDiscoveryReportsNoMicrophone() {
    assumeTrue("current no-input apksim behavior", onApksim && micMode == null)
    assertFalse(
      "android.hardware.microphone should be false without a simulated mic",
      context.packageManager.hasSystemFeature(PackageManager.FEATURE_MICROPHONE),
    )
    val inputs = am.getDevices(AudioManager.GET_DEVICES_INPUTS)
    assertEquals("expected no audio input devices today", 0, inputs.size)
    val outputs = am.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
    assertTrue("expected built-in output devices to remain listed", outputs.isNotEmpty())
  }

  /**
   * With RECORD_AUDIO granted on today's runtime, AudioRecord initializes and starts through
   * Robolectric's default ShadowAudioRecord, native_get_buffer_size_in_frames is unshadowed (0),
   * and a bounded read returns the requested count without writing into the caller's buffer.
   */
  @Test
  fun currentNoInputCaptureWithPermissionGranted() {
    assumeTrue("current no-input apksim behavior", onApksim && micMode == null)
    shell("pm grant ${context.packageName} ${Manifest.permission.RECORD_AUDIO}")
    assertEquals(PackageManager.PERMISSION_GRANTED, context.checkSelfPermission(Manifest.permission.RECORD_AUDIO))

    val minBytes = AudioRecord.getMinBufferSize(SAMPLE_RATE, CHANNEL_CONFIG, ENCODING)
    assertTrue("min buffer size must be positive: $minBytes", minBytes > 0)
    val bufferBytes = maxOf(minBytes, READ_SAMPLES * 2)

    val record = createAudioRecord(bufferBytes)
    try {
      assertEquals(AudioRecord.STATE_INITIALIZED, record.state)
      assertEquals(AudioRecord.RECORDSTATE_STOPPED, record.recordingState)
      assertEquals("native_get_buffer_size_in_frames is unshadowed today", 0, record.bufferSizeInFrames)

      record.startRecording()
      assertEquals(AudioRecord.RECORDSTATE_RECORDING, record.recordingState)

      val samples = ShortArray(READ_SAMPLES) { SENTINEL }
      val readCount = boundedRead(record, samples)
      assertEquals("ShadowAudioRecord DEFAULT_SOURCE returns requested length", READ_SAMPLES, readCount)
      assertTrue(
        "DEFAULT_SOURCE leaves caller buffer untouched (all sentinel)",
        samples.all { it == SENTINEL },
      )
      assertThrows(AssertionError::class.java) {
        assertMatchesSyntheticPcm(samples, readCount, READ_SAMPLES)
      }

      record.stop()
      assertEquals(AudioRecord.RECORDSTATE_STOPPED, record.recordingState)
    } finally {
      record.release()
    }
    assertEquals(AudioRecord.STATE_UNINITIALIZED, record.state)
  }

  /**
   * With RECORD_AUDIO denied on today's runtime, Android's permission state reports DENIED, yet
   * AudioRecord still initializes and reads because native_setup is unshadowed (no RECORD_AUDIO
   * check). On Android and under a future synthetic mic hook, denied permission must reject capture.
   */
  @Test
  fun currentNoInputCaptureWithPermissionDenied() {
    assumeTrue("current no-input apksim behavior", onApksim && micMode == null)
    shell("pm revoke ${context.packageName} ${Manifest.permission.RECORD_AUDIO}")
    assertEquals(PackageManager.PERMISSION_DENIED, context.checkSelfPermission(Manifest.permission.RECORD_AUDIO))

    val minBytes = AudioRecord.getMinBufferSize(SAMPLE_RATE, CHANNEL_CONFIG, ENCODING)
    assertTrue("min buffer size must be positive: $minBytes", minBytes > 0)
    val record = createAudioRecord(maxOf(minBytes, READ_SAMPLES * 2))
    try {
      // Documented current gap: unshadowed native_setup returns 0 even without RECORD_AUDIO.
      assertEquals(AudioRecord.STATE_INITIALIZED, record.state)
      record.startRecording()
      assertEquals(AudioRecord.RECORDSTATE_RECORDING, record.recordingState)

      val samples = ShortArray(READ_SAMPLES) { SENTINEL }
      val readCount = boundedRead(record, samples)
      assertEquals(READ_SAMPLES, readCount)
      assertTrue("caller buffer remains untouched sentinel", samples.all { it == SENTINEL })

      record.stop()
      assertEquals(AudioRecord.RECORDSTATE_STOPPED, record.recordingState)
    } finally {
      record.release()
    }
    assertEquals(AudioRecord.STATE_UNINITIALIZED, record.state)
  }

  /**
   * The deterministic mono 16-bit PCM generator and acceptance assertion must accept the exact
   * generated pattern and reject silence, untouched sentinel buffers, short reads, and wrong
   * waveforms.
   */
  @Test
  fun syntheticPatternAssertionRejectsSilenceAndWrongPatterns() {
    val expected = generateSyntheticPcm(READ_SAMPLES, startIndex = 0)
    assertMatchesSyntheticPcm(expected, expected.size, READ_SAMPLES, startIndex = 0)

    // 1. Silence (all zeros) must be rejected.
    val silence = ShortArray(READ_SAMPLES) { 0 }
    val silenceErr = assertThrows(AssertionError::class.java) {
      assertMatchesSyntheticPcm(silence, silence.size, READ_SAMPLES)
    }
    assertTrue("expected silence error, got: ${silenceErr.message}", silenceErr.message!!.contains("silence"))

    // 2. Untouched sentinel / constant DC buffer must be rejected.
    val untouched = ShortArray(READ_SAMPLES) { SENTINEL }
    val sentinelErr = assertThrows(AssertionError::class.java) {
      assertMatchesSyntheticPcm(untouched, untouched.size, READ_SAMPLES)
    }
    assertTrue("expected constant/sentinel error, got: ${sentinelErr.message}", sentinelErr.message!!.contains("constant"))

    // 3. Deliberately wrong patterns (inverted, shifted, alternate waveform) must be rejected.
    val inverted = ShortArray(READ_SAMPLES) { (-expected[it]).toShort() }
    assertThrows(AssertionError::class.java) {
      assertMatchesSyntheticPcm(inverted, inverted.size, READ_SAMPLES)
    }
    val shifted = generateSyntheticPcm(READ_SAMPLES, startIndex = 1)
    assertThrows(AssertionError::class.java) {
      assertMatchesSyntheticPcm(shifted, shifted.size, READ_SAMPLES, startIndex = 0)
    }
    val wrongWave = ShortArray(READ_SAMPLES) { i -> (((i % 16) - 8) * 1000).toShort() }
    assertThrows(AssertionError::class.java) {
      assertMatchesSyntheticPcm(wrongWave, wrongWave.size, READ_SAMPLES)
    }

    // 4. Short reads and negative AudioRecord error codes must be rejected.
    assertThrows(AssertionError::class.java) {
      assertMatchesSyntheticPcm(expected, READ_SAMPLES / 2, READ_SAMPLES)
    }
    assertThrows(AssertionError::class.java) {
      assertMatchesSyntheticPcm(expected, AudioRecord.ERROR_INVALID_OPERATION, READ_SAMPLES)
    }
  }

  /**
   * Demonstrates the smallest existing sample-delivery hook in Robolectric (ShadowAudioRecord
   * AudioRecordSource): injecting our deterministic mono PCM passes end-to-end through AudioRecord,
   * while injecting silence or an inverted pattern is caught by the same acceptance assertion.
   */
  @Test
  fun injectedSyntheticPcmPassesThroughAudioRecordAndRejectsBadSources() {
    assumeTrue("Robolectric ShadowAudioRecord hook check", onApksim && micMode == null)
    shell("pm grant ${context.packageName} ${Manifest.permission.RECORD_AUDIO}")
    val minBytes = AudioRecord.getMinBufferSize(SAMPLE_RATE, CHANNEL_CONFIG, ENCODING)
    val bufferBytes = maxOf(minBytes, READ_SAMPLES * 2)

    // Positive: two consecutive chunks of deterministic mono PCM.
    val cursor = AtomicInteger(0)
    installRobolectricShortSource { dst, offset, size ->
      val start = cursor.getAndAdd(size)
      for (i in 0 until size) dst[offset + i] = syntheticSample(start + i)
      size
    }
    val record = createAudioRecord(bufferBytes)
    try {
      assertEquals(AudioRecord.STATE_INITIALIZED, record.state)
      record.startRecording()

      val chunk1 = ShortArray(READ_SAMPLES) { SENTINEL }
      val n1 = boundedRead(record, chunk1)
      assertMatchesSyntheticPcm(chunk1, n1, READ_SAMPLES, startIndex = 0)

      val chunk2 = ShortArray(READ_SAMPLES) { SENTINEL }
      val n2 = boundedRead(record, chunk2)
      assertMatchesSyntheticPcm(chunk2, n2, READ_SAMPLES, startIndex = READ_SAMPLES)

      // Negative 1: injected silence is rejected.
      installRobolectricShortSource { dst, offset, size ->
        for (i in 0 until size) dst[offset + i] = 0
        size
      }
      val silentChunk = ShortArray(READ_SAMPLES) { SENTINEL }
      val nSilent = boundedRead(record, silentChunk)
      assertEquals(READ_SAMPLES, nSilent)
      val err = assertThrows(AssertionError::class.java) {
        assertMatchesSyntheticPcm(silentChunk, nSilent, READ_SAMPLES, startIndex = 0)
      }
      assertTrue(err.message!!.contains("silence"))

      // Negative 2: injected wrong pattern (inverted) is rejected.
      installRobolectricShortSource { dst, offset, size ->
        for (i in 0 until size) dst[offset + i] = (-syntheticSample(i)).toShort()
        size
      }
      val wrongChunk = ShortArray(READ_SAMPLES) { SENTINEL }
      val nWrong = boundedRead(record, wrongChunk)
      assertEquals(READ_SAMPLES, nWrong)
      assertThrows(AssertionError::class.java) {
        assertMatchesSyntheticPcm(wrongChunk, nWrong, READ_SAMPLES, startIndex = 0)
      }

      record.stop()
      assertEquals(AudioRecord.RECORDSTATE_STOPPED, record.recordingState)
    } finally {
      clearRobolectricSource()
      record.release()
    }
    assertEquals(AudioRecord.STATE_UNINITIALIZED, record.state)
  }

  /**
   * Future acceptance gate for a simulated microphone input in apksim (`-e mic synthetic`):
   * requires a built-in mic device, rejects capture when RECORD_AUDIO is denied, and delivers the
   * exact deterministic mono PCM across consecutive bounded reads when RECORD_AUDIO is granted.
   */
  @Test
  fun syntheticMicrophoneEndToEndAcceptance() {
    assumeTrue("run with -e mic synthetic once simulated microphone input exists", onSimulator && micMode == "synthetic")

    assertTrue(
      "FEATURE_MICROPHONE should be true when synthetic mic is enabled",
      context.packageManager.hasSystemFeature(PackageManager.FEATURE_MICROPHONE),
    )
    val inputs = am.getDevices(AudioManager.GET_DEVICES_INPUTS)
    assertTrue(
      "GET_DEVICES_INPUTS should list TYPE_BUILTIN_MIC: ${inputs.map { it.type }}",
      inputs.any { it.type == AudioDeviceInfo.TYPE_BUILTIN_MIC },
    )

    val minBytes = AudioRecord.getMinBufferSize(SAMPLE_RATE, CHANNEL_CONFIG, ENCODING)
    assertTrue("min buffer size must be positive: $minBytes", minBytes > 0)
    val bufferBytes = maxOf(minBytes, READ_SAMPLES * 2)

    // 1. Permission-denied case must reject AudioRecord creation or initialization.
    shell("pm revoke ${context.packageName} ${Manifest.permission.RECORD_AUDIO}")
    assertEquals(PackageManager.PERMISSION_DENIED, context.checkSelfPermission(Manifest.permission.RECORD_AUDIO))
    var deniedRecord: AudioRecord? = null
    val rejectedOnDenied = try {
      deniedRecord = createAudioRecord(bufferBytes)
      deniedRecord.state != AudioRecord.STATE_INITIALIZED
    } catch (_: SecurityException) {
      true
    } catch (_: UnsupportedOperationException) {
      true
    } finally {
      deniedRecord?.release()
    }
    assertTrue("AudioRecord must refuse initialization when RECORD_AUDIO is denied", rejectedOnDenied)

    // 2. Permission-granted case delivers the deterministic mono PCM pattern.
    shell("pm grant ${context.packageName} ${Manifest.permission.RECORD_AUDIO}")
    assertEquals(PackageManager.PERMISSION_GRANTED, context.checkSelfPermission(Manifest.permission.RECORD_AUDIO))
    val record = createAudioRecord(bufferBytes)
    try {
      assertEquals(AudioRecord.STATE_INITIALIZED, record.state)
      assertNotEquals("bufferSizeInFrames should be reported once shadowed", 0, record.bufferSizeInFrames)
      record.startRecording()
      assertEquals(AudioRecord.RECORDSTATE_RECORDING, record.recordingState)

      val first = ShortArray(READ_SAMPLES) { SENTINEL }
      val n1 = boundedRead(record, first)
      assertMatchesSyntheticPcm(first, n1, READ_SAMPLES, startIndex = 0)

      val second = ShortArray(READ_SAMPLES) { SENTINEL }
      val n2 = boundedRead(record, second)
      assertMatchesSyntheticPcm(second, n2, READ_SAMPLES, startIndex = READ_SAMPLES)

      record.stop()
      assertEquals(AudioRecord.RECORDSTATE_STOPPED, record.recordingState)
    } finally {
      record.release()
    }
    assertEquals(AudioRecord.STATE_UNINITIALIZED, record.state)
  }

  @Suppress("MissingPermission")
  private fun createAudioRecord(bufferBytes: Int): AudioRecord =
    AudioRecord.Builder()
      .setAudioSource(MediaRecorder.AudioSource.MIC)
      .setAudioFormat(
        AudioFormat.Builder()
          .setSampleRate(SAMPLE_RATE)
          .setChannelMask(CHANNEL_CONFIG)
          .setEncoding(ENCODING)
          .build(),
      )
      .setBufferSizeInBytes(bufferBytes)
      .build()

  /** Runs a blocking AudioRecord.read on a daemon worker with a strict wall-clock bound. */
  private fun boundedRead(record: AudioRecord, dst: ShortArray): Int {
    val done = CountDownLatch(1)
    val result = AtomicInteger(Int.MIN_VALUE)
    val failure = AtomicReference<Throwable?>(null)
    val reader = thread(isDaemon = true, name = "audiorecord-probe-read") {
      try {
        result.set(record.read(dst, 0, dst.size, AudioRecord.READ_BLOCKING))
      } catch (t: Throwable) {
        failure.set(t)
      } finally {
        done.countDown()
      }
    }
    if (!done.await(READ_TIMEOUT_MS, TimeUnit.MILLISECONDS)) {
      reader.interrupt()
      throw AssertionError("AudioRecord.read did not finish within ${READ_TIMEOUT_MS}ms")
    }
    failure.get()?.let { throw AssertionError("AudioRecord.read threw: $it", it) }
    return result.get()
  }

  private fun installRobolectricShortSource(fill: (ShortArray, Int, Int) -> Int) {
    val shadowClass = Class.forName("org.robolectric.shadows.ShadowAudioRecord")
    val sourceIface = Class.forName("org.robolectric.shadows.ShadowAudioRecord\$AudioRecordSource")
    val proxy = Proxy.newProxyInstance(sourceIface.classLoader, arrayOf(sourceIface)) { _, method, args ->
      when (method.name) {
        "readInShortArray" -> fill(args[0] as ShortArray, args[1] as Int, args[2] as Int)
        else -> 0
      }
    }
    shadowClass.getMethod("setSource", sourceIface).invoke(null, proxy)
    installedRobolectricSource = true
  }

  private fun clearRobolectricSource() {
    runCatching {
      Class.forName("org.robolectric.shadows.ShadowAudioRecord").getMethod("clearSource").invoke(null)
    }
    installedRobolectricSource = false
  }

  private fun shell(command: String): String {
    val pfd = instrumentation.uiAutomation.executeShellCommand(command)
    return ParcelFileDescriptor.AutoCloseInputStream(pfd).use { it.readBytes().decodeToString() }
  }

  companion object {
    const val SAMPLE_RATE = 16_000
    const val CHANNEL_CONFIG = AudioFormat.CHANNEL_IN_MONO
    const val ENCODING = AudioFormat.ENCODING_PCM_16BIT
    const val READ_SAMPLES = 1024
    const val READ_TIMEOUT_MS = 3_000L
    const val SENTINEL: Short = 0x5A5A
    private const val MIN_PEAK_AMPLITUDE = 1000

    /**
     * Pure-integer deterministic mono 16-bit PCM sample at [index]: sum of two coprime-period
     * triangle waves (periods 32 and 53, peak ~14000). Bit-exact across JVMs/CPUs, non-silent,
     * and sensitive to shifts, inversions, or frequency/truncation errors.
     */
    fun syntheticSample(index: Int): Short {
      val a = triangleWave(index, period = 32, amplitude = 9000)
      val b = triangleWave(index, period = 53, amplitude = 5000)
      return (a + b).toShort()
    }

    fun generateSyntheticPcm(count: Int, startIndex: Int = 0): ShortArray =
      ShortArray(count) { i -> syntheticSample(startIndex + i) }

    private fun triangleWave(index: Int, period: Int, amplitude: Int): Int {
      val half = period / 2
      val phase = ((index % period) + period) % period
      val ramp = if (phase <= half) phase else period - phase
      return (ramp * 2 * amplitude) / half - amplitude
    }

    /**
     * Acceptance assertion for synthetic mono 16-bit PCM capture: rejects error codes/short reads,
     * silence (all zeros or below amplitude floor), untouched/constant buffers, and any sample
     * mismatch against [syntheticSample].
     */
    fun assertMatchesSyntheticPcm(
      actual: ShortArray,
      count: Int,
      expectedCount: Int,
      startIndex: Int = 0,
    ) {
      if (count != expectedCount) {
        throw AssertionError("expected $expectedCount PCM samples, got read count $count")
      }
      var maxAbs = 0
      var minVal = Int.MAX_VALUE
      var maxVal = Int.MIN_VALUE
      for (i in 0 until count) {
        val v = actual[i].toInt()
        val a = abs(v)
        if (a > maxAbs) maxAbs = a
        if (v < minVal) minVal = v
        if (v > maxVal) maxVal = v
      }
      if (maxAbs < MIN_PEAK_AMPLITUDE) {
        throw AssertionError("captured silence (maxAbs=$maxAbs < $MIN_PEAK_AMPLITUDE across $count samples)")
      }
      if (minVal == maxVal) {
        throw AssertionError("captured constant buffer (all samples=$minVal, untouched sentinel=${minVal == SENTINEL.toInt()})")
      }
      for (i in 0 until count) {
        val expected = syntheticSample(startIndex + i)
        if (actual[i] != expected) {
          throw AssertionError(
            "PCM mismatch at sample ${startIndex + i} (offset $i): expected $expected, got ${actual[i]}",
          )
        }
      }
    }
  }
}
