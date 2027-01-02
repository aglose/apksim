package dev.apksim.composeapp

import android.media.*
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.io.FileOutputStream
import java.net.ServerSocket
import java.nio.ByteBuffer
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

@Suppress("DEPRECATION")
@RunWith(AndroidJUnit4::class)
class MediaCaptureTest {
  private val context = InstrumentationRegistry.getInstrumentation().targetContext

  @Test fun microphoneWritesTimedAacToAnMp4() {
    val file = File(context.cacheDir, "sound.m4a")
    val recorder = MediaRecorder()
    try {
      recorder.setAudioSource(MediaRecorder.AudioSource.MIC)
      recorder.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
      recorder.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
      recorder.setAudioSamplingRate(44100)
      recorder.setAudioChannels(2)
      FileOutputStream(file).use {
        recorder.setOutputFile(it.fd)
        recorder.prepare()
      }
      recorder.start()
      android.os.SystemClock.sleep(120)
      recorder.pause()
      android.os.SystemClock.sleep(100)
      recorder.resume()
      android.os.SystemClock.sleep(80)
      recorder.stop()
    } finally {
      recorder.release()
    }
    val e = MediaExtractor()
    try {
      e.setDataSource(file.path)
      assertEquals(1, e.trackCount)
      val f = e.getTrackFormat(0)
      assertEquals("audio/mp4a-latm", f.getString(MediaFormat.KEY_MIME))
      assertEquals(44100, f.getInteger(MediaFormat.KEY_SAMPLE_RATE))
      assertEquals(2, f.getInteger(MediaFormat.KEY_CHANNEL_COUNT))
      assertTrue(f.getLong(MediaFormat.KEY_DURATION).toString(), f.getLong(MediaFormat.KEY_DURATION) >= 175000)
      e.selectTrack(0)
      assertTrue(e.sampleSize > 0 && e.advance())
    } finally { e.release() }
  }

  @Test fun surfaceFramesMakeADecodableMovie() {
    val file = File(context.cacheDir, "surface.mp4")
    val recorder = MediaRecorder()
    try {
      recorder.setVideoSource(MediaRecorder.VideoSource.SURFACE)
      recorder.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
      recorder.setVideoEncoder(MediaRecorder.VideoEncoder.H264)
      recorder.setVideoSize(320, 240)
      recorder.setVideoFrameRate(30)
      recorder.setOutputFile(file)
      recorder.prepare()
      val surface = recorder.surface
      recorder.start()
      repeat(4) {
        val c = surface.lockCanvas(null)
        c.drawColor(android.graphics.Color.RED)
        surface.unlockCanvasAndPost(c)
        android.os.SystemClock.sleep(40)
      }
      recorder.stop()
    } finally { recorder.release() }
    val r = MediaMetadataRetriever()
    try {
      r.setDataSource(file.path)
      assertEquals("320", r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH))
      val picture = checkNotNull(r.getFrameAtTime(0))
      assertTrue(android.graphics.Color.red(picture.getPixel(120, 80)) > 180)
      picture.recycle()
    } finally { r.release() }
  }

  @Test fun httpHeadersAndMovieBytesReachAllThreeReaders() {
    val bytes = context.assets.open("media/h264-high-bframes.mp4").use { it.readBytes() }
    ServerSocket(0, 3, java.net.InetAddress.getLoopbackAddress()).use { server ->
      val worker = thread(isDaemon = true) {
        try {
          repeat(3) {
            server.accept().use { client ->
              val lines = client.getInputStream().bufferedReader()
              val headers = generateSequence { lines.readLine() }.takeWhile { it.isNotEmpty() }.toList()
              if ("X-Movie: clip" in headers) client.getOutputStream().apply {
                write("HTTP/1.1 200 OK\r\nContent-Type: video/mp4\r\nContent-Length: ${bytes.size}\r\nConnection: close\r\n\r\n".toByteArray())
                write(bytes)
              }
            }
          }
        } catch (_: java.net.SocketException) { /* server closed after a failed assertion */ }
      }
      val url = "http://localhost:${server.localPort}/clip"
      val headers = mapOf("X-Movie" to "clip")
      val e = MediaExtractor()
      try {
        e.setDataSource(url, headers)
        assertEquals("video/avc", e.getTrackFormat(0).getString(MediaFormat.KEY_MIME))
        e.selectTrack(0)
        assertTrue(e.sampleSize > 0)
      } finally { e.release() }
      val r = MediaMetadataRetriever()
      val width = try {
        r.setDataSource(url, headers)
        checkNotNull(r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)).toInt()
      } finally { r.release() }
      val player = MediaPlayer()
      try {
        player.setDataSource(context, android.net.Uri.parse(url), headers)
        player.prepare()
        assertEquals(width, player.videoWidth)
        assertTrue(player.duration > 0)
      } finally { player.release() }
      worker.join(2000)
      assertFalse(worker.isAlive)
    }
  }

  @Test fun prepareAsyncWaitsForTheServerOffTheCallingThread() {
    val bytes = context.assets.open("media/h264-high-bframes.mp4").use { it.readBytes() }
    ServerSocket(0, 1, java.net.InetAddress.getLoopbackAddress()).use { server ->
      val returned = CountDownLatch(1)
      val prepared = CountDownLatch(1)
      val worker = thread(isDaemon = true) {
        server.accept().use { client ->
          val lines = client.getInputStream().bufferedReader()
          while (!lines.readLine().isNullOrEmpty()) { }
          if (returned.await(3, TimeUnit.SECONDS)) client.getOutputStream().apply {
            write("HTTP/1.1 200 OK\r\nContent-Length: ${bytes.size}\r\nConnection: close\r\n\r\n".toByteArray())
            write(bytes)
          }
        }
      }
      val player = MediaPlayer()
      try {
        player.setOnPreparedListener { prepared.countDown() }
        player.setDataSource("http://localhost:${server.localPort}/movie")
        player.prepareAsync()
        returned.countDown()
        assertTrue(prepared.await(5, TimeUnit.SECONDS))
        assertTrue(player.videoWidth > 0)
        player.reset()
        assertEquals(0, player.videoWidth)
      } finally { player.release() }
      worker.join(2000)
      assertFalse(worker.isAlive)
    }
  }

  @Test fun failedHttpDownloadReportsAnErrorDuringPreparation() {
    ServerSocket(0, 1, java.net.InetAddress.getLoopbackAddress()).use { server ->
      val worker = thread(isDaemon = true) {
        server.accept().use { client ->
          val lines = client.getInputStream().bufferedReader()
          while (!lines.readLine().isNullOrEmpty()) { }
          client.getOutputStream().write("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n".toByteArray())
        }
      }
      val player = MediaPlayer()
      try {
        player.setDataSource("http://localhost:${server.localPort}/missing")
        assertThrows(java.io.IOException::class.java) { player.prepare() }
      } finally { player.release() }
      worker.join(2000)
    }
  }

  @Test fun syncReturnsAudioAndAnchorsTimeAtItsPresentationTimestamp() {
    syncAudio(false)
    syncAudio(true)
  }

  /**
   * MediaSync starts its audio thread, then takes mAudioLock and waits for that thread's notify with no condition: a
   * thread that gets the lock first leaves the caller waiting for ever. apksim takes the lock before the start, so
   * while this test holds it there must be no audio thread yet. (Android's own code has the race.)
   */
  @Test fun theAudioThreadCannotNotifyBeforeItsCallerWaits() {
    assumeTrue("apksim's MediaSync", Build.FINGERPRINT == "robolectric")
    val track = audioTrack()
    val sync = MediaSync()
    try {
      val lock = MediaSync::class.java.getDeclaredField("mAudioLock").run { isAccessible = true; get(sync)!! }
      fun audioThreads() = Thread.getAllStackTraces().keys.filter { it.javaClass.name.startsWith("android.media.MediaSync") }
      val before = audioThreads()
      val caller = thread(start = false, isDaemon = true) { sync.setAudioTrack(track) }
      synchronized(lock) {
        caller.start()
        val end = System.nanoTime() + TimeUnit.SECONDS.toNanos(10)
        fun atTheLock() = caller.state == Thread.State.BLOCKED &&
          caller.stackTrace.firstOrNull()?.methodName.orEmpty().contains("createAudioThread")
        while (!atTheLock()) {
          assertTrue("never reached the lock: ${caller.state} ${caller.stackTrace.take(5)}", System.nanoTime() < end)
          Thread.sleep(1)
        }
        assertEquals("started before its caller held the lock", emptyList<Thread>(), audioThreads() - before)
      }
      caller.join(10000)
      assertFalse("setAudioTrack never returned", caller.isAlive)
      assertEquals(1, (audioThreads() - before).size)
    } finally {
      sync.release()
      track.release()
    }
  }

  private fun audioTrack() = AudioTrack.Builder().setAudioFormat(AudioFormat.Builder().setSampleRate(48000)
    .setEncoding(AudioFormat.ENCODING_PCM_16BIT).setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build())
    .setBufferSizeInBytes(8192).build()

  private fun syncAudio(speedFirst: Boolean) {
    val track = audioTrack()
    val sync = MediaSync()
    try {
      val consumed = CountDownLatch(1)
      sync.setCallback(object : MediaSync.Callback() {
        override fun onAudioBufferConsumed(s: MediaSync, b: ByteBuffer, id: Int) {
          if (id == 42 && !b.hasRemaining()) consumed.countDown()
        }
      }, Handler(Looper.getMainLooper()))
      sync.setAudioTrack(track)
      if (speedFirst) sync.playbackParams = PlaybackParams().setSpeed(1f)
      sync.queueAudio(ByteBuffer.allocateDirect(2048), 42, 2000000)
      if (!speedFirst) {
        assertNull(sync.timestamp)
        sync.playbackParams = PlaybackParams().setSpeed(1f)
      }
      assertTrue(consumed.await(3, TimeUnit.SECONDS))
      assertEquals(AudioTrack.PLAYSTATE_PLAYING, track.playState)
      assertTrue(checkNotNull(sync.timestamp).anchorMediaTimeUs >= 2000000)
      sync.playbackParams = PlaybackParams().setSpeed(0f)
      assertEquals(0f, sync.playbackParams.speed, 0f)
      sync.flush()
      assertNull(sync.timestamp)
    } finally { sync.release(); track.release() }
  }
}
