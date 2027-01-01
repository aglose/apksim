package dev.apksim.composeapp

import android.content.res.Configuration
import android.os.Build
import android.view.View
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Exercises libandroid's <android/configuration.h> (AConfiguration_*) via libaconfigfixture.so:
 * allocation/copy/delete, getter/setter round-trips, diff/match/isBetterThan, and populating
 * real configuration fields from an AssetManager (on both the test thread and a native pthread).
 */
@RunWith(AndroidJUnit4::class)
class NativeConfigurationTest {
  private fun Configuration.applyGrammaticalGender(gender: Int) {
    Configuration::class.java
      .getMethod("setGrammaticalGender", Int::class.javaPrimitiveType)
      .invoke(this, gender)
  }

  private fun unpackTwoChar(packed: Int): String {
    val c0 = packed and 0xff
    val c1 = (packed ushr 8) and 0xff
    if (c0 == 0 && c1 == 0) return ""
    return String(charArrayOf(c0.toChar(), c1.toChar()))
  }

  @Test fun getterSetterCopyAndDeleteRoundTrip() {
    assertEquals("ok", AconfigFixture.checkRoundTrip())
  }

  @Test fun diffReportsExactBitmaskForEveryField() {
    assertEquals("ok", AconfigFixture.checkDiff())
  }

  @Test fun matchAndIsBetterThanFollowAndroidPrecedence() {
    assertEquals("ok", AconfigFixture.checkMatchAndIsBetterThan())
  }

  @Test fun fromAssetManagerMatchesJavaResourcesConfiguration() {
    val context = InstrumentationRegistry.getInstrumentation().targetContext
    val cfg = context.resources.configuration
    val snap = AconfigFixture.snapshotFromAssetManager(context.assets, onNativeThread = false)
    assertEquals(23, snap.size)
    assertEquals("sentinel bytes untouched", 1, snap[22])

    assertEquals("mcc", cfg.mcc, snap[0])
    assertEquals("mnc", cfg.mnc, snap[1])
    val locale = cfg.locales[0]
    assertEquals("language", locale.language.take(2), unpackTwoChar(snap[2]))
    assertEquals("country", locale.country.take(2), unpackTwoChar(snap[3]))
    assertEquals("orientation", cfg.orientation, snap[4])
    assertEquals("touchscreen", cfg.touchscreen, snap[5])
    assertEquals("density", cfg.densityDpi, snap[6])
    assertEquals("keyboard", cfg.keyboard, snap[7])
    assertEquals("navigation", cfg.navigation, snap[8])
    assertEquals("sdkVersion", Build.VERSION.SDK_INT, snap[11])
    assertEquals("screenSize", cfg.screenLayout and Configuration.SCREENLAYOUT_SIZE_MASK, snap[12])
    assertEquals(
      "screenLong",
      (cfg.screenLayout and Configuration.SCREENLAYOUT_LONG_MASK) ushr 4,
      snap[13],
    )
    assertEquals(
      "screenRound",
      (cfg.screenLayout and Configuration.SCREENLAYOUT_ROUND_MASK) ushr 8,
      snap[14],
    )
    assertEquals("uiModeType", cfg.uiMode and Configuration.UI_MODE_TYPE_MASK, snap[15])
    assertEquals(
      "uiModeNight",
      (cfg.uiMode and Configuration.UI_MODE_NIGHT_MASK) ushr 4,
      snap[16],
    )
    assertEquals("screenWidthDp", cfg.screenWidthDp, snap[17])
    assertEquals("screenHeightDp", cfg.screenHeightDp, snap[18])
    assertEquals("smallestScreenWidthDp", cfg.smallestScreenWidthDp, snap[19])
    val expectedLayoutDir = if (cfg.layoutDirection == View.LAYOUT_DIRECTION_RTL) 2 else 1
    assertEquals("layoutDirection", expectedLayoutDir, snap[20])

    // Same snapshot must be readable from a native thread the JVM did not create.
    val threadSnap = AconfigFixture.snapshotFromAssetManager(context.assets, onNativeThread = true)
    assertEquals(snap.toList(), threadSnap.toList())
  }

  @Test fun fromAssetManagerReflectsOverriddenConfigurationContext() {
    val base = InstrumentationRegistry.getInstrumentation().targetContext
    val overrideCfg = Configuration(base.resources.configuration).apply {
      setLocale(Locale("fr", "FR"))
      setLayoutDirection(Locale("ar", "EG"))
      densityDpi = 480
      orientation = Configuration.ORIENTATION_LANDSCAPE
      screenWidthDp = 800
      screenHeightDp = 480
      smallestScreenWidthDp = 480
      uiMode = (uiMode and Configuration.UI_MODE_NIGHT_MASK.inv()) or Configuration.UI_MODE_NIGHT_YES
      mcc = 208
      mnc = 10
      applyGrammaticalGender(Configuration.GRAMMATICAL_GENDER_FEMININE)
    }
    val overrideCtx = base.createConfigurationContext(overrideCfg)
    val snap = AconfigFixture.snapshotFromAssetManager(overrideCtx.assets, onNativeThread = false)

    assertEquals("mcc", 208, snap[0])
    assertEquals("mnc", 10, snap[1])
    assertEquals("language", "fr", unpackTwoChar(snap[2]))
    assertEquals("country", "FR", unpackTwoChar(snap[3]))
    assertEquals("orientation", Configuration.ORIENTATION_LANDSCAPE, snap[4])
    assertEquals("density", 480, snap[6])
    assertEquals("uiModeNight", 2, snap[16])  // ACONFIGURATION_UI_MODE_NIGHT_YES
    assertEquals("screenWidthDp", 800, snap[17])
    assertEquals("screenHeightDp", 480, snap[18])
    assertEquals("smallestScreenWidthDp", 480, snap[19])
    assertEquals("layoutDirection", 2, snap[20])  // ACONFIGURATION_LAYOUTDIR_RTL
    assertEquals("grammaticalGender", Configuration.GRAMMATICAL_GENDER_FEMININE, snap[21])

    val diff = AconfigFixture.diffAssetManagers(base.assets, overrideCtx.assets)
    val expectedBits = 0x0001 or  // ACONFIGURATION_MCC
      0x0002 or  // ACONFIGURATION_MNC
      0x0004 or  // ACONFIGURATION_LOCALE
      0x0080 or  // ACONFIGURATION_ORIENTATION
      0x0100 or  // ACONFIGURATION_DENSITY
      0x0200 or  // ACONFIGURATION_SCREEN_SIZE
      0x1000 or  // ACONFIGURATION_UI_MODE
      0x2000 or  // ACONFIGURATION_SMALLEST_SCREEN_SIZE
      0x4000 or  // ACONFIGURATION_LAYOUTDIR
      0x20000    // ACONFIGURATION_GRAMMATICAL_GENDER
    assertTrue(
      "diff 0x${diff.toString(16)} missing expected bits 0x${expectedBits.toString(16)}",
      (diff and expectedBits) == expectedBits,
    )

    // Grammatical gender must be tracked independently per AssetManager.
    val mascCfg = Configuration(overrideCfg).apply {
      applyGrammaticalGender(Configuration.GRAMMATICAL_GENDER_MASCULINE)
    }
    val mascCtx = base.createConfigurationContext(mascCfg)
    val mascSnap = AconfigFixture.snapshotFromAssetManager(mascCtx.assets, onNativeThread = false)
    val baseSnap = AconfigFixture.snapshotFromAssetManager(base.assets, onNativeThread = false)
    assertEquals("masculine gender", Configuration.GRAMMATICAL_GENDER_MASCULINE, mascSnap[21])
    assertEquals("base gender remains unspecified", 0, baseSnap[21])
    assertEquals(
      "gender-only diff",
      0x20000,
      AconfigFixture.diffAssetManagers(overrideCtx.assets, mascCtx.assets),
    )
  }

  @Test fun fromAssetManagerPreservesLocaleScriptVariantAndNumberingSystem() {
    val base = InstrumentationRegistry.getInstrumentation().targetContext

    fun contextWithLocale(tag: String) = base.createConfigurationContext(
      Configuration(base.resources.configuration).apply {
        setLocale(Locale.forLanguageTag(tag))
      },
    )

    val srLatn = contextWithLocale("sr-Latn-RS")
    val srCyrl = contextWithLocale("sr-Cyrl-RS")
    val latnSnap = AconfigFixture.snapshotFromAssetManager(srLatn.assets, onNativeThread = false)
    val cyrlSnap = AconfigFixture.snapshotFromAssetManager(srCyrl.assets, onNativeThread = false)
    assertEquals("sr", unpackTwoChar(latnSnap[2]))
    assertEquals("RS", unpackTwoChar(latnSnap[3]))
    assertEquals("sr", unpackTwoChar(cyrlSnap[2]))
    assertEquals("RS", unpackTwoChar(cyrlSnap[3]))
    assertEquals(
      "script-only change must report ACONFIGURATION_LOCALE",
      0x0004,
      AconfigFixture.diffAssetManagers(srLatn.assets, srCyrl.assets),
    )
    assertEquals("different scripts must not match", 0, AconfigFixture.matchAssetManagers(srLatn.assets, srCyrl.assets))
    assertEquals("identical script must match", 1, AconfigFixture.matchAssetManagers(srLatn.assets, srLatn.assets))

    val enUs = contextWithLocale("en-US")
    val enUsPosix = contextWithLocale("en-US-posix")
    assertEquals(
      "variant-only change must report ACONFIGURATION_LOCALE",
      0x0004,
      AconfigFixture.diffAssetManagers(enUs.assets, enUsPosix.assets),
    )
    assertEquals(
      "variant match beats no-variant for variant request (base > test)",
      1,
      AconfigFixture.isBetterAssetManagers(enUsPosix.assets, enUs.assets, enUsPosix.assets),
    )
    assertEquals(
      "no-variant does not beat variant match for variant request",
      0,
      AconfigFixture.isBetterAssetManagers(enUs.assets, enUsPosix.assets, enUsPosix.assets),
    )
    assertEquals(
      "variant config is more specific when req == NULL (base > test)",
      1,
      AconfigFixture.isBetterAssetManagers(enUsPosix.assets, enUs.assets, null),
    )
    assertEquals(
      "no-variant config is not more specific when req == NULL",
      0,
      AconfigFixture.isBetterAssetManagers(enUs.assets, enUsPosix.assets, null),
    )

    val arEg = contextWithLocale("ar-EG")
    val arEgLatn = contextWithLocale("ar-EG-u-nu-latn")
    assertEquals(
      "numbering-system-only change must report ACONFIGURATION_LOCALE",
      0x0004,
      AconfigFixture.diffAssetManagers(arEg.assets, arEgLatn.assets),
    )
  }

  @Test fun colorModePrecedenceDiffersBetweenRequestedAndNull() {
    fun assetManagerWithColorMode(mode: Int): android.content.res.AssetManager {
      val am = android.content.res.AssetManager::class.java.getDeclaredConstructor().newInstance()
      @Suppress("DEPRECATION")
      android.content.res.Resources(
        am,
        android.util.DisplayMetrics(),
        Configuration().apply { colorMode = mode },
      )
      return am
    }

    val hdrOnly = assetManagerWithColorMode(Configuration.COLOR_MODE_HDR_YES)
    val wcgOnly = assetManagerWithColorMode(Configuration.COLOR_MODE_WIDE_COLOR_GAMUT_YES)
    val bothReq = assetManagerWithColorMode(
      Configuration.COLOR_MODE_HDR_YES or Configuration.COLOR_MODE_WIDE_COLOR_GAMUT_YES,
    )

    assertEquals(
      "hdr-only and wcg-only differ only in colorMode",
      0x10000,
      AconfigFixture.diffAssetManagers(hdrOnly, wcgOnly),
    )
    assertEquals(
      "with req == NULL, AOSP checks HDR before wide color gamut",
      1,
      AconfigFixture.isBetterAssetManagers(hdrOnly, wcgOnly, null),
    )
    assertEquals(
      "with req == NULL, wide color gamut does not beat HDR",
      0,
      AconfigFixture.isBetterAssetManagers(wcgOnly, hdrOnly, null),
    )
    assertEquals(
      "with req != NULL, AOSP checks wide color gamut before HDR",
      1,
      AconfigFixture.isBetterAssetManagers(wcgOnly, hdrOnly, bothReq),
    )
    assertEquals(
      "with req != NULL, HDR does not beat wide color gamut",
      0,
      AconfigFixture.isBetterAssetManagers(hdrOnly, wcgOnly, bothReq),
    )
  }
}
