package dev.apksim.composeapp

import android.graphics.Bitmap
import android.media.MediaCodec
import android.media.MediaDataSource
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaMuxer
import android.os.Build
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.filters.SdkSuppress
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.nio.ByteBuffer
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/** The framework's own reading and writing of MP4 files: MediaExtractor, MediaMuxer, MediaMetadataRetriever. */
@RunWith(AndroidJUnit4::class)
class MediaFilesTest {
  private val context = InstrumentationRegistry.getInstrumentation().targetContext

  private class Sample(val bytes: ByteArray, val timeUs: Long, val flags: Int)

  private class Track(val format: MediaFormat, val samples: List<Sample>)

  private fun file(asset: String): File = File(context.cacheDir, "in-$asset").apply {
    context.assets.open("media/$asset").use { i -> outputStream().use(i::copyTo) }
  }

  private fun read(extractor: MediaExtractor): List<Track> = (0 until extractor.trackCount).map { t ->
    extractor.selectTrack(t)
    extractor.seekTo(0, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
    val samples = buildList {
      val buffer = ByteBuffer.allocate(1 shl 20)
      while (true) {
        buffer.clear()
        val n = extractor.readSampleData(buffer, 0)
        if (n < 0) break
        add(Sample(ByteArray(n).also { buffer.position(0); buffer.get(it) }, extractor.sampleTime, extractor.sampleFlags))
        extractor.advance()
      }
    }
    extractor.unselectTrack(t)
    Track(extractor.getTrackFormat(t), samples)
  }

  private fun read(f: File): List<Track> {
    val e = MediaExtractor()
    e.setDataSource(f.path)
    return read(e).also { _ -> e.release() }
  }

  @Test
  fun anExtractorGivesAnMp4sTracksAndSamples() {
    val (video) = read(file("h264-high-bframes.mp4"))
    assertEquals("video/avc", video.format.getString(MediaFormat.KEY_MIME))
    assertTrue(video.format.containsKey("csd-0") && video.format.containsKey("csd-1"))
    val start = byteArrayOf(0, 0, 0, 1)
    assertArrayEquals("samples start with a start code", start, video.samples[0].bytes.copyOf(4))
    assertTrue("the first is a key frame", video.samples[0].flags and MediaExtractor.SAMPLE_FLAG_SYNC != 0)
    val times = video.samples.map { it.timeUs }
    assertTrue("in decoding order, so B-frames' times go back: $times", times != times.sorted())
    assertEquals(times.size, times.toSet().size)
    assertTrue("${times.max()} within ${video.format.getLong(MediaFormat.KEY_DURATION)}", times.max() < video.format.getLong(MediaFormat.KEY_DURATION))

    val (sound) = read(file("aac-lc.m4a"))
    assertEquals("audio/mp4a-latm", sound.format.getString(MediaFormat.KEY_MIME))
    assertTrue(sound.format.getInteger(MediaFormat.KEY_SAMPLE_RATE) > 0)
    assertTrue(sound.samples.size > 10)
  }

  /** Android's extractor gives a FLAC file's sound itself. The file says what its MD5 is. */
  @Test
  fun anExtractorGivesAFlacFileAsPcm() {
    val f = file("flac.flac")
    val (sound) = read(f)
    assertEquals("audio/raw", sound.format.getString(MediaFormat.KEY_MIME))
    assertEquals(44_100, sound.format.getInteger(MediaFormat.KEY_SAMPLE_RATE))
    assertEquals(2, sound.format.getInteger(MediaFormat.KEY_CHANNEL_COUNT))
    assertEquals(android.media.AudioFormat.ENCODING_PCM_16BIT, sound.format.getInteger(MediaFormat.KEY_PCM_ENCODING))
    val pcm = sound.samples.fold(java.io.ByteArrayOutputStream()) { o, s -> o.apply { write(s.bytes) } }.toByteArray()
    assertArrayEquals(f.readBytes().copyOfRange(26, 42), java.security.MessageDigest.getInstance("MD5").digest(pcm))
    val e = MediaExtractor()
    e.setDataSource(f.path)
    e.selectTrack(0)
    e.seekTo(500_000, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
    val at = Math.round(e.sampleTime * 44_100 / 1e6).toInt() * 4
    assertTrue("${e.sampleTime}", e.sampleTime in 400_000..500_000)
    val buffer = ByteBuffer.allocate(1 shl 20)
    val n = e.readSampleData(buffer, 0)
    assertArrayEquals(pcm.copyOfRange(at, at + n), ByteArray(n).also { buffer.position(0); buffer.get(it) })

    // The usual loop, for an app that does not look at what the track is: a device has a decoder for PCM.
    val out = decode(e)
    assertArrayEquals("out of the decoder", pcm, out)
  }

  /** An app's usual loop: a track from its start through the decoder for it. Releases the extractor. */
  private fun decode(e: MediaExtractor): ByteArray {
    e.selectTrack(0)
    e.seekTo(0, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
    val format = e.getTrackFormat(0)
    assertTrue(android.media.MediaCodecList(android.media.MediaCodecList.REGULAR_CODECS).findDecoderForFormat(format) != null)
    val codec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
    codec.configure(format, null, null, 0)
    codec.start()
    val out = java.io.ByteArrayOutputStream()
    val info = MediaCodec.BufferInfo()
    var fed = false
    for (turn in 0 until 10_000) {
      if (!fed) {
        val i = codec.dequeueInputBuffer(10_000)
        if (i >= 0) {
          val size = e.readSampleData(codec.getInputBuffer(i)!!, 0)
          fed = size < 0
          codec.queueInputBuffer(i, 0, maxOf(size, 0), maxOf(e.sampleTime, 0), if (fed) MediaCodec.BUFFER_FLAG_END_OF_STREAM else 0)
          e.advance()
        }
      }
      val o = codec.dequeueOutputBuffer(info, 10_000)
      if (o < 0) continue
      val b = codec.getOutputBuffer(o)!!
      b.position(info.offset).limit(info.offset + info.size)
      out.write(ByteArray(info.size).also { b.get(it) })
      codec.releaseOutputBuffer(o, false)
      if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
    }
    codec.release()
    e.release()
    return out.toByteArray()
  }

  /** Android's extractor gives an app 16-bit samples, whatever the WAV has: only its media server gets floats. */
  @Test
  fun anExtractorGivesAnyWavAsPcmOf16Bits() {
    val want = ShortArray(20_000) { ((it * 37 and 0xff) - 128 shl 8).toShort() }
    val pcm = ByteBuffer.allocate(want.size * 2).order(java.nio.ByteOrder.LITTLE_ENDIAN).also { b -> want.forEach { b.putShort(it) } }.array()
    for (bits in listOf(8, 16, 24, 32, -32)) { // the last of floats
      val width = Math.abs(bits) / 8
      val size = want.size * width
      val b = ByteBuffer.allocate(44 + size).order(java.nio.ByteOrder.LITTLE_ENDIAN)
      b.put("RIFF".toByteArray()).putInt(36 + size).put("WAVEfmt ".toByteArray()).putInt(16).putShort(if (bits < 0) 3 else 1).putShort(2)
        .putInt(48_000).putInt(96_000 * width).putShort((2 * width).toShort()).putShort((8 * width).toShort()).put("data".toByteArray()).putInt(size)
      for (s in want) when (bits) {
        8 -> b.put(((s.toInt() shr 8) + 128).toByte())
        -32 -> b.putFloat(s / 32768f)
        else -> repeat(width) { b.put(if (it < width - 2) 0 else (s.toInt() shr (it - width + 2) * 8).toByte()) }
      }
      val f = File(context.cacheDir, "kind$bits.wav").apply { writeBytes(b.array()) }
      val (sound) = read(f)
      assertEquals("$bits", "audio/raw", sound.format.getString(MediaFormat.KEY_MIME))
      assertEquals("$bits", android.media.AudioFormat.ENCODING_PCM_16BIT, sound.format.getInteger(MediaFormat.KEY_PCM_ENCODING))
      assertEquals("$bits", 48_000, sound.format.getInteger(MediaFormat.KEY_SAMPLE_RATE))
      assertEquals("$bits", 2, sound.format.getInteger(MediaFormat.KEY_CHANNEL_COUNT))
      assertEquals("$bits", 208_333L, sound.format.getLong(MediaFormat.KEY_DURATION))
      assertArrayEquals("$bits", pcm, sound.samples.fold(ByteArray(0)) { a, s -> a + s.bytes })
      val e = MediaExtractor()
      e.setDataSource(f.path)
      e.selectTrack(0)
      e.seekTo(100_000, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
      assertEquals("each sample can be sought", 100_000L, e.sampleTime)
      assertArrayEquals("$bits, out of the decoder", pcm, decode(e))
    }
  }

  /** As a FLAC file of many channels or long frames says it. */
  @Test
  fun aDecoderForPcmHasRoomForWhatTheFormatSays() {
    val format = MediaFormat.createAudioFormat("audio/raw", 48_000, 2)
    format.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 200_000)
    val codec = MediaCodec.createDecoderByType("audio/raw")
    codec.configure(format, null, null, 0)
    codec.start()
    val pcm = ByteArray(200_000) { (it * 7).toByte() }
    codec.getInputBuffer(codec.dequeueInputBuffer(1_000_000).also { assertEquals(0, it) })!!.put(pcm)
    codec.queueInputBuffer(0, 0, pcm.size, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
    val info = MediaCodec.BufferInfo()
    var i = -1
    for (turn in 0 until 100) {
      i = codec.dequeueOutputBuffer(info, 10_000)
      if (i >= 0) break
    }
    assertEquals(pcm.size, info.size)
    val out = ByteArray(info.size)
    codec.getOutputBuffer(i)!!.also { it.position(info.offset) }.get(out)
    assertArrayEquals(pcm, out)
    codec.release()
  }

  @Test
  fun anExtractorGivesAnMp3sAndAnAdtsFilesFrames() {
    for (asset in listOf("mp3.mp3", "aac-lc.adts")) {
      val f = file(asset)
      val (sound) = read(f)
      val mp3 = asset == "mp3.mp3"
      assertEquals(if (mp3) "audio/mpeg" else "audio/mp4a-latm", sound.format.getString(MediaFormat.KEY_MIME))
      assertEquals("an ADTS header's facts are in csd-0", !mp3, sound.format.containsKey("csd-0"))
      if (!mp3) assertEquals(2, sound.format.getInteger(MediaFormat.KEY_AAC_PROFILE))
      val rate = sound.format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
      val frame = if (mp3) 1152 else 1024
      assertTrue(sound.samples.size > 10)
      sound.samples.forEachIndexed { i, s ->
        assertEquals("$asset $i", i * frame * 1_000_000L / rate, s.timeUs)
        assertEquals("only an MP3's frame has its header", mp3, s.bytes[0] == 0xff.toByte() && s.bytes[1].toInt() and 0xe0 == 0xe0)
      }
      val e = MediaExtractor()
      e.setDataSource(f.path)
      if (android.media.MediaCodecList(android.media.MediaCodecList.REGULAR_CODECS).findDecoderForFormat(e.getTrackFormat(0)) == null) {
        e.release()
        continue
      }
      val out = decode(e).size / 2 / sound.format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
      assertTrue("$asset: $out samples of ${sound.samples.size} frames", out in (sound.samples.size - 3) * frame..sound.samples.size * frame)
    }
  }

  @Test
  fun aSourceThatIsNotThereThrows() {
    assertThrows(java.io.IOException::class.java) { MediaExtractor().setDataSource(File(context.cacheDir, "none.mp4").path) }
    assertThrows(IllegalArgumentException::class.java) { MediaMetadataRetriever().setDataSource(File(context.cacheDir, "none.mp4").path) }
  }

  @Test
  fun countsAndLengthsAFileCannotHoldAreNotBelieved() {
    val f = File(context.cacheDir, "broken.mp4")
    for ((what, bytes) in mapOf(
      "samples in a fragment" to BrokenMp4.fragment(2_000_000_000),
      "samples of one size" to BrokenMp4.table(sampleSize = 1, count = 2_000_000_000),
      "bytes in a sample" to BrokenMp4.table(sampleSize = 0x7ffffff0, count = 1),
      "bytes in a decoder configuration" to BrokenMp4.configuration(0x83, 0xff, 0xff, 0xff, 0x7f),
      "a length past 32 bits" to BrokenMp4.configuration(0x87, 0xff, 0xff, 0xff, 0x7f),
    )) {
      f.writeBytes(bytes)
      val e = MediaExtractor()
      try {
        e.setDataSource(f.path)
        for (t in 0 until e.trackCount) {
          e.getTrackFormat(t)
          e.selectTrack(t)
        }
        e.readSampleData(ByteBuffer.allocate(1 shl 10), 0)
      } catch (_: java.io.IOException) {
        // refusing the file is an answer too
      } catch (x: Throwable) {
        throw AssertionError("$what: $x", x)
      }
      e.release()
    }
  }

  @Test
  fun whatAMuxerWritesComesBackAsItWentIn() {
    for (name in listOf("h264-baseline.mp4", "h264-high-bframes.mp4", "hevc-main.mp4", "aac-lc.m4a")) {
      val before = read(file(name))
      val out = File(context.cacheDir, "muxed.mp4")
      val muxer = MediaMuxer(out.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
      if (name.startsWith("h264")) muxer.setOrientationHint(90)
      val tracks = before.map { muxer.addTrack(it.format) }
      muxer.start()
      before.forEachIndexed { i, track ->
        for (s in track.samples) {
          muxer.writeSampleData(tracks[i], ByteBuffer.wrap(s.bytes), MediaCodec.BufferInfo().apply { set(0, s.bytes.size, s.timeUs, s.flags) })
        }
      }
      muxer.stop()
      muxer.release()
      val after = read(out)
      assertEquals(name, before.size, after.size)
      before.zip(after).forEach { (b, a) ->
        assertEquals(name, b.format.getString(MediaFormat.KEY_MIME), a.format.getString(MediaFormat.KEY_MIME))
        assertEquals(name, b.samples.size, a.samples.size)
        b.samples.zip(a.samples).forEachIndexed { i, (x, y) ->
          assertArrayEquals("$name sample $i", x.bytes, y.bytes)
          assertTrue("$name sample $i: ${x.timeUs} and ${y.timeUs}", kotlin.math.abs(x.timeUs - y.timeUs) < 1000)
          assertEquals("$name sample $i", x.flags and 1, y.flags and 1)
        }
      }
      if (name.startsWith("h264")) assertEquals(90, after[0].format.getInteger(MediaFormat.KEY_ROTATION))
      out.delete()
    }
  }

  @Test
  @SdkSuppress(minSdkVersion = 28)
  fun indexedPicturesAreInPresentationOrder() {
    val r = MediaMetadataRetriever()
    try {
      r.setDataSource(file("h264-high-bframes.mp4").path)
      // Both ends fall inside groups of B-frames. The stripes give the presentation index.
      val frames = r.getFramesAtIndex(2, 9)
      assertEquals((2..10).toList(), frames.map { MediaActivity.readIndex(Bitmap.createScaledBitmap(it, 140, 40, false)) })
      assertThrows(IllegalArgumentException::class.java) { r.getFramesAtIndex(29, 2) }
    } finally {
      r.release()
    }
  }

  @Test
  @SdkSuppress(minSdkVersion = 28)
  fun indexedPicturesAcrossAKeyFrameMatchSeparateReads() {
    val (video) = read(file("h264-high-bframes.mp4"))
    val out = File(context.cacheDir, "twice.mp4")
    val muxer = MediaMuxer(out.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
    muxer.setOrientationHint(90)
    val track = muxer.addTrack(video.format)
    muxer.start()
    repeat(2) { pass ->
      for (s in video.samples) {
        val info = MediaCodec.BufferInfo().apply { set(0, s.bytes.size, pass * 1_000_000L + s.timeUs, s.flags) }
        muxer.writeSampleData(track, ByteBuffer.wrap(s.bytes), info)
      }
    }
    muxer.stop()
    muxer.release()
    val r = MediaMetadataRetriever()
    try {
      r.setDataSource(out.path)
      val params = MediaMetadataRetriever.BitmapParams().apply { preferredConfig = Bitmap.Config.RGB_565 }
      val frames = r.getFramesAtIndex(27, 7, params)
      assertEquals(7, frames.size)
      frames.forEachIndexed { i, b ->
        assertEquals(240 to 320, b.width to b.height)
        assertEquals(Bitmap.Config.RGB_565, b.config)
        assertTrue("frame ${27 + i}", b.sameAs(r.getFrameAtIndex(27 + i, params)))
      }
    } finally {
      r.release()
      out.delete()
    }
  }

  @Test
  @SdkSuppress(minSdkVersion = 28)
  fun aShortReadFailsAtTheFirstMissingPresentationIndex() {
    // apksim reports an index. A device can return a shorter list instead.
    assumeTrue(Build.FINGERPRINT == "robolectric")
    val f = file("h264-high-bframes.mp4")
    val samples = read(f).first().samples
    val bytes = f.readBytes()
    val start = bytes.toString(Charsets.ISO_8859_1).indexOf("mdat") + 4
    // Decode sample 5 is presented at 8, but the first picture that needs us to read past it is 5.
    val cut = start + samples.take(5).sumOf { it.bytes.size }
    val r = MediaMetadataRetriever()
    try {
      r.setDataSource(f.path)
      java.io.RandomAccessFile(f, "rw").use { it.setLength(cut.toLong()) }
      val error = assertThrows(IllegalStateException::class.java) { r.getFramesAtIndex(2, 8) }
      assertEquals("No frame at index 5", error.message)
      assertEquals(3, r.getFramesAtIndex(2, 3).size)
    } finally {
      r.release()
    }
  }

  @Test
  @SdkSuppress(minSdkVersion = 28)
  fun aMediaDataSourceCanFailOnARepeatedRead() {
    assumeTrue(Build.FINGERPRINT == "robolectric")
    val bytes = file("h264-baseline.mp4").readBytes()
    var firstRead = -1L
    var armed = false
    val r = MediaMetadataRetriever()
    try {
      r.setDataSource(object : MediaDataSource() {
        override fun getSize() = bytes.size.toLong()
        override fun close() {}
        override fun readAt(position: Long, buffer: ByteArray, offset: Int, size: Int): Int {
          if (armed) {
            if (position == firstRead) throw java.io.IOException("read twice")
            if (firstRead < 0) firstRead = position
          }
          if (position >= bytes.size) return -1
          val n = minOf(size, bytes.size - position.toInt())
          bytes.copyInto(buffer, offset, position.toInt(), position.toInt() + n)
          return n
        }
      })
      armed = true
      val error = assertThrows(IllegalStateException::class.java) { r.getFramesAtIndex(1, 3) }
      assertEquals("No frame at index 2", error.message)
    } finally {
      r.release()
    }
  }

  @Test
  fun aRetrieverReadsAMoviesFactsAndAPicture() {
    val r = MediaMetadataRetriever()
    r.setDataSource(file("h264-baseline.mp4").path)
    val width = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)!!.toInt()
    val height = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)!!.toInt()
    assertEquals("yes", r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_VIDEO))
    assertEquals("video/mp4", r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_MIMETYPE))
    assertTrue(r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)!!.toLong() > 0)
    val frame = r.getFrameAtTime(0)
    assertNotNull(frame)
    assertEquals(width to height, frame!!.width to frame.height)
    // The clip's first picture: black above with white at its right, grey below.
    fun level(x: Int, y: Int) = android.graphics.Color.red(frame.getPixel(x * width / 100, y * height / 100))
    assertTrue("${level(10, 25)}, ${level(95, 25)}, ${level(50, 75)}", level(10, 25) < 20 && level(95, 25) > 235 && level(50, 75) in 115..145)
    r.release()
  }
}

/** MP4 files of a few hundred bytes that claim more than they hold. */
internal object BrokenMp4 {
  private fun i32(vararg v: Int): ByteArray = ByteBuffer.allocate(4 * v.size).apply { v.forEach { putInt(it) } }.array()

  private fun box(type: String, vararg parts: ByteArray): ByteArray {
    val body = parts.fold(ByteArray(0)) { a, b -> a + b }
    return i32(8 + body.size) + type.toByteArray() + body
  }

  private val ftyp = box("ftyp", "isom".toByteArray(), i32(0))

  private fun tkhd() = box("tkhd", i32(0, 0, 0, 1), ByteArray(68))

  /** A movie with one empty track, and a fragment whose run has [count] samples and no size or time for any. */
  fun fragment(count: Int): ByteArray = ftyp + box("moov", box("trak", tkhd())) +
    box("moof", box("traf", box("tfhd", i32(0, 1)), box("trun", i32(0, count))))

  private fun movie(handler: String, entry: ByteArray, vararg tables: ByteArray) = ftyp + box("moov", box("trak", tkhd(), box("mdia",
    box("mdhd", i32(0, 0, 0, 1000, 1000, 0)), box("hdlr", i32(0, 0), handler.toByteArray(), ByteArray(13)),
    box("minf", box("stbl", box("stsd", i32(0, 1), entry), *tables)))))

  /** One chunk with [count] samples, all of [sampleSize] bytes. */
  fun table(sampleSize: Int, count: Int): ByteArray = movie("vide", box("avc1", ByteArray(78)), box("stts", i32(0, 1, count, 1)),
    box("stsc", i32(0, 1, 1, count, 1)), box("stsz", i32(0, sampleSize, count)), box("stco", i32(0, 1, 0)))

  /** A sound track whose AudioSpecificConfig has [length] for its length. */
  fun configuration(vararg length: Int): ByteArray = movie("soun",
    box("mp4a", ByteArray(28), box("esds", i32(0), byteArrayOf(5) + ByteArray(length.size) { length[it].toByte() } + ByteArray(4))))
}
