package dev.apksim.composeapp

import android.Manifest
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ComponentInfo
import android.content.pm.PackageManager
import android.content.pm.PackageManager.ComponentInfoFlags
import android.content.pm.PackageManager.NameNotFoundException
import android.content.pm.PackageManager.PackageInfoFlags
import android.content.pm.PackageManager.ResolveInfoFlags
import android.content.pm.ResolveInfo
import android.content.pm.VersionedPackage
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.filters.SdkSuppress
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The calls with flags of their own types (API 33) answer as the older ones with an int do. WonderPush's SDK reads the
 * resumed activity's meta-data so (issue 1767).
 */
@Suppress("DEPRECATION")
@SdkSuppress(minSdkVersion = 33)
@RunWith(AndroidJUnit4::class)
class PackageManagerFlagsTest {
  private val context = ApplicationProvider.getApplicationContext<Context>()
  private val pm = context.packageManager
  private val meta = PackageManager.GET_META_DATA
  private val none = ComponentName(context, "no.such.Component")

  private fun same(expected: ComponentInfo, actual: ComponentInfo) {
    assertEquals(expected.name, actual.name)
    assertEquals(expected.packageName, actual.packageName)
    assertEquals(expected.metaData?.keySet(), actual.metaData?.keySet())
  }

  private fun names(found: List<ResolveInfo>) = found.map { (it.activityInfo ?: it.providerInfo ?: it.serviceInfo).name }

  @Test
  fun anActivitysInfoHasItsMetaData() {
    val name = ComponentName(context, MainActivity::class.java)
    val info = pm.getActivityInfo(name, ComponentInfoFlags.of(meta.toLong()))
    same(pm.getActivityInfo(name, meta), info)
    assertTrue(info.metaData.getInt("android.app.shortcuts") != 0)
    assertNull(pm.getActivityInfo(name, ComponentInfoFlags.of(0)).metaData)
    assertThrows(NameNotFoundException::class.java) { pm.getActivityInfo(none, ComponentInfoFlags.of(0)) }
  }

  @Test
  fun providersAreFound() {
    val own = pm.getPackageInfo(context.packageName, PackageManager.GET_PROVIDERS).providers!!.first { it.exported || it.enabled }
    val name = ComponentName(own.packageName, own.name)
    val authority = own.authority.substringBefore(';')
    same(pm.getProviderInfo(name, meta), pm.getProviderInfo(name, ComponentInfoFlags.of(meta.toLong())))
    assertThrows(NameNotFoundException::class.java) { pm.getProviderInfo(none, ComponentInfoFlags.of(0)) }
    same(pm.resolveContentProvider(authority, meta)!!, pm.resolveContentProvider(authority, ComponentInfoFlags.of(meta.toLong()))!!)
    assertNull(pm.resolveContentProvider("no.such.authority", ComponentInfoFlags.of(0)))
    val uid = context.applicationInfo.uid
    val listed = pm.queryContentProviders(context.applicationInfo.processName, uid, ComponentInfoFlags.of(0)).map { it.name }
    assertTrue("$listed", own.name in listed)
    assertEquals(pm.queryContentProviders(context.applicationInfo.processName, uid, 0).map { it.name }, listed)
  }

  @Test
  fun intentsFindTheSameComponents() {
    val documents = Intent("android.content.action.DOCUMENTS_PROVIDER")
    assertEquals(names(pm.queryIntentContentProviders(documents, 0)), names(pm.queryIntentContentProviders(documents, ResolveInfoFlags.of(0))))
    val launcher = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).setPackage(context.packageName)
    val options = pm.queryIntentActivityOptions(null, null, launcher, ResolveInfoFlags.of(0))
    assertTrue(MainActivity::class.java.name in names(options))
    assertEquals(names(pm.queryIntentActivityOptions(null, null as Array<Intent>?, launcher, 0)), names(options))
    val main = ComponentName(context, MainActivity::class.java)
    val timer = ComponentName(context, TimerActivity::class.java)
    val specifics = listOf(Intent().setComponent(timer), Intent().setComponent(main))
    val found = pm.queryIntentActivityOptions(null, specifics, launcher, ResolveInfoFlags.of(0))
    assertEquals(listOf(timer.className, main.className), names(found).take(2))
    assertEquals(listOf(0, 1), found.take(2).map { it.specificIndex })
    assertTrue(found.drop(2).all { it.specificIndex == -1 && it.activityInfo.name != main.className })
    assertEquals(names(found), names(pm.queryIntentActivityOptions(null, specifics.toTypedArray(), launcher, 0)))
    assertTrue(main.className !in names(pm.queryIntentActivityOptions(main, null, launcher, ResolveInfoFlags.of(0))))
  }

  @Test
  fun packagesAreFound() {
    val own = context.packageName
    val version = pm.getPackageInfo(own, 0).longVersionCode
    assertEquals(VersionedPackage(own, version), VersionedPackage(own, version.toInt()))
    val info = pm.getPackageInfo(VersionedPackage(own, version), PackageInfoFlags.of(PackageManager.GET_ACTIVITIES.toLong()))
    assertEquals(own, info.packageName)
    assertNotNull(info.activities)
    assertEquals(own, pm.getPackageInfo(VersionedPackage(own, PackageManager.VERSION_CODE_HIGHEST), 0).packageName)
    assertThrows(NameNotFoundException::class.java) { pm.getPackageInfo(VersionedPackage("no.such.app", 1), PackageInfoFlags.of(0)) }
    assertArrayEquals(pm.getPackageGids(own, 0), pm.getPackageGids(own, PackageInfoFlags.of(0)))
    val gids = pm.getPackageGids(own, PackageInfoFlags.of(0))!!.toList()
    assertTrue("$gids", 3003 in gids && 0 !in gids) // the group of android.permission.INTERNET; 0 is root's
    assertThrows(NameNotFoundException::class.java) { pm.getPackageGids("no.such.app", PackageInfoFlags.of(0)) }
    val internet = arrayOf(Manifest.permission.INTERNET)
    val holders = pm.getPackagesHoldingPermissions(internet, PackageInfoFlags.of(0)).map { it.packageName }
    assertTrue("$holders", own in holders)
    assertEquals(pm.getPackagesHoldingPermissions(internet, 0).map { it.packageName }, holders)
  }
}
