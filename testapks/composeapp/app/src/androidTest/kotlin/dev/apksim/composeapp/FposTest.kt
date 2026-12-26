package dev.apksim.composeapp

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

/**
 * fgetpos, fsetpos, fgetpos64 and fsetpos64 (testapks/loader-fixture/fposfixture.c; native/bionic_libc.c): verifies
 * 8-byte Android fpos_t layout without overflowing adjacent memory, seek/read/write round-trips, EOF and ungetc
 * reset, EINVAL on negative offsets and ESPIPE on pipes.
 */
@RunWith(AndroidJUnit4::class)
class FposTest {
  private val dir = File(InstrumentationRegistry.getInstrumentation().targetContext.cacheDir, "fpos-${System.nanoTime()}")

  @After fun clean() {
    dir.deleteRecursively()
  }

  @Test fun fgetposAndFsetposMatchBionicLayoutAndSemantics() {
    dir.mkdirs()
    assertEquals("ok", FposFixture.check(dir.path))
  }
}
