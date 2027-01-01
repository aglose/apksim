package dev.apksim.composeapp

import android.app.usage.StorageStatsManager
import android.content.Context
import android.net.Uri
import android.os.Process
import android.os.storage.StorageManager
import android.provider.MediaStore
import android.speech.tts.TextToSpeech
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.security.MessageDigest
import java.security.MessageDigestSpi
import java.security.Provider
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** Small parts of the platform that real apps ask for while they start. */
@RunWith(AndroidJUnit4::class)
class PlatformAnswersTest {
  private val context: Context = InstrumentationRegistry.getInstrumentation().targetContext

  /** A digest that adds bytes up, and can be copied half way. */
  class Sum : MessageDigestSpi(), Cloneable {
    private var sum = 0

    override fun engineUpdate(input: Byte) {
      sum += input
    }

    override fun engineUpdate(input: ByteArray, offset: Int, len: Int) {
      for (i in offset until offset + len) sum += input[i]
    }

    override fun engineDigest() = byteArrayOf(sum.toByte()).also { sum = 0 }

    override fun engineReset() {
      sum = 0
    }

    override fun clone(): Any = super<MessageDigestSpi>.clone()
  }

  class Sums : Provider("Sums", 1.0, "a test's own") {
    init {
      put("MessageDigest.SUM", Sum::class.java.name)
    }
  }

  @Test
  fun aDigestOfTheAppsOwnIsCopiedHalfWay() {
    val digest = MessageDigest.getInstance("SUM", Sums())
    digest.update(byteArrayOf(1, 2))
    val copy = digest.clone() as MessageDigest
    copy.update(4)
    assertEquals(7, copy.digest()[0].toInt())
    assertEquals(3, digest.digest()[0].toInt())
  }

  @Test
  fun theDiskSaysItsSize() {
    val stats = context.getSystemService(StorageStatsManager::class.java)
    assertTrue(stats.getTotalBytes(StorageManager.UUID_DEFAULT) >= stats.getFreeBytes(StorageManager.UUID_DEFAULT))
    val own = stats.queryStatsForPackage(StorageManager.UUID_DEFAULT, context.packageName, Process.myUserHandle())
    assertTrue(own.appBytes > 0)
  }

  @Test
  fun speechSaysWhetherItStarted() {
    val told = CountDownLatch(1)
    lateinit var speech: TextToSpeech
    InstrumentationRegistry.getInstrumentation().runOnMainSync { speech = TextToSpeech(context) { told.countDown() } }
    assertTrue(told.await(20, TimeUnit.SECONDS))
    speech.shutdown()
  }

  @Test
  fun mediaCollectionsCanBeAskedFor() {
    @Suppress("DEPRECATION")
    val collections = listOf<Uri>(
      MediaStore.Audio.Albums.EXTERNAL_CONTENT_URI,
      MediaStore.Audio.Artists.EXTERNAL_CONTENT_URI,
      MediaStore.Audio.Genres.EXTERNAL_CONTENT_URI,
      MediaStore.Audio.Playlists.EXTERNAL_CONTENT_URI,
      MediaStore.Images.Thumbnails.EXTERNAL_CONTENT_URI,
      MediaStore.Video.Thumbnails.EXTERNAL_CONTENT_URI,
    )
    assertEquals(listOf("albums", "artists", "genres", "playlists", "thumbnails", "thumbnails"), collections.map { it.lastPathSegment })
    for (uri in collections) context.contentResolver.query(uri, arrayOf("_id"), null, null, null)!!.use { assertEquals(listOf("_id"), it.columnNames.toList()) }
  }
}
