package dev.apksim.composeapp

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.time.Clock
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.ZonedDateTime
import java.util.Calendar
import java.util.Date
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/** With apksim's `--clock INSTANT,frozen -e frozenClock INSTANT`: the wall clock stays there, and `System.nanoTime` runs on. */
@RunWith(AndroidJUnit4::class)
class FrozenClockTest {
  @Test
  fun theWallClockStaysAndNanoTimeRuns() {
    val asked = InstrumentationRegistry.getArguments().getString("frozenClock")
    assumeTrue("needs --clock INSTANT,frozen -e frozenClock INSTANT", asked != null)
    val at = Instant.parse(asked)
    val zone = ZoneId.systemDefault()
    repeat(2) {
      assertEquals(at.toEpochMilli(), System.currentTimeMillis())
      assertEquals(at.toEpochMilli(), Date().time)
      assertEquals(at.toEpochMilli(), Calendar.getInstance().timeInMillis)
      assertEquals(at, Instant.now())
      assertEquals(at, Clock.systemUTC().instant())
      assertEquals(at, ZonedDateTime.now().toInstant())
      assertEquals(LocalDateTime.ofInstant(at, zone), LocalDateTime.now())
      assertEquals(at.atZone(zone).toLocalDate(), LocalDate.now())
      val before = System.nanoTime()
      Thread.sleep(40)
      assertTrue(System.nanoTime() - before >= 40_000_000)
    }
  }
}
