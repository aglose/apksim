package dev.apksim.composeapp

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.rules.Timeout
import org.junit.runner.RunWith

/**
 * inotify for native code (testapks/loader-fixture/inotifyfixture.c): on the Mac native/bionic_inotify.c, on kqueue; the
 * kernel's own on a device and in the Linux image.
 */
@RunWith(AndroidJUnit4::class)
class InotifyTest {
  @get:Rule val timeout: Timeout = Timeout.seconds(60)

  private val dir = File(InstrumentationRegistry.getInstrumentation().targetContext.cacheDir, "inotify-${System.nanoTime()}")

  @After fun clean() {
    dir.deleteRecursively()
  }

  private fun check(name: String) {
    dir.mkdirs()
    assertEquals("ok", InotifyFixture.check(name, dir.path))
  }

  // Made, written, closed, moved within the folder, over a file, to another watched folder, away and in, deleted.
  @Test fun aFoldersFilesAreToldOf() = check("files")

  @Test fun watchesAreOneForEachFileAndEnd() = check("watches")

  // epoll, FIONREAD, whole events only, and the errors.
  @Test fun theDescriptorReadsAsLinuxs() = check("descriptor")

  @Test fun manyFilesAtOnce() = check("many")

  @Test fun aFileCutShorterIsModified() = check("truncated")

  // A log's rotation, and a move into a folder that has just changed.
  @Test fun quickRenamesAreToldAsTheyWere() = check("moves")

  @Test fun aFullQueueSaysThatEventsAreLost() = check("overflow")
}
