package dev.apksim.composeapp

import android.content.Context
import android.content.pm.PackageManager
import android.content.pm.PackageManager.PackageInfoFlags
import android.content.pm.SharedLibraryInfo
import android.content.pm.VersionedPackage
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.filters.SdkSuppress
import java.lang.reflect.InvocationTargetException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** The system's shared libraries, which an app asks for with `<uses-library>` (issue 1782). */
@Suppress("DEPRECATION")
@SdkSuppress(minSdkVersion = 33)
@RunWith(AndroidJUnit4::class)
class SharedLibrariesTest {
  private val context = ApplicationProvider.getApplicationContext<Context>()
  private val pm = context.packageManager

  private fun library(name: String) = pm.getSharedLibraries(0).single { it.name == name }

  @Test
  fun theSystemsAreListed() {
    val names = pm.getSharedLibraries(PackageInfoFlags.of(0)).map { it.name }
    val phone = listOf("android.test.base", "android.test.mock", "android.test.runner", "org.apache.http.legacy", "javax.obex",
      "android.net.ipsec.ike", "androidx.window.extensions", "androidx.window.sidecar")
    assertTrue("$names", names.containsAll(phone))
    assertEquals(names, pm.getSharedLibraries(0).map { it.name })
    assertEquals(names, pm.systemSharedLibraryNames!!.toList())
    assertEquals(names.size, names.toSet().size)
  }

  @Test
  fun aBuiltInOneIsTheSystems() {
    val library = library("org.apache.http.legacy")
    assertEquals(SharedLibraryInfo.TYPE_BUILTIN, library.type)
    assertEquals(SharedLibraryInfo.VERSION_UNDEFINED, library.version)
    assertEquals(-1L, library.longVersion)
    assertEquals(VersionedPackage("android", 0), library.declaringPackage)
    assertTrue("$library", library.toString().startsWith("SharedLibraryInfo{name:org.apache.http.legacy, type:builtin, version:-1"))
  }

  @Test
  fun theAppDependsOnWhatItsManifestNames() {
    val own = VersionedPackage(context.packageName, pm.getPackageInfo(context.packageName, 0).longVersionCode)
    // androidx.window's manifest asks for these two, if the device has them.
    for (name in listOf("androidx.window.extensions", "androidx.window.sidecar")) {
      assertTrue(name, own in library(name).dependentPackages)
    }
    // What was once part of the boot class path goes to an app with an old target, asked for or not.
    val target = context.applicationInfo.targetSdkVersion
    assertEquals(target < 28, own in library("org.apache.http.legacy").dependentPackages)
    assertEquals(target < 30, own in library("android.test.base").dependentPackages)
  }

  @Test
  fun whatAPackageDeclaresNeedsAPermission() {
    // Not in the SDK, but open to an app that asks by name, as is the permission's own check.
    val calls = listOf(Int::class.javaPrimitiveType!! to 0, PackageInfoFlags::class.java to PackageInfoFlags.of(0))
    for ((type, flags) in calls) {
      val declared = PackageManager::class.java.getMethod("getDeclaredSharedLibraries", String::class.java, type)
      val refused = assertThrows(InvocationTargetException::class.java) { declared.invoke(pm, context.packageName, flags) }.cause
      assertTrue("$refused", refused is SecurityException && "android.permission.ACCESS_SHARED_LIBRARIES" in refused.message!!)
    }
  }
}
