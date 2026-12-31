package dev.apksim.composeapp

import android.icu.text.TimeZoneNames
import android.icu.text.TimeZoneNames.NameType
import android.icu.util.ULocale
import android.os.Build
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.util.Locale
import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * libcore.icu.TimeZoneNames.getZoneStrings, hidden API that older code reads by reflection for a table of zone names: one
 * row per zone id, in the ids' order, of id, long and short standard name, long and short daylight saving name. The names
 * come from a native method that was not there (UnsatisfiedLinkError, issue 1096).
 */
@RunWith(AndroidJUnit4::class)
class ZoneStringsTest {
  @Before fun onApksim() = assumeTrue("hidden API",
    Build.FINGERPRINT == "robolectric" || Build.FINGERPRINT.startsWith("apksim/standalone/"))

  private val names = Class.forName("libcore.icu.TimeZoneNames")

  @Suppress("UNCHECKED_CAST")
  private fun zoneStrings(locale: Locale?) =
    names.getMethod("getZoneStrings", Locale::class.java).invoke(null, locale) as Array<Array<String?>>

  private fun row(tag: String, id: String) = zoneStrings(Locale.forLanguageTag(tag)).single { it[0] == id }.toList()

  private fun offset(millis: Int): String {
    val minutes = Math.abs(millis) / 60000
    return "GMT%s%02d:%02d".format(Locale.ROOT, if (millis < 0) "-" else "+", minutes / 60, minutes % 60)
  }

  @Test
  fun aRowPerZoneInTheIdsOrder() {
    val rows = zoneStrings(Locale.US)
    assertEquals(TimeZone.getAvailableIDs().sorted(), rows.map { it[0] })
    assertTrue(rows.all { it.size == 5 && it.none { name -> name.isNullOrEmpty() } })
    assertSame("cached", rows, zoneStrings(Locale.US))
    assertSame("null is the default locale", zoneStrings(Locale.getDefault()), zoneStrings(null))
  }

  @Test
  fun namesMatchIcu() {
    val types = listOf(NameType.LONG_STANDARD, NameType.SHORT_STANDARD, NameType.LONG_DAYLIGHT, NameType.SHORT_DAYLIGHT)
    for (tag in listOf("en-US", "en-GB", "fr-FR", "de-DE", "ja-JP", "zh-Hant-TW", "ar-EG", "he-IL", "hi-IN", "pt-BR", "sr-Latn-RS", "und")) {
      val icu = TimeZoneNames.getInstance(ULocale.forLanguageTag(tag))
      val now = System.currentTimeMillis()
      for (row in zoneStrings(Locale.forLanguageTag(tag))) {
        val id = row[0]!!
        val zone = TimeZone.getTimeZone(id)
        val known = android.icu.util.TimeZone.getCanonicalID(id) ?: id
        types.forEachIndexed { i, type ->
          // Without a name, or with one that is only an offset, the offset as libcore writes it.
          val name = icu.getDisplayName(known, type, now)?.takeUnless { it.startsWith("GMT") }
          val saving = if (i < 2) 0 else zone.dstSavings
          assertEquals("$tag $id $type", name ?: offset(zone.rawOffset + saving), row[i + 1])
        }
      }
    }
  }

  @Test
  fun namesAreCldrs() {
    assertEquals(listOf("America/New_York", "Eastern Standard Time", "EST", "Eastern Daylight Time", "EDT"), row("en-US", "America/New_York"))
    // A link has the names of the zone it stands for.
    assertEquals(listOf("US/Pacific", "Pacific Standard Time", "PST", "Pacific Daylight Time", "PDT"), row("en-US", "US/Pacific"))
    assertEquals(listOf("Asia/Kolkata", "India Standard Time", "GMT+05:30", "GMT+05:30", "GMT+05:30"), row("en-US", "Asia/Kolkata"))
    assertEquals(listOf("Etc/UTC", "Coordinated Universal Time", "UTC"), row("en-US", "Etc/UTC").take(3))
    assertEquals("heure normale d\u2019Europe centrale", row("fr-FR", "Europe/Paris")[1])
    assertEquals("Mitteleurop\u00e4ische Sommerzeit", row("de-DE", "Europe/Berlin")[3])
    assertEquals("\u65e5\u672c\u6a19\u6e96\u6642", row("ja-JP", "Asia/Tokyo")[1])
  }

  /** getDisplayName finds an id by binary search, so it needs the rows sorted. */
  @Test
  fun everyIdIsFoundInTheTable() {
    val find = names.getMethod("getDisplayName", Array<Array<String>>::class.java, String::class.java,
      Boolean::class.javaPrimitiveType, Int::class.javaPrimitiveType)
    val rows = zoneStrings(Locale.US)
    for (row in rows) {
      assertEquals(row[1], find.invoke(null, rows, row[0], false, TimeZone.LONG))
      assertEquals(row[4], find.invoke(null, rows, row[0], true, TimeZone.SHORT))
    }
  }
}
