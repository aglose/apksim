package dev.apksim.composeapp

import android.text.format.Time
import org.junit.Assert.assertEquals
import org.junit.Test

@Suppress("DEPRECATION")
class LegacyTimeTest {
  @Test fun wallTimeUsesTheZoneAtTheInstant() {
    val time = Time("America/New_York")
    time.set(1710053999000L)
    assertEquals(1, time.hour)
    assertEquals(0, time.isDst)
    time.set(1710054000000L)
    assertEquals(3, time.hour)
    assertEquals(1, time.isDst)
    assertEquals(1710054000000L, time.toMillis(false))
    time.switchTimezone("Asia/Kathmandu")
    assertEquals(12, time.hour)
    assertEquals(45, time.minute)
    assertEquals(20700L, time.gmtoff)
    assertEquals(1710054000000L, time.toMillis(false))
  }

  @Test fun unknownZoneFallsBackToGmt() {
    val time = Time("Invalid/Zone")
    time.set(0L)
    assertEquals(0L, time.gmtoff)
    assertEquals(1970, time.year)
    assertEquals(0, time.hour)
  }
}
