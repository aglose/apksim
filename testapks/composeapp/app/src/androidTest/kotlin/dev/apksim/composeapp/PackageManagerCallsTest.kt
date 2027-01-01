package dev.apksim.composeapp

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.IntentSender
import android.content.pm.ApkChecksum
import android.content.pm.ApplicationInfo
import android.content.pm.Checksum
import android.content.pm.PackageManager
import android.content.pm.PackageManager.NameNotFoundException
import android.content.pm.ProviderInfo
import android.content.pm.ResolveInfo
import android.content.pm.VersionedPackage
import android.os.Binder
import android.os.Build
import android.os.IBinder
import android.os.Process
import android.os.UserHandle
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.filters.SdkSuppress
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.lang.reflect.InvocationTargetException
import java.security.MessageDigest
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeFalse
import org.junit.Test
import org.junit.runner.RunWith

/** Every public call of PackageManager answers, and those that did not (issue 1794) as a phone answers an ordinary app. */
@SdkSuppress(minSdkVersion = 37)
@RunWith(AndroidJUnit4::class)
class PackageManagerCallsTest {
  private val context = ApplicationProvider.getApplicationContext<Context>()
  private val pm = context.packageManager
  private val own = context.packageName
  private val none = "no.such.app"

  /** Hidden calls that the sweep leaves out: a device keeps them from an app's reflection, or they answered before issue 1794. */
  private val hidden =
    """
      addCrossProfileIntentFilter addUniquePreferredActivity buildRequestPermissionsIntent clearApplicationUserData
      clearCrossProfileIntentFilters corkPackageInfoCache deleteApplicationCacheFiles
      deleteApplicationCacheFilesAsUser deletePackage deletePackageAsUser deleteStatusToPublicStatus
      deleteStatusToString disableApplicationInfoCache disablePackageInfoCache extractPackageItemInfoAttributes
      flushPackageRestrictionsAsUser freeStorage freeStorageAndNotify getAppPredictionServicePackageName
      getApplicationHiddenSettingAsUser getApplicationInfoAsUser getApplicationInfoAsUserCached
      getAttentionServicePackageName getCarLaunchIntentForPackage getContentCaptureServicePackageName
      getDefaultTextClassifierPackageName getEnableAppLockIntentForPackage getHoldLockToken getHomeActivities
      getInstallReason getInstalledApplicationsAsUser getInstantAppAndroidId getInstantAppCookieMaxSize
      getMoveStatus getNamesForUids getPackageCandidateVolumes getPackageCurrentVolume getPackageInfoAsUser
      getPackageInfoAsUserCached getPackageSizeInfo getPackageSizeInfoAsUser getPackageUidAsUser
      getPageSizeCompatWarningMessage getPrimaryStorageCandidateVolumes getPrimaryStorageCurrentVolume
      getPropertyAsUser getResourcesForApplicationAsUser getRotationResolverPackageName
      getServicesSystemSharedLibraryPackageName getSetupWizardPackageName getSharedLibrariesAsUser
      getSharedSystemSharedLibraryPackageName getSuspendingPackage getSystemCaptionsServicePackageName
      getSystemTextClassifierPackageName getUidForSharedUser getUserBadgeForDensity
      getUserBadgeForDensityNoBackground getUserId getVerifierDeviceIdentity getWellbeingPackageName holdLock
      installExistingPackageAsUser installStatusToPublicStatus installStatusToString invalidatePackageInfoCache
      isMoveStatusFinished isPackageAppLockEnabled isPackageAvailable isPackageQuarantined isPackageStateProtected
      isPackageSuspendedForUser isPageSizeCompatEnabled isUpgrade isWirelessConsentModeEnabled loadItemIcon
      loadUnbadgedItemIcon makeProviderVisible maybeGetSdkFeatureIndex movePackage movePrimaryStorage
      permissionFlagToString queryIntentActivitiesAsUser registerMoveCallback registerPackageMonitorCallback
      removeCrossProfileIntentFilter replacePreferredActivity resolveActivityAsUser resolveServiceAsUser
      setApplicationHiddenSettingAsUser setKeepUninstalledPackages setPackageAppLockEnabled
      setPageSizeAppCompatFlagsSettingsOverride shouldShowRequestPermissionRationale uncorkPackageInfoCache
      unregisterMoveCallback unregisterPackageMonitorCallback updateIntentVerificationStatusAsUser
    """.split(Regex("\\s+"))

  /** What ART does not answer yet. The engine ends the whole test at such a call, so they are not tried there. */
  private val missingOnArt =
    """
      addPermission addPermissionAsync addWhitelistedRestrictedPermission getAllPermissionGroups
      getGroupOfPlatformPermission getInstrumentationInfo getPackageArchiveInfo getPermissionGroupInfo
      getPlatformPermissionsForGroup getWhitelistedRestrictedPermissions parseAndroidManifest queryInstrumentation
      queryPermissionsByGroup removePermission removeWhitelistedRestrictedPermission setAutoRevokeWhitelisted
      setInstallerPackageName
    """.split(Regex("\\s+"))

  private fun argument(type: Class<*>, text: String): Any? = when (type.name) {
    "int" -> 0
    "long" -> 0L
    "boolean" -> false
    "java.lang.String", "java.lang.CharSequence" -> text
    "[Ljava.lang.String;" -> arrayOf(text)
    "[B" -> ByteArray(0)
    "java.io.File" -> File(context.applicationInfo.sourceDir)
    "android.content.ComponentName" -> ComponentName(context, MainActivity::class.java)
    "android.content.Intent" -> Intent(context, MainActivity::class.java)
    "android.content.pm.ApplicationInfo" -> context.applicationInfo
    "android.content.pm.VersionedPackage" -> VersionedPackage(text, 1)
    "android.content.pm.PackageManager\$PackageInfoFlags" -> PackageManager.PackageInfoFlags.of(0)
    "android.content.pm.PackageManager\$ApplicationInfoFlags" -> PackageManager.ApplicationInfoFlags.of(0)
    "android.content.pm.PackageManager\$ComponentInfoFlags" -> PackageManager.ComponentInfoFlags.of(0)
    "android.content.pm.PackageManager\$ResolveInfoFlags" -> PackageManager.ResolveInfoFlags.of(0)
    "android.content.pm.PackageManager\$OnChecksumsReadyListener" -> PackageManager.OnChecksumsReadyListener { }
    "android.graphics.drawable.Drawable" -> pm.defaultActivityIcon
    "android.os.UserHandle" -> Process.myUserHandle()
    "java.util.List" -> PackageManager.TRUST_ALL
    "java.util.Set" -> emptySet<Any>()
    else -> null
  }

  @Test
  fun everyPublicCallAnswers() {
    val skipped = if (Build.FINGERPRINT.startsWith("apksim/standalone/")) hidden + missingOnArt else hidden
    val calls = PackageManager::class.java.methods.filter { method ->
      method.declaringClass == PackageManager::class.java && method.name !in skipped &&
        !(method.name == "queryContentProviders" && method.parameterCount == 4) && // hidden too
        method.annotations.none { it.annotationClass.java.name == "android.annotation.SystemApi" }
    }
    assertTrue("only ${calls.size} calls", calls.size > 130)
    val gaps = sortedSetOf<String>()
    for (method in calls) {
      for (name in listOf(none, own)) {
        try {
          method.invoke(pm, *method.parameterTypes.map { argument(it, name) }.toTypedArray())
        } catch (e: Exception) { // most refuse an argument, which is an answer
          if (generateSequence<Throwable>(e) { it.cause }.any { it is UnsupportedOperationException }) gaps += "$method: ${e.cause}"
        }
      }
    }
    // The loop made the app its own installer where that is allowed.
    if ("setInstallerPackageName" !in skipped) runCatching { pm.setInstallerPackageName(own, null) }
    assertEquals("", gaps.joinToString("\n"))
  }

  private inline fun <reified T : Throwable> refused(message: String, crossinline call: () -> Unit) =
    assertEquals(message, assertThrows(T::class.java) { call() }.message)

  @Test
  fun whoSeesWhom() {
    assertTrue(pm.canPackageQuery(own, own))
    assertArrayEquals(booleanArrayOf(true, true), pm.canPackageQuery(own, arrayOf(own, own)))
    assertEquals(0, pm.canPackageQuery(own, emptyArray()).size)
    refused<NameNotFoundException>("Package(s) $own and/or [$none] not found.") { pm.canPackageQuery(own, none) }
    refused<NameNotFoundException>("Package(s) $none and/or [$own] not found.") { pm.canPackageQuery(none, arrayOf(own)) }
  }

  @Test
  fun whatAPackageIs() {
    assertEquals(context.applicationInfo.targetSdkVersion, pm.getTargetSdkVersion(own))
    refused<NameNotFoundException>(none) { pm.getTargetSdkVersion(none) }
    assertFalse(pm.isPackageStopped(own))
    refused<NameNotFoundException>(none) { pm.isPackageStopped(none) }
    assertEquals(Process.INVALID_UID, pm.getAppUidForPrivateComputeCoreUid(Process.myUid()))
  }

  @Test
  fun onlyItsInstallerSaysWhatAnAppIs() {
    refused<IllegalArgumentException>("Calling package $own is not installer for $own") {
      pm.setApplicationCategoryHint(own, ApplicationInfo.CATEGORY_GAME)
    }
    refused<IllegalArgumentException>("Unknown target package $none") { pm.setApplicationCategoryHint(none, 0) }
    pm.relinquishUpdateOwnership(own)
    refused<IllegalArgumentException>("Unknown target package: $none") { pm.relinquishUpdateOwnership(none) }
  }

  @Test
  fun anAppDoesNotChooseWhatOpens() {
    val activity = ComponentName(context, MainActivity::class.java)
    val before = pm.getPreferredActivities(mutableListOf(), mutableListOf(), null)
    @Suppress("DEPRECATION")
    val calls = mutableListOf({ pm.addPreferredActivity(IntentFilter("$own.PREFERRED"), 0, arrayOf(activity), activity) })
    if (!Build.FINGERPRINT.startsWith("apksim/standalone/")) {
      val named = arrayOf<Pair<Class<*>, Any?>>(IntentFilter::class.java to IntentFilter("$own.PREFERRED"), Int::class.javaPrimitiveType!! to 0,
        emptyArray<ComponentName>().javaClass to arrayOf(activity), ComponentName::class.java to activity)
      calls += { hidden("replacePreferredActivity", *named) }
      for (name in listOf("addPreferredActivityAsUser", "replacePreferredActivityAsUser"))
        calls += { hidden(name, *named, Int::class.javaPrimitiveType!! to 0) }
    }
    val denied = "Neither user ${Process.myUid()} nor current process has android.permission.SET_PREFERRED_APPLICATIONS."
    for (call in calls) refused<SecurityException>(denied) { call() }
    assertEquals(before, pm.getPreferredActivities(mutableListOf(), mutableListOf(), null))
  }

  @Test
  fun anArchiveKeepsTheLauncherActivity() {
    assertFalse(pm.isAppArchivable(own)) // no store installed it
    refused<NameNotFoundException>("Package $none not found.") { pm.isAppArchivable(none) }
    assertNull(pm.getArchivedPackage(none))
    val archived = pm.getArchivedPackage(own)!!
    val info = pm.getPackageInfo(own, 0)
    assertEquals(own, archived.packageName)
    assertEquals(info.longVersionCode, archived.versionCodeMajor.toLong() shl 32 or archived.versionCode.toLong())
    assertEquals(context.applicationInfo.targetSdkVersion, archived.targetSdkVersion)
    val launcher = archived.launcherActivities.single { it.componentName == ComponentName(context, MainActivity::class.java) }
    assertEquals(context.applicationInfo.loadLabel(pm).toString(), launcher.label.toString())
    assertTrue(launcher.icon!!.intrinsicWidth > 1)
  }

  @Test
  fun aLaunchSenderFailsForNoApp() {
    assertNotNull(pm.getLaunchIntentSenderForPackage(own))
    val nothing = pm.getLaunchIntentSenderForPackage(none)
    assertThrows(IntentSender.SendIntentException::class.java) { nothing.sendIntent(context, 0, null, null, null) }
  }

  @Test
  fun aCookieIsKept() {
    try {
      pm.updateInstantAppCookie(byteArrayOf(1, 2, 3))
      assertArrayEquals(byteArrayOf(1, 2, 3), pm.instantAppCookie)
      val max = pm.instantAppCookieMaxBytes
      refused<IllegalArgumentException>("instant cookie longer than $max") { pm.updateInstantAppCookie(ByteArray(max + 1)) }
    } finally {
      pm.clearInstantAppCookie()
    }
    assertEquals(0, pm.instantAppCookie.size)
  }

  @Test
  fun aMimeGroupChangesWhatAFilterTakes() {
    val group = "$own.documents"
    fun takes(type: String) = pm.queryIntentActivities(Intent("$own.OPEN_GROUP").setType(type).setPackage(own), 0)
      .any { it.activityInfo.name == TripChooserActivity::class.java.name }
    try {
      pm.setMimeGroup(group, emptySet())
      assertTrue("own", takes("text/x-apksim")) // the filter names this one itself
      assertFalse("empty", takes("image/png"))
      pm.setMimeGroup(group, setOf("image/png", "video/*", "no type"))
      assertEquals(setOf("image/png", "video/*", "no type"), pm.getMimeGroup(group))
      assertEquals(listOf(true, true, true), listOf("text/x-apksim", "image/png", "video/mp4").map(::takes))
      assertFalse("jpeg", takes("image/jpeg"))
    } finally {
      pm.setMimeGroup(group, emptySet())
    }
    assertFalse(takes("image/png"))
    refused<IllegalArgumentException>("Unknown MIME group none for package $own") { pm.getMimeGroup("none") }
    refused<IllegalArgumentException>("Unknown MIME group none for package $own") { pm.setMimeGroup("none", setOf("a/b")) }
    refused<IllegalArgumentException>("MIME type length exceeds 255 characters") { pm.setMimeGroup(group, setOf("a/" + "b".repeat(254))) }
    refused<IllegalStateException>("Max limit on MIME types for MIME group $group exceeded for package $own") {
      pm.setMimeGroup(group, (0..500).map { "a/$it" }.toSet())
    }
  }

  private fun hidden(name: String, vararg arguments: Pair<Class<*>, Any?>): Any? = try {
    PackageManager::class.java.getMethod(name, *arguments.map { it.first }.toTypedArray()).invoke(pm, *arguments.map { it.second }.toTypedArray())
  } catch (e: InvocationTargetException) {
    throw e.targetException
  }

  /** A device lets an app reach these by reflection. ART shows it no hidden call. */
  @Test
  fun hiddenCallsThatAnAppCanReach() {
    assumeFalse(Build.FINGERPRINT.startsWith("apksim/standalone/"))
    val text = String::class.java
    val int = Int::class.javaPrimitiveType!!
    val tests = InstrumentationRegistry.getInstrumentation().context.packageName
    val other = pm.getInstalledPackages(0).map { it.packageName }.firstOrNull { it != own && it != tests }
    val signing = hidden("getSigningKeySet", text to own)
    assertEquals(signing, hidden("getSigningKeySet", text to own))
    refused<IllegalArgumentException>("Unknown package: $none") { hidden("getSigningKeySet", text to none) }
    if (other != null) refused<SecurityException>("May not access signing KeySet of other apps.") {
      hidden("getSigningKeySet", text to other)
    }
    refused<IllegalArgumentException>("Unknown KeySet alias: a, aliases = {}") { hidden("getKeySetByAlias", text to own, text to "a") }
    val keys = Class.forName("android.content.pm.KeySet")
    val stranger = keys.getConstructor(IBinder::class.java).newInstance(Binder())
    for (name in listOf("isSignedBy", "isSignedByExactly")) {
      assertEquals(true, hidden(name, text to own, keys to signing))
      assertEquals(false, hidden(name, text to own, keys to stranger))
      if (other != null) assertEquals(false, hidden(name, text to other, keys to signing))
      refused<IllegalArgumentException>("Unknown package: $none") { hidden(name, text to none, keys to signing) }
    }
    // For the one user, as the calls that name none answer.
    val intent = Intent::class.java
    val flags = PackageManager.ResolveInfoFlags.of(0)
    for ((kind, wanted) in mapOf(
      "BroadcastReceivers" to Intent(context, ReminderReceiver::class.java),
      "IntentServices" to Intent(context, StartedService::class.java),
      "IntentContentProviders" to Intent("android.content.action.DOCUMENTS_PROVIDER").setPackage(own),
    )) for (last in listOf(listOf(int to 0, int to 0), listOf(flags.javaClass to flags, UserHandle::class.java to Process.myUserHandle()))) {
      val found = (hidden("query${kind}AsUser", intent to wanted, *last.toTypedArray()) as List<*>).single() as ResolveInfo
      val name = (found.activityInfo ?: found.serviceInfo ?: found.providerInfo).name
      assertEquals(wanted.component?.className ?: SampleDocumentsProvider::class.java.name, name)
    }
    val provider = hidden("resolveContentProviderAsUser", text to "$own.shared", int to 0, int to 0) as ProviderInfo
    assertEquals(SharedProvider::class.java.name, provider.name)
  }

  private fun checksums(required: Int): List<ApkChecksum> {
    val told = CompletableFuture<List<ApkChecksum>>()
    pm.requestChecksums(own, false, required, PackageManager.TRUST_NONE) { told.complete(it) }
    return told.get(30, TimeUnit.SECONDS)
  }

  @Test
  @Suppress("DEPRECATION")
  fun anApksChecksumsAreThoseOfItsFile() {
    val file = File(context.applicationInfo.sourceDir).readBytes()
    val whole = mapOf(Checksum.TYPE_WHOLE_MD5 to "MD5", Checksum.TYPE_WHOLE_SHA1 to "SHA-1",
      Checksum.TYPE_WHOLE_SHA256 to "SHA-256", Checksum.TYPE_WHOLE_SHA512 to "SHA-512")
    val found = checksums(whole.keys.sum() or Checksum.TYPE_WHOLE_MERKLE_ROOT_4K_SHA256).associate { it.type to it.value }
    for ((type, algorithm) in whole) assertArrayEquals(algorithm, MessageDigest.getInstance(algorithm).digest(file), found[type])
    assertEquals(32, found[Checksum.TYPE_WHOLE_MERKLE_ROOT_4K_SHA256]!!.size)
    // What the signature states needs no asking. The same chunks give the other kind, which was not stated.
    val stated = checksums(0).single()
    assertEquals(Checksum.TYPE_PARTIAL_MERKLE_ROOT_1M_SHA256, stated.type)
    assertNull(stated.splitName)
    val both = checksums(Checksum.TYPE_PARTIAL_MERKLE_ROOT_1M_SHA256 or Checksum.TYPE_PARTIAL_MERKLE_ROOT_1M_SHA512)
    assertEquals(listOf(32, 64), both.map { it.value.size })
    assertArrayEquals(stated.value, both[0].value)

    refused<NameNotFoundException>(none) { pm.requestChecksums(none, false, 0, PackageManager.TRUST_ALL) { } }
    assertThrows(IllegalArgumentException::class.java) { pm.requestChecksums(own, false, 0, emptyList()) { } }
  }
}
