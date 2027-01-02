package dev.apksim.composeapp

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.time.Clock
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime
import java.time.MonthDay
import java.time.OffsetDateTime
import java.time.OffsetTime
import java.time.Year
import java.time.YearMonth
import java.time.ZoneId
import java.time.ZonedDateTime
import java.util.Calendar
import java.util.Date
import java.util.GregorianCalendar
import java.util.Locale
import java.util.TimeZone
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
    val tokyo = TimeZone.getTimeZone("Asia/Tokyo")
    repeat(2) {
      assertEquals(at.toEpochMilli(), System.currentTimeMillis())
      assertEquals(at.toEpochMilli(), Date().time)
      for (now in listOf(Calendar.getInstance(), Calendar.getInstance(tokyo), Calendar.getInstance(Locale.FRANCE), Calendar.getInstance(tokyo, Locale.FRANCE),
        GregorianCalendar(), GregorianCalendar(tokyo), GregorianCalendar(Locale.FRANCE), GregorianCalendar(tokyo, Locale.FRANCE))) {
        assertEquals(at.toEpochMilli(), now.timeInMillis)
      }
      assertEquals(tokyo, GregorianCalendar(tokyo, Locale.FRANCE).timeZone)
      assertEquals(at, Instant.now())
      assertEquals(at, Clock.systemUTC().instant())
      assertEquals(at, ZonedDateTime.now().toInstant())
      assertEquals(LocalDateTime.ofInstant(at, zone), LocalDateTime.now())
      assertEquals(at.atZone(zone).toLocalDate(), LocalDate.now())
      assertEquals(at.atZone(zone).toLocalTime(), LocalTime.now())
      assertEquals(at, OffsetDateTime.now().toInstant())
      assertEquals(at.atZone(zone).toOffsetDateTime().toOffsetTime(), OffsetTime.now())
      assertEquals(Year.of(at.atZone(zone).year), Year.now())
      assertEquals(YearMonth.from(at.atZone(zone)), YearMonth.now())
      assertEquals(MonthDay.from(at.atZone(zone)), MonthDay.now())
      val there = at.atZone(tokyo.toZoneId())
      assertEquals(there, ZonedDateTime.now(tokyo.toZoneId()))
      assertEquals(there.toLocalDateTime(), LocalDateTime.now(tokyo.toZoneId()))
      assertEquals(there.toLocalDate(), LocalDate.now(tokyo.toZoneId()))
      assertEquals(there.toLocalTime(), LocalTime.now(tokyo.toZoneId()))
      assertEquals(there.toOffsetDateTime(), OffsetDateTime.now(tokyo.toZoneId()))
      assertEquals(there.toOffsetDateTime().toOffsetTime(), OffsetTime.now(tokyo.toZoneId()))
      assertEquals(Year.from(there), Year.now(tokyo.toZoneId()))
      assertEquals(YearMonth.from(there), YearMonth.now(tokyo.toZoneId()))
      assertEquals(MonthDay.from(there), MonthDay.now(tokyo.toZoneId()))
      val before = System.nanoTime()
      Thread.sleep(40)
      assertTrue(System.nanoTime() - before >= 40_000_000)
    }
  }
}
