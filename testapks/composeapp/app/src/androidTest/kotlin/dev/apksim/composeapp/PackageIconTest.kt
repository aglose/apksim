package dev.apksim.composeapp

import android.content.ComponentName
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.Drawable
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** PackageManager.getApplicationIcon: an app that shows its icon, or lists the installed ones, gets a drawable. */
@RunWith(AndroidJUnit4::class)
class PackageIconTest {
  private val context = InstrumentationRegistry.getInstrumentation().targetContext
  private val packages: PackageManager = context.packageManager

  @Test fun theAppsIconIsItsManifests() {
    val want = pixels(context.getDrawable(context.applicationInfo.icon)!!)
    assertTrue("by name", want.sameAs(pixels(packages.getApplicationIcon(context.packageName))))
    assertTrue("by its ApplicationInfo", want.sameAs(pixels(packages.getApplicationIcon(context.applicationInfo))))
  }

  @Test fun everyInstalledPackageHasOne() {
    for (p in packages.getInstalledPackages(0)) assertNotNull(p.packageName, packages.getApplicationIcon(p.packageName))
  }

  @Test fun aPackageThatIsNotInstalledHasNone() {
    assertThrows(PackageManager.NameNotFoundException::class.java) { packages.getApplicationIcon("no.such.app") }
  }

  /** An app that switches its icon asks for aliases that a build of its own (a test APK) may not declare. */
  @Test fun aComponentTheManifestLacksHasTheDefaultState() {
    val none = ComponentName(context, "no.such.Alias")
    assertEquals(PackageManager.COMPONENT_ENABLED_STATE_DEFAULT, packages.getComponentEnabledSetting(none))
    assertThrows(IllegalArgumentException::class.java) {
      packages.setComponentEnabledSetting(none, PackageManager.COMPONENT_ENABLED_STATE_ENABLED, PackageManager.DONT_KILL_APP)
    }
  }

  private fun pixels(icon: Drawable): Bitmap {
    val b = Bitmap.createBitmap(96, 96, Bitmap.Config.ARGB_8888)
    icon.setBounds(0, 0, 96, 96)
    icon.draw(Canvas(b))
    return b
  }
}
