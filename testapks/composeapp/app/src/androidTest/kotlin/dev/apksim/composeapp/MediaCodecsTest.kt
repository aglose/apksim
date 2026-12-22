package dev.apksim.composeapp

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaCodecInfo.CodecCapabilities
import android.media.MediaCodecInfo.CodecProfileLevel
import android.media.MediaCodecList
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaMuxer
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.random.Random
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** The AAC and H.264 encoders and the Opus decoder: what goes in is heard and seen in what comes out, and the list says what works. */
@RunWith(AndroidJUnit4::class)
class MediaCodecsTest {
  private val context = InstrumentationRegistry.getInstrumentation().targetContext

  private class Packet(val bytes: ByteArray, val timeUs: Long, val flags: Int) {
    val config get() = flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0
    val key get() = flags and MediaCodec.BUFFER_FLAG_KEY_FRAME != 0
  }

  /** What a codec gave: its last output format and every buffer but the empty end-of-stream one. */
  private class Output(val format: MediaFormat, val all: List<Packet>, val endUs: Long) {
    val packets = all.filter { !it.config }
    fun joined() = ByteArrayOutputStream().also { o -> packets.forEach { o.write(it.bytes) } }.toByteArray()
  }

  private fun copy(b: ByteBuffer, info: MediaCodec.BufferInfo) =
    Packet(ByteArray(info.size).also { b.position(info.offset); b.get(it) }, info.presentationTimeUs, info.flags)

  /** Runs a configured codec to the end of its input; [feed] fills input [n], or gives null when there is no more. */
  private fun run(codec: MediaCodec, endUs: Long = 0, feed: (codec: MediaCodec, index: Int, n: Int) -> Pair<Int, Long>?): Output {
    val out = mutableListOf<Packet>()
    val info = MediaCodec.BufferInfo()
    var format: MediaFormat? = null
    var n = 0
    var fed = false
    val deadline = System.nanoTime() + 30_000_000_000
    while (System.nanoTime() < deadline) {
      if (!fed) {
        val i = codec.dequeueInputBuffer(2_000)
        if (i >= 0) {
          val filled = feed(codec, i, n++)
          if (filled != null) codec.queueInputBuffer(i, 0, filled.first, filled.second, 0)
          else codec.queueInputBuffer(i, 0, 0, endUs, MediaCodec.BUFFER_FLAG_END_OF_STREAM).also { fed = true }
        }
      }
      val o = codec.dequeueOutputBuffer(info, 2_000)
      if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
        assertTrue("the format comes before the output it is of", out.isEmpty())
        format = codec.outputFormat
      }
      if (o < 0) continue
      if (info.size > 0) out += copy(codec.getOutputBuffer(o)!!, info)
      codec.releaseOutputBuffer(o, false)
      if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return Output(requireNotNull(format) { "no output format" }, out, info.presentationTimeUs)
    }
    throw AssertionError("no end of stream after $n inputs and ${out.size} outputs")
  }

  // ------------------------------------------------------------------------------------------------ sound

  /** Interleaved 16-bit PCM, a tone for each channel. */
  private fun tones(rate: Int, seconds: Double, vararg hz: Double): ByteArray {
    val n = (rate * seconds).toInt()
    val b = ByteBuffer.allocate(n * 2 * hz.size).order(ByteOrder.LITTLE_ENDIAN)
    for (i in 0 until n) for (f in hz) b.putShort((sin(2 * PI * f * i / rate) * 12_000).roundToInt().toShort())
    return b.array()
  }

  private fun channel(pcm: ByteArray, channels: Int, c: Int): DoubleArray {
    val s = ByteBuffer.wrap(pcm).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
    return DoubleArray(s.remaining() / channels) { s[it * channels + c].toDouble() }
  }

  /** The amplitude of [hz] in [x], and the share of all its power that is. */
  private fun tone(x: DoubleArray, rate: Int, hz: Double): Pair<Double, Double> {
    var re = 0.0
    var im = 0.0
    var power = 0.0
    for (i in x.indices) {
      re += x[i] * kotlin.math.cos(2 * PI * hz * i / rate)
      im += x[i] * sin(2 * PI * hz * i / rate)
      power += x[i] * x[i]
    }
    val amplitude = 2 * hypot(re, im) / x.size
    return amplitude to amplitude * amplitude / 2 / (power / x.size + 1e-9)
  }

  private fun assertTone(what: String, x: DoubleArray, rate: Int, hz: Double, amplitude: Double = 12_000.0) {
    val (a, share) = tone(x, rate, hz)
    assertTrue("$what: $hz Hz at $a of $amplitude", a in amplitude * 0.85..amplitude * 1.15)
    assertTrue("$what: $hz Hz is ${share * 100}% of the sound", share > 0.97)
  }

  private fun aac(rate: Int, channels: Int, bitrate: Int) = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, rate, channels).apply {
    setInteger(MediaFormat.KEY_AAC_PROFILE, CodecProfileLevel.AACObjectLC)
    setInteger(MediaFormat.KEY_BIT_RATE, bitrate)
  }

  private fun encoder(format: MediaFormat, called: String? = null): MediaCodec {
    val name = called ?: MediaCodecList(MediaCodecList.REGULAR_CODECS).findEncoderForFormat(format)
    assertNotNull("no encoder is listed for $format", name)
    return MediaCodec.createByCodecName(name!!).apply { configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE) }
  }

  private fun encodeSound(format: MediaFormat, pcm: ByteArray, piece: Int = 3000): Output {
    val frame = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT) * 2
    val rate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
    val codec = encoder(format)
    try {
      codec.start()
      var at = 0
      return run(codec, pcm.size / frame * 1_000_000L / rate) { c, i, _ ->
        val b = c.getInputBuffer(i)!!
        val n = minOf(b.remaining(), piece, pcm.size - at) / frame * frame
        if (n == 0) return@run null
        b.put(pcm, at, n)
        (n to at / frame * 1_000_000L / rate).also { at += n }
      }
    } finally {
      codec.release()
    }
  }

  private fun decode(format: MediaFormat, packets: List<Packet>): Output {
    val codec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
    try {
      codec.configure(format, null, null, 0)
      codec.start()
      return run(codec) { c, i, n ->
        packets.getOrNull(n)?.let { p ->
          c.getInputBuffer(i)!!.put(p.bytes)
          p.bytes.size to p.timeUs
        }
      }
    } finally {
      codec.release()
    }
  }

  private fun assertSound(what: String, format: MediaFormat, o: Output, samples: Int, vararg hz: Double) {
    val rate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
    val csd = o.format.getByteBuffer("csd-0")
    assertNotNull("$what: no csd-0 in ${o.format}", csd)
    val index = listOf(96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000).indexOf(rate)
    val config = csd!!.getShort(csd.position()).toInt() and 0xffff
    assertEquals("$what: AAC-LC", 2, config shr 11)
    assertEquals("$what: rate", index, config shr 7 and 15)
    assertEquals("$what: channels", hz.size, config shr 3 and 15)
    val times = o.packets.map { it.timeUs }
    assertTrue("$what: times go forward: $times", times.zipWithNext().all { (a, b) -> b > a })
    assertTrue("$what: steps of 1024 samples: $times", times.zipWithNext().all { (a, b) -> abs(b - a - 1024e6 / rate) < 100 })
    assertEquals("$what: the end's time", samples * 1_000_000L / rate, o.endUs)
    val sound = decode(o.format, o.packets)
    val pcm = sound.joined()
    val got = pcm.size / 2 / hz.size
    assertTrue("$what: $got samples from $samples", got in samples..samples + 6 * 1024)
    // The middle: a lead-in of silence comes first, and may be left out by the encoder.
    hz.forEachIndexed { c, f ->
      val x = channel(pcm, hz.size, c)
      assertTone("$what, channel $c", x.copyOfRange(4096, samples - 1024), rate, f)
    }
  }

  @Test
  fun anAacEncodersPacketsAreTheSoundThatWentIn() {
    for ((rate, hz) in listOf(44_100 to doubleArrayOf(440.0, 1500.0), 48_000 to doubleArrayOf(1000.0), 16_000 to doubleArrayOf(440.0), 22_050 to doubleArrayOf(1500.0, 440.0))) {
      val format = aac(rate, hz.size, if (rate > 32_000) 128_000 else 32_000 * hz.size)
      val o = encodeSound(format, tones(rate, 1.0, *hz))
      val config = o.all.first()
      assertTrue("$rate Hz: the configuration comes first", config.config)
      assertArrayEquals("$rate Hz", o.format.getByteBuffer("csd-0")!!.let { b -> ByteArray(b.remaining()).also { b.duplicate().get(it) } }, config.bytes)
      assertSound("$rate Hz, ${hz.size} channels", format, o, rate, *hz)
    }
  }

  /** HE-AAC's configuration in an input buffer, not the format: the decoder gives twice the core's rate, and stereo of a mono core, and says so. */
  @Test
  fun anAacDecoderSaysWhatAQueuedConfigurationGives() {
    for ((name, core) in listOf("aac-he.m4a" to 2, "aac-he-v2.m4a" to 1)) {
      val (track, packets) = extract(asset(name).path)
      val config = Packet(bytes(track.getByteBuffer("csd-0")!!), 0, MediaCodec.BUFFER_FLAG_CODEC_CONFIG)
      val codec = MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
      try {
        codec.configure(MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, 22_050, core), null, null, 0)
        codec.start()
        val first = codec.dequeueInputBuffer(1_000_000)
        codec.getInputBuffer(first)!!.put(config.bytes)
        codec.queueInputBuffer(first, 0, config.bytes.size, 0, config.flags)
        val o = run(codec) { c, i, n ->
          packets.getOrNull(n)?.let { p ->
            c.getInputBuffer(i)!!.put(p.bytes)
            p.bytes.size to p.timeUs
          }
        }
        assertEquals("$name: the rate", 44_100, o.format.getInteger(MediaFormat.KEY_SAMPLE_RATE))
        assertEquals("$name: the channels", 2, o.format.getInteger(MediaFormat.KEY_CHANNEL_COUNT))
        val x = channel(o.joined(), 2, 0).copyOfRange(8_192, 40_000)
        val (amplitude, share) = tone(x, 44_100, 1000.0)
        assertTrue("$name: 1000 Hz at $amplitude is ${share * 100}% of the sound", amplitude > 1000 && share > 0.9)
      } finally {
        codec.release()
      }
    }
  }

  @Test
  fun anAacEncoderTakesFloats() {
    val format = aac(44_100, 1, 96_000).apply { setInteger(MediaFormat.KEY_PCM_ENCODING, AudioFormat.ENCODING_PCM_FLOAT) }
    val pcm = ByteBuffer.allocate(44_100 * 4).order(ByteOrder.LITTLE_ENDIAN)
    for (i in 0 until 44_100) pcm.putFloat((sin(2 * PI * 440 * i / 44_100) * 12_000 / 32_768).toFloat())
    val codec = encoder(format)
    try {
      codec.start()
      var at = 0
      val o = run(codec, 1_000_000) { c, i, _ ->
        val n = minOf(4096, pcm.capacity() - at)
        if (n == 0) return@run null
        c.getInputBuffer(i)!!.put(pcm.array(), at, n)
        (n to at / 4 * 1_000_000L / 44_100).also { at += n }
      }
      assertSound("floats", format, o, 44_100, 440.0)
    } finally {
      codec.release()
    }
  }

  @Test
  fun anAacEncoderKeepsToItsBitRate() {
    val noise = Random(1).nextBytes(44_100 * 2 * 3)
    for (i in 1 until noise.size step 2) noise[i] = (noise[i] / 4).toByte()
    val bits = listOf(48_000, 128_000).associateWith { rate -> encodeSound(aac(44_100, 1, rate), noise).packets.sumOf { it.bytes.size } * 8 / 3 }
    for ((asked, got) in bits) assertTrue("asked for $asked, got $got", got in asked * 6 / 10..asked * 13 / 10)
  }

  /** The way recorders and compressors run a codec: callbacks on a thread of their own, then the file through MediaMuxer. */
  @Test
  fun anAacEncoderWorksWithCallbacksAndItsPacketsMakeAFile() {
    val format = aac(44_100, 2, 128_000)
    val pcm = tones(44_100, 1.0, 440.0, 1500.0)
    val name = MediaCodecList(MediaCodecList.REGULAR_CODECS).findEncoderForFormat(format)
    assertNotNull("no AAC encoder is listed", name)
    val file = File(context.cacheDir, "encoded.m4a")
    val muxer = MediaMuxer(file.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
    val done = CompletableFuture<Int>()
    val thread = HandlerThread("codec").apply { start() }
    val codec = MediaCodec.createByCodecName(name!!)
    try {
      codec.setCallback(object : MediaCodec.Callback() {
        var at = 0
        var ended = false
        var packets = 0

        override fun onInputBufferAvailable(c: MediaCodec, i: Int) {
          if (ended) return
          val n = minOf(4096, pcm.size - at)
          c.getInputBuffer(i)!!.put(pcm, at, n)
          ended = n == 0
          c.queueInputBuffer(i, 0, n, at / 4 * 1_000_000L / 44_100, if (ended) MediaCodec.BUFFER_FLAG_END_OF_STREAM else 0)
          at += n
        }

        override fun onOutputBufferAvailable(c: MediaCodec, i: Int, info: MediaCodec.BufferInfo) {
          if (info.size > 0 && info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0) {
            muxer.writeSampleData(0, c.getOutputBuffer(i)!!, info)
            packets++
          }
          c.releaseOutputBuffer(i, false)
          if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) done.complete(packets)
        }

        override fun onOutputFormatChanged(c: MediaCodec, format: MediaFormat) {
          try {
            val fromCallback = format.getByteBuffer("csd-0")!!
            val csd = ByteArray(fromCallback.remaining()).also { fromCallback.get(it) }
            val fromCodec = c.outputFormat.getByteBuffer("csd-0")!!
            assertArrayEquals("draining the callback's csd-0 leaves getOutputFormat() readable", csd, ByteArray(fromCodec.remaining()).also { fromCodec.get(it) })
            assertArrayEquals("draining getOutputFormat()'s csd-0 leaves the next call readable", csd, bytes(c.outputFormat.getByteBuffer("csd-0")!!))
            muxer.addTrack(c.outputFormat)
            muxer.start()
          } catch (t: Throwable) {
            done.completeExceptionally(t)
          }
        }

        override fun onError(c: MediaCodec, e: MediaCodec.CodecException) {
          done.completeExceptionally(e)
        }
      }, Handler(thread.looper))
      codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
      codec.start()
      val packets = done.get(30, TimeUnit.SECONDS)
      assertTrue("$packets packets", packets in 43..50)
    } finally {
      codec.release()
      thread.quitSafely()
    }
    muxer.stop()
    muxer.release()
    val (track, samples) = extract(file.path)
    val out = channel(decode(track, samples).joined(), 2, 1)
    assertTone("the file's second channel", out.copyOfRange(4096, 40_000), 44_100, 1500.0)
    file.delete()
  }

  private fun extract(path: String, fromUs: Long = 0): Pair<MediaFormat, List<Packet>> {
    val e = MediaExtractor()
    e.setDataSource(path)
    try {
      assertEquals("$path has one track", 1, e.trackCount)
      e.selectTrack(0)
      if (fromUs > 0) e.seekTo(fromUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
      val b = ByteBuffer.allocate(1 shl 20)
      val samples = buildList {
        while (true) {
          b.clear()
          val n = e.readSampleData(b, 0)
          if (n < 0) break
          add(Packet(ByteArray(n).also { b.position(0); b.get(it) }, e.sampleTime, 0))
          e.advance()
        }
      }
      return e.getTrackFormat(0) to samples
    } finally {
      e.release()
    }
  }

  private fun asset(name: String) = File(context.cacheDir, "in-$name").apply {
    context.assets.open("media/$name").use { i -> outputStream().use(i::copyTo) }
  }

  /** A voice note: an Ogg file of Opus, read by the framework's extractor and decoded by the framework's codec. */
  @Test
  fun anOpusFileIsHeard() {
    val (format, packets) = extract(asset("opus.ogg").path)
    assertEquals(MediaFormat.MIMETYPE_AUDIO_OPUS, format.getString(MediaFormat.KEY_MIME))
    assertEquals(48_000, format.getInteger(MediaFormat.KEY_SAMPLE_RATE))
    val head = format.getByteBuffer("csd-0")!!
    assertEquals("OpusHead", String(ByteArray(8).also { head.duplicate().get(it) }))
    val leadIn = format.getByteBuffer("csd-1")!!.order(ByteOrder.nativeOrder()).getLong(0) * 48 / 1_000_000
    assertEquals("the lead-in in csd-1 and in the header", head.order(ByteOrder.LITTLE_ENDIAN).getShort(10).toLong(), leadIn)
    val durationUs = format.getLong(MediaFormat.KEY_DURATION)
    assertTrue("$durationUs us", durationUs in 990_000..1_010_000)

    assertNotNull("no decoder is listed", MediaCodecList(MediaCodecList.REGULAR_CODECS).findDecoderForFormat(format))
    val channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
    val out = decode(format, packets)
    assertEquals(48_000, out.format.getInteger(MediaFormat.KEY_SAMPLE_RATE))
    assertEquals(channels, out.format.getInteger(MediaFormat.KEY_CHANNEL_COUNT))
    val x = channel(out.joined(), channels, 0)
    // 20 ms packets, all of them heard but the lead-in.
    assertEquals("samples", packets.size * 960 - leadIn, x.size.toLong())
    val amplitude = x.maxOf { abs(it) }
    assertTrue("it is not silent: $amplitude", amplitude > 1000)
    assertTone("the tone", x.copyOfRange(960, 47_000), 48_000, 1000.0, tone(x.copyOfRange(4800, 43_200), 48_000, 1000.0).first)
    assertTrue("the tone is there from the start", x.take(480).maxOf { abs(it) } > amplitude / 2)

    val withoutCsd1 = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_OPUS, 48_000, channels).apply {
      setByteBuffer("csd-0", head.duplicate())
      setByteBuffer("csd-2", format.getByteBuffer("csd-2")!!.duplicate())
    }
    assertEquals("samples without csd-1", packets.size * 960 - leadIn, channel(decode(withoutCsd1, packets).joined(), channels, 0).size.toLong())
  }

  /** After a seek 80 ms are decoded and thrown away, for the decoder to find its feet (RFC 7845 4.6). */
  @Test
  fun anOpusDecoderGoesOnFromASeek() {
    val (format, packets) = extract(asset("opus.ogg").path)
    val codec = MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_AUDIO_OPUS)
    try {
      codec.configure(format, null, null, 0)
      codec.start()
      fun all(p: List<Packet>) = run(codec) { c, i, n -> p.getOrNull(n)?.let { c.getInputBuffer(i)!!.put(it.bytes); it.bytes.size to it.timeUs } }
      all(packets)
      codec.flush()
      val rest = packets.drop(25)
      val out = mutableListOf<Packet>()
      val info = MediaCodec.BufferInfo()
      var n = 0
      while (n <= rest.size || info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM == 0) {
        val i = if (n <= rest.size) codec.dequeueInputBuffer(2_000) else -1
        if (i >= 0) {
          val p = rest.getOrNull(n++)
          if (p != null) codec.getInputBuffer(i)!!.put(p.bytes)
          codec.queueInputBuffer(i, 0, p?.bytes?.size ?: 0, p?.timeUs ?: 0, if (p == null) MediaCodec.BUFFER_FLAG_END_OF_STREAM else 0)
        }
        val o = codec.dequeueOutputBuffer(info, 2_000)
        if (o < 0) continue
        if (info.size > 0) out += copy(codec.getOutputBuffer(o)!!, info)
        codec.releaseOutputBuffer(o, false)
      }
      val channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
      val x = channel(ByteArrayOutputStream().also { b -> out.forEach { b.write(it.bytes) } }.toByteArray(), channels, 0)
      assertEquals("samples after the seek", (rest.size - 4) * 960, x.size)
      assertTone("after the seek", x.copyOfRange(0, 9_600), 48_000, 1000.0, tone(x, 48_000, 1000.0).first)
    } finally {
      codec.release()
    }
  }

  // ------------------------------------------------------------------------------------------------ pictures

  private val w = 320
  private val h = 240

  private fun avc(bitrate: Int = 1_000_000, colour: Int = CodecCapabilities.COLOR_FormatYUV420Flexible, width: Int = w, height: Int = h) =
    MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height).apply {
      setInteger(MediaFormat.KEY_COLOR_FORMAT, colour)
      setInteger(MediaFormat.KEY_BIT_RATE, bitrate)
      setInteger(MediaFormat.KEY_FRAME_RATE, 30)
      setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
    }

  /** Four quarters, each a colour of its own (Y, U, V and the BT.601 RGB they are), which move round every ten frames. */
  private val colours = arrayOf(intArrayOf(81, 90, 240, 254, 0, 0), intArrayOf(145, 54, 34, 0, 255, 1), intArrayOf(41, 240, 110, 0, 0, 255), intArrayOf(180, 128, 128, 191, 191, 191))

  private fun colour(frame: Int, right: Boolean, below: Boolean) = colours[((if (right) 1 else 0) + (if (below) 2 else 0) + frame / 10) % 4]

  private fun plane(p: Int, x: Int, y: Int, n: Int) = colour(n, x >= (if (p == 0) w / 2 else w / 4), y >= (if (p == 0) h / 2 else h / 4))[p].toByte()

  /** Frame [n] into an input buffer, by its Image or by hand in the layout the input format gives. */
  private fun picture(codec: MediaCodec, i: Int, n: Int, colour: Int) {
    if (colour == CodecCapabilities.COLOR_FormatYUV420Flexible) {
      val image = codec.getInputImage(i)!!
      assertEquals(w, image.width)
      assertEquals(h, image.height)
      image.planes.forEachIndexed { p, plane ->
        for (y in 0 until if (p == 0) h else h / 2) for (x in 0 until if (p == 0) w else w / 2) {
          plane.buffer.put(y * plane.rowStride + x * plane.pixelStride, plane(p, x, y, n))
        }
      }
      return
    }
    val b = codec.getInputBuffer(i)!!
    val format = codec.inputFormat
    val stride = if (format.containsKey(MediaFormat.KEY_STRIDE)) format.getInteger(MediaFormat.KEY_STRIDE) else w
    val slice = if (format.containsKey(MediaFormat.KEY_SLICE_HEIGHT)) format.getInteger(MediaFormat.KEY_SLICE_HEIGHT) else h
    for (y in 0 until h) for (x in 0 until w) b.put(y * stride + x, plane(0, x, y, n))
    for (y in 0 until h / 2) for (x in 0 until w / 2) for (p in 1..2) {
      val at = if (colour == CodecCapabilities.COLOR_FormatYUV420SemiPlanar) stride * slice + y * stride + 2 * x + p - 1
      else stride * slice + (p - 1) * (stride / 2) * (slice / 2) + y * (stride / 2) + x
      b.put(at, plane(p, x, y, n))
    }
  }

  private fun time(n: Int) = n * 1_000_000L / 30

  private fun encodePictures(format: MediaFormat, frames: Int, name: String? = null, before: (MediaCodec, Int) -> Unit = { _, _ -> }): Output {
    val codec = encoder(format, name)
    try {
      codec.start()
      return run(codec, time(frames)) { c, i, n ->
        if (n == frames) return@run null
        before(c, n)
        picture(c, i, n, format.getInteger(MediaFormat.KEY_COLOR_FORMAT))
        w * h * 3 / 2 to time(n)
      }
    } finally {
      codec.release()
    }
  }

  private fun assertPictures(what: String, o: Output, frames: Int) {
    val file = File(context.cacheDir, "encoded.mp4")
    val muxer = MediaMuxer(file.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
    val track = muxer.addTrack(o.format)
    muxer.start()
    for (p in o.packets) muxer.writeSampleData(track, ByteBuffer.wrap(p.bytes), MediaCodec.BufferInfo().apply { set(0, p.bytes.size, p.timeUs, p.flags) })
    muxer.stop()
    muxer.release()
    val r = MediaMetadataRetriever()
    r.setDataSource(file.path)
    for (n in 5 until frames step 10) {
      val b = r.getFrameAtTime(time(n), MediaMetadataRetriever.OPTION_CLOSEST)
      assertNotNull("$what: no picture $n", b)
      assertEquals("$what: width", w, b!!.width)
      assertEquals("$what: height", h, b.height)
      for (right in listOf(false, true)) for (below in listOf(false, true)) {
        val c = b.getPixel(if (right) w * 3 / 4 else w / 4, if (below) h * 3 / 4 else h / 4)
        val got = listOf(c shr 16 and 255, c shr 8 and 255, c and 255)
        val want = colour(n, right, below).drop(3)
        assertTrue("$what, picture $n, ${if (below) "below" else "above"} ${if (right) "right" else "left"}: $got for $want", got.zip(want).all { (a, e) -> abs(a - e) <= 16 })
      }
    }
    r.release()
    file.delete()
  }

  private fun bytes(b: ByteBuffer) = ByteArray(b.remaining()).also { b.duplicate().get(it) }

  @Test
  fun anH264EncodersPicturesAreTheOnesThatWentIn() {
    val listed = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.filter { it.isEncoder && MediaFormat.MIMETYPE_VIDEO_AVC in it.supportedTypes }
    assertTrue("no H.264 encoder is listed", listed.isNotEmpty())
    val formats = listed[0].getCapabilitiesForType(MediaFormat.MIMETYPE_VIDEO_AVC).colorFormats
    for (colour in listOf(CodecCapabilities.COLOR_FormatYUV420Flexible, CodecCapabilities.COLOR_FormatYUV420SemiPlanar, CodecCapabilities.COLOR_FormatYUV420Planar)) {
      if (colour !in formats) continue
      val what = "colour format $colour"
      val o = encodePictures(avc(colour = colour), 40)
      assertEquals("$what: a packet a picture, at its time", (0 until 40).map(::time), o.packets.map { it.timeUs })
      assertEquals("$what: the end's time", time(40), o.endUs)
      val sps = bytes(o.format.getByteBuffer("csd-0")!!)
      val pps = bytes(o.format.getByteBuffer("csd-1")!!)
      assertArrayEquals("$what: csd-0 is an SPS", byteArrayOf(0, 0, 0, 1, 7), sps.copyOf(5).also { it[4] = (it[4].toInt() and 31).toByte() })
      assertArrayEquals("$what: csd-1 is a PPS", byteArrayOf(0, 0, 0, 1, 8), pps.copyOf(5).also { it[4] = (it[4].toInt() and 31).toByte() })
      assertTrue("$what: they come first, on their own", o.all.first().config)
      assertArrayEquals(what, sps + pps, o.all.first().bytes)
      assertEquals(w, o.format.getInteger(MediaFormat.KEY_WIDTH))
      assertPictures(what, o, 40)
    }
  }

  @Test
  fun anH264EncoderMakesKeyFramesWhenItShould() {
    val o = encodePictures(avc(), 75) { codec, n ->
      if (n == 45) codec.setParameters(Bundle().apply { putInt(MediaCodec.PARAMETER_KEY_REQUEST_SYNC_FRAME, 0) })
    }
    val keys = o.packets.indices.filter { o.packets[it].key }
    assertEquals("the first picture is one: $keys", 0, keys.first())
    assertTrue("one a second: $keys", keys.any { it in 25..35 })
    assertTrue("one when asked for at 45: $keys", keys.any { it in 45..50 })
    assertTrue("not all of them: $keys", keys.size < 10)
    for (i in o.packets.indices) {
      val types = nalTypes(o.packets[i].bytes)
      assertEquals("picture $i says what it is: $types", o.packets[i].key, 5 in types)
      assertTrue("picture $i has parameter sets in it, which are csd-0 and csd-1: $types", 7 !in types && 8 !in types)
    }
    assertPictures("with a key frame asked for", o, 40)
  }

  private fun nalTypes(b: ByteArray) = (0 until b.size - 3).filter { b[it].toInt() == 0 && b[it + 1].toInt() == 0 && b[it + 2].toInt() == 1 }.map { b[it + 3].toInt() and 31 }

  @Test
  fun anH264EncoderKeepsToItsBitRate() {
    fun size(bitrate: Int, change: Int = 0): List<Int> {
      val random = Random(7)
      val codec = encoder(avc(bitrate))
      try {
        codec.start()
        return run(codec, time(60)) { c, i, n ->
          if (n == 60) return@run null
          if (n == 30 && change > 0) c.setParameters(Bundle().apply { putInt(MediaCodec.PARAMETER_KEY_VIDEO_BITRATE, change) })
          val image = c.getInputImage(i)!!
          image.planes.forEachIndexed { p, plane ->
            for (y in 0 until if (p == 0) h else h / 2) for (x in 0 until if (p == 0) w else w / 2) {
              plane.buffer.put(y * plane.rowStride + x * plane.pixelStride, (128 + if (p == 0) random.nextInt(-40, 40) else 0).toByte())
            }
          }
          w * h * 3 / 2 to time(n)
        }.packets.map { it.bytes.size }
      } finally {
        codec.release()
      }
    }
    val low = size(400_000).sum() * 4
    val high = size(4_000_000).sum() * 4
    assertTrue("$low and $high bits a second for 400,000 and 4,000,000", high > low * 5 / 2)
    assertTrue("$high bits a second for 4,000,000", high < 6_500_000)
    val changed = size(4_000_000, 400_000)
    assertTrue("a lower rate from the middle on: $changed", changed.takeLast(15).sum() * 2 < changed.subList(12, 27).sum())
  }

  // ------------------------------------------------------------------------------------------------ the list

  @Test
  fun theListSaysWhatTheEncodersDo() {
    val list = MediaCodecList(MediaCodecList.REGULAR_CODECS)
    val decoders = list.codecInfos.filter { !it.isEncoder }.map { it.name }
    val decoder = MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
    assertEquals("a decoder's information", decoder.name, decoder.codecInfo.name)
    assertThrows(IllegalStateException::class.java) { decoder.getOutputFormat(0) }
    decoder.release()
    for (type in listOf(MediaFormat.MIMETYPE_AUDIO_AAC, MediaFormat.MIMETYPE_VIDEO_AVC)) {
      val infos = list.codecInfos.filter { it.isEncoder && type in it.supportedTypes }
      assertTrue("no encoder is listed for $type", infos.isNotEmpty())
      val byType = MediaCodec.createEncoderByType(type)
      assertTrue("${byType.name} is listed", infos.any { it.name == byType.name })
      assertFalse("${byType.name} is a decoder", byType.name in decoders)
      assertEquals("the information of the codec itself", byType.name, byType.codecInfo.name)
      assertTrue("${byType.name} says it is an encoder", byType.codecInfo.isEncoder)
      byType.release()
    }
  }

  private fun opens(name: String, format: MediaFormat): Boolean {
    val codec = MediaCodec.createByCodecName(name)
    return try {
      codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
      true
    } catch (_: IllegalArgumentException) {
      false
    } catch (_: MediaCodec.CodecException) {
      false
    } finally {
      codec.release()
    }
  }

  @Test
  fun everySoundSettingListedOpensAndTheOthersDoNot() {
    val type = MediaFormat.MIMETYPE_AUDIO_AAC
    val info = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.first { it.isEncoder && type in it.supportedTypes }
    val caps = info.getCapabilitiesForType(type)
    val audio = caps.audioCapabilities!!
    assertTrue("AAC-LC", caps.profileLevels.any { it.profile == CodecProfileLevel.AACObjectLC })
    for (rate in intArrayOf(8000, 11_025, 12_000, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000)) for (channels in 1..2) {
      assertTrue("$rate Hz is listed", audio.isSampleRateSupported(rate))
      val format = aac(rate, channels, 48_000)
      assertTrue("$format is supported", caps.isFormatSupported(format))
      assertTrue("$format opens", opens(info.name, format))
    }
    val odd = aac(13_000, 1, 48_000)
    if (!caps.isFormatSupported(odd)) assertFalse("$odd is not listed but opens", opens(info.name, odd))
    val many = aac(48_000, audio.maxInputChannelCount + 1, 128_000)
    assertFalse("$many is listed", caps.isFormatSupported(many))
    assertFalse("$many opens", opens(info.name, many))
    val profiles = caps.profileLevels.map { it.profile }
    for (profile in listOf(CodecProfileLevel.AACObjectHE, CodecProfileLevel.AACObjectHE_PS, CodecProfileLevel.AACObjectELD) - profiles.toSet()) {
      val other = aac(44_100, 2, 48_000).apply { setInteger(MediaFormat.KEY_AAC_PROFILE, profile) }
      assertFalse("AAC profile $profile is not listed but opens", opens(info.name, other))
    }
  }

  @Test
  fun everyPictureSettingListedOpensAndTheOthersDoNot() {
    val type = MediaFormat.MIMETYPE_VIDEO_AVC
    val info = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.first { it.isEncoder && type in it.supportedTypes }
    val caps = info.getCapabilitiesForType(type)
    val video = caps.videoCapabilities!!
    for ((width, height) in listOf(176 to 144, 1280 to 720, 720 to 1280, 1920 to 1080, video.supportedWidths.lower to video.supportedHeights.lower)) {
      if (!video.isSizeSupported(width, height)) continue
      assertTrue("$width x $height opens", opens(info.name, avc(width = width, height = height)))
    }
    assertTrue("1920x1080 is listed", video.isSizeSupported(1920, 1080))
    val huge = video.supportedWidths.upper + video.widthAlignment
    assertFalse("$huge wide opens", opens(info.name, avc(width = huge, height = 720)))
    val idc = mapOf(CodecProfileLevel.AVCProfileConstrainedBaseline to 66, CodecProfileLevel.AVCProfileBaseline to 66, CodecProfileLevel.AVCProfileMain to 77, CodecProfileLevel.AVCProfileHigh to 100)
    assertTrue("a profile is listed", caps.profileLevels.isNotEmpty())
    for (p in caps.profileLevels.map { it.profile }.distinct()) {
      val want = idc[p] ?: continue
      val o = encodePictures(avc().apply { setInteger(MediaFormat.KEY_PROFILE, p); setInteger(MediaFormat.KEY_LEVEL, CodecProfileLevel.AVCLevel31) }, 12)
      assertEquals("profile $p in the SPS", want, o.format.getByteBuffer("csd-0")!!.let { it.get(it.position() + 5).toInt() and 255 })
      assertPictures("profile $p", o, 12)
    }
    // One it lacks is not an error on a device: Android's own encoder makes constrained baseline of it, and says so.
    val listed = caps.profileLevels.map { it.profile }
    val lacked = listOf(CodecProfileLevel.AVCProfileHigh, CodecProfileLevel.AVCProfileExtended, CodecProfileLevel.AVCProfileHigh422).first { it !in listed }
    val other = encodePictures(avc().apply { setInteger(MediaFormat.KEY_PROFILE, lacked) }, 12, info.name)
    val got = other.format.getInteger(MediaFormat.KEY_PROFILE)
    assertTrue("$got instead of $lacked is one of $listed", got in listed)
    assertEquals("the profile the format says is the SPS's", idc[got], other.format.getByteBuffer("csd-0")!!.let { it.get(it.position() + 5).toInt() and 255 })
    assertPictures("profile $lacked", other, 12)
    val surface = avc(colour = CodecCapabilities.COLOR_FormatSurface)
    val codec = MediaCodec.createByCodecName(info.name)
    try {
      if (CodecCapabilities.COLOR_FormatSurface in caps.colorFormats) {
        codec.configure(surface, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        codec.createInputSurface().release()
      } else {
        // An app that asks all the same is told so, rather than given a Surface nothing is read from.
        assertThrows(IllegalArgumentException::class.java) { codec.configure(surface, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE) }
        assertThrows(IllegalStateException::class.java) { codec.createInputSurface() }
      }
    } finally {
      codec.release()
    }
  }

  @Test
  fun anEncoderCanBeStoppedAndUsedAgain() {
    val format = aac(44_100, 1, 96_000)
    val pcm = tones(44_100, 1.0, 440.0)
    val codec = encoder(format)
    try {
      codec.start()
      codec.queueInputBuffer(codec.dequeueInputBuffer(1_000_000), 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
      codec.stop()
      assertThrows(IllegalStateException::class.java) { codec.dequeueInputBuffer(0) }
      codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
      codec.start()
      var at = 0
      val o = run(codec, 1_000_000) { c, i, _ ->
        val n = minOf(2048, pcm.size - at)
        if (n == 0) return@run null
        c.getInputBuffer(i)!!.put(pcm, at, n)
        (n to at / 2 * 1_000_000L / 44_100).also { at += n }
      }
      assertSound("the second run", format, o, 44_100, 440.0)
      codec.flush()  // and again from the start of a new sound, in the same run
      val i = codec.dequeueInputBuffer(1_000_000)
      assertTrue("an input buffer after flush: $i", i >= 0)
      codec.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
    } finally {
      codec.release()
    }
    assertThrows(IllegalStateException::class.java) { codec.dequeueInputBuffer(0) }
  }
}
