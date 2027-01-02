package dev.apksim.composeapp

import androidx.test.ext.junit.runners.AndroidJUnit4
import java.text.DateFormatSymbols
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

/** `c`, the day of the week standing alone, which Android's SimpleDateFormat has and the JDK's has not (java.time desugared by D8 asks for it). */
@RunWith(AndroidJUnit4::class)
class DateFormatTest {
  private val thursday = Date(0L)

  private fun SimpleDateFormat.of(date: Date) = apply { timeZone = TimeZone.getTimeZone("UTC") }.format(date)

  @Test
  fun theDayOfTheWeekStandsAlone() {
    assertEquals("Thursday", SimpleDateFormat("cccc", Locale.US).of(thursday))
    assertEquals("Thu", SimpleDateFormat("ccc", DateFormatSymbols(Locale.US)).of(thursday))
    assertEquals("Thursday", SimpleDateFormat("cccc").of(thursday))
    val changed = SimpleDateFormat("yyyy", Locale.US)
    changed.applyPattern("ccc 'cc o''clock c' d")
    assertEquals("Thu cc o'clock c 1", changed.of(thursday))
  }

  @Test
  fun aSubclassPassesItOn() {
    class Days : SimpleDateFormat("cccc", Locale.US)
    assertEquals("Thursday", Days().of(thursday))
  }
}
