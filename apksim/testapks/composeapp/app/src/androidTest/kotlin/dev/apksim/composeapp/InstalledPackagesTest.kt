package dev.apksim.composeapp

import android.content.Context
import android.content.pm.PackageManager
import android.os.storage.StorageManager
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith

/** What a list of the installed apps reads of each (Obtainium's): the volume it is on, and no group ids unless asked for. */
@RunWith(AndroidJUnit4::class)
class InstalledPackagesTest {
  private val context = ApplicationProvider.getApplicationContext<Context>()

  @Test
  fun everyAppIsOnAVolume() {
    assertEquals(StorageManager.UUID_DEFAULT, context.applicationInfo.storageUuid)
    for (p in context.packageManager.getInstalledPackages(0)) {
      p.applicationInfo?.let { assertNotNull(p.packageName, it.storageUuid) }
    }
  }

  @Test
  fun groupIdsComeOnlyWhenAskedFor() {
    val pm = context.packageManager
    assertNull(pm.getPackageInfo(context.packageName, 0).gids)
    assertNull(pm.getPackageInfo(context.packageName, PackageManager.PackageInfoFlags.of(0)).gids)
    val listed = pm.getInstalledPackages(0) + pm.getInstalledPackages(PackageManager.PackageInfoFlags.of(0))
    for (p in listed) assertNull(p.packageName, p.gids)
    @Suppress("DEPRECATION")
    assertNotNull(pm.getPackageInfo(context.packageName, PackageManager.GET_GIDS).gids)
  }
}
