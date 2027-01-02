package dev.apksim.composeapp

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.IntentSender
import android.content.pm.ApkChecksum
import android.content.pm.ApplicationInfo
import android.content.pm.Checksum
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.content.pm.PackageManager.NameNotFoundException
import android.content.pm.PermissionGroupInfo
import android.content.pm.PermissionInfo
import android.content.pm.ProviderInfo
import android.content.pm.ResolveInfo
import android.content.pm.VersionedPackage
import android.content.res.XmlResourceParser
import android.os.Binder
import android.os.Build
import android.os.IBinder
import android.os.ParcelFileDescriptor
import android.os.Process
import android.os.UserHandle
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.filters.SdkSuppress
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.io.IOException
import java.lang.reflect.InvocationTargetException
import java.security.MessageDigest
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit
import java.util.zip.ZipEntry
import java.util.zip.ZipFile
import java.util.zip.ZipOutputStream
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeFalse
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.xmlpull.v1.XmlPullParser
import org.junit.runner.RunWith

/** Every public call of PackageManager answers, and those that did not (issues 1794, 1813 and 1818) as a phone answers an ordinary app. */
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

  private val calls = PackageManager::class.java.methods.filter { method ->
    method.declaringClass == PackageManager::class.java && method.name !in hidden &&
      !(method.name == "queryContentProviders" && method.parameterCount == 4) && // hidden too
      method.annotations.none { it.annotationClass.java.name == "android.annotation.SystemApi" }
  }

  @Test
  fun everyPublicCallAnswers() {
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
    runCatching { pm.setInstallerPackageName(own, null) }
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

  private val camera = "android.permission-group.CAMERA"
  private val undefined = "android.permission-group.UNDEFINED"

  /** With null for what the SDK says is never null and the call takes. */
  private fun inGroup(group: String?, flags: Int = 0): List<PermissionInfo> = @Suppress("UNCHECKED_CAST")
    (hidden("queryPermissionsByGroup", String::class.java to group, Int::class.javaPrimitiveType!! to flags) as List<PermissionInfo>)

  @Test
  fun thePlatformsPermissionsAndGroups() {
    val groups = pm.getAllPermissionGroups(0).associateBy(PermissionGroupInfo::name)
    for (name in listOf("CAMERA", "CONTACTS", "LOCATION", "MICROPHONE", "NOTIFICATIONS", "STORAGE", "UNDEFINED"))
      assertEquals("android", groups.getValue("android.permission-group.$name").packageName)
    val group = pm.getPermissionGroupInfo(camera, 0)
    assertEquals(groups.getValue(camera).labelRes, group.labelRes)
    assertEquals("Camera", group.loadLabel(pm).toString())
    assertEquals("take pictures and record video", group.loadDescription(pm).toString())
    assertTrue(group.loadIcon(pm).intrinsicWidth > 0)
    assertNull(group.metaData)
    refused<NameNotFoundException>("none") { pm.getPermissionGroupInfo("none", 0) }

    assertEquals("Camera", pm.getText(group.packageName, group.labelRes, null).toString())
    assertTrue(pm.getDrawable(group.packageName, group.icon, null)!!.intrinsicWidth > 0)
    assertEquals("Camera", pm.getResourcesForApplication(group.packageName).getString(group.labelRes))
    assertNull("the app's number", pm.getText(group.packageName, R.string.app_name, null))

    val permission = pm.getPermissionInfo(android.Manifest.permission.CAMERA, 0)
    assertEquals("android", permission.packageName)
    assertEquals(undefined, permission.group)
    assertEquals(PermissionInfo.PROTECTION_DANGEROUS, permission.protection)
    assertEquals(PermissionInfo.PROTECTION_FLAG_INSTANT, permission.protectionFlags)
    assertEquals(PermissionInfo.FLAG_INSTALLED, permission.flags and PermissionInfo.FLAG_INSTALLED)
    assertEquals("take pictures and videos", permission.loadLabel(pm).toString())
    assertTrue(permission.loadDescription(pm)!!.startsWith("This app can take pictures"))
    assertEquals(PermissionInfo.PROTECTION_NORMAL, pm.getPermissionInfo(android.Manifest.permission.INTERNET, 0).protection)
    val sms = pm.getPermissionInfo(android.Manifest.permission.READ_SMS, 0)
    assertEquals(PermissionInfo.FLAG_HARD_RESTRICTED, sms.flags and PermissionInfo.FLAG_HARD_RESTRICTED)
    refused<NameNotFoundException>("none") { pm.getPermissionInfo("none", 0) }

    // The declarations say so since Android 10: the groups that a phone shows are PermissionController's.
    assertEquals(emptyList<PermissionInfo>(), inGroup(camera))
    val names = inGroup(undefined).map { it.name }
    assertTrue("$names", names.containsAll(listOf(android.Manifest.permission.CAMERA, android.Manifest.permission.READ_SMS)))
    assertTrue(android.Manifest.permission.INTERNET in inGroup(null).map { it.name })
    refused<NameNotFoundException>("none") { inGroup("none") }
  }

  @Test
  fun theGroupsThatAPhoneShows() {
    val ran = mutableListOf<Runnable>()
    fun permissions(group: String) = CompletableFuture<List<String>>().also { told ->
      pm.getPlatformPermissionsForGroup(group, { ran += it; it.run() }) { told.complete(it) }
    }.get(30, TimeUnit.SECONDS)
    fun group(permission: String) = CompletableFuture<String?>().also { told ->
      pm.getGroupOfPlatformPermission(permission, { ran += it; it.run() }) { told.complete(it) }
    }.get(30, TimeUnit.SECONDS)
    val contacts = listOf("READ_CONTACTS", "WRITE_CONTACTS", "GET_ACCOUNTS").map { "android.permission.$it" }
    assertEquals(contacts.toSet(), permissions("android.permission-group.CONTACTS").toSet())
    assertEquals(emptyList<String>(), permissions("none"))
    assertEquals(camera, group(android.Manifest.permission.CAMERA))
    assertEquals("android.permission-group.SMS", group(android.Manifest.permission.READ_SMS))
    assertNull(group(android.Manifest.permission.INTERNET))
    assertNull(group("none"))
    assertEquals(6, ran.size)
  }

  @Test
  fun aPermissionTreeTakesPermissions() {
    val name = "$own.tree.ADDED"
    fun made(name: String?, label: String?) = PermissionInfo().apply {
      this.name = name
      nonLocalizedLabel = label
      group = camera
      @Suppress("DEPRECATION")
      protectionLevel = PermissionInfo.PROTECTION_DANGEROUS
    }
    try {
      assertTrue(pm.addPermission(made(name, "first")))
      assertFalse(pm.addPermissionAsync(made(name, "second"))) // it was there, and is this one now
      val info = pm.getPermissionInfo(name, 0)
      assertEquals(listOf(own, "second", camera), listOf(info.packageName, info.loadLabel(pm).toString(), info.group))
      assertEquals(PermissionInfo.PROTECTION_DANGEROUS, info.protection)
      assertEquals(listOf(name), inGroup(camera).map { it.name })
    } finally {
      pm.removePermission(name)
    }
    refused<NameNotFoundException>(name) { pm.getPermissionInfo(name, 0) }
    pm.removePermission(name) // none there, which it does not say

    val uid = "Calling UID ${Process.myUid()} is not allowed to add to or remove from the permission tree"
    refused<SecurityException>(uid) { pm.addPermission(made("$own.other.ADDED", "label")) }
    refused<SecurityException>(uid) { pm.removePermission("$own.other.ADDED") }
    refused<SecurityException>("Label must be specified in permission") { pm.addPermission(made(name, null)) }
    refused<SecurityException>("Not allowed to modify non-dynamic permission $own.tree.FIXED") { pm.addPermission(made("$own.tree.FIXED", "label")) }
    refused<SecurityException>("Not allowed to modify non-dynamic permission $own.tree.FIXED") { pm.removePermission("$own.tree.FIXED") }
    refused<SecurityException>("Permission tree size cap exceeded") { pm.addPermission(made(name, "x".repeat(32768))) }
  }

  @Test
  fun onlyAnInstallerChangesTheAllowlists() {
    val permission = "android.permission.WHITELIST_RESTRICTED_PERMISSIONS"
    val system = "Querying system allowlist requires $permission"
    val others = "Querying upgrade or installer allowlist requires being installer on record or $permission"
    val sms = android.Manifest.permission.READ_SMS
    for ((list, message) in mapOf(PackageManager.FLAG_PERMISSION_WHITELIST_SYSTEM to system,
      PackageManager.FLAG_PERMISSION_WHITELIST_INSTALLER to others, PackageManager.FLAG_PERMISSION_WHITELIST_UPGRADE to others)) {
      refused<SecurityException>(message) { pm.getWhitelistedRestrictedPermissions(own, list) }
      refused<SecurityException>(message) { pm.addWhitelistedRestrictedPermission(own, sms, list) }
      refused<SecurityException>(message) { pm.removeWhitelistedRestrictedPermission(own, sms, list) }
      assertEquals(emptySet<String>(), pm.getWhitelistedRestrictedPermissions(none, list))
      assertFalse(pm.addWhitelistedRestrictedPermission(own, "none", list))
    }
    refused<IllegalArgumentException>("Requested flags 0x10, but only 0x7 are allowed") { pm.getWhitelistedRestrictedPermissions(own, 16) }
    val revoke = "Caller must either hold android.permission.WHITELIST_AUTO_REVOKE_PERMISSIONS or be the installer on record"
    refused<SecurityException>(revoke) { pm.setAutoRevokeWhitelisted(own, true) }
    assertFalse(pm.isAutoRevokeWhitelisted)
  }

  @Test
  fun theTestsInstrumentation() {
    val info = pm.queryInstrumentation(own, 0).single()
    val tests = InstrumentationRegistry.getInstrumentation().context.packageName
    assertEquals(listOf(own, tests, HarnessRunner::class.java.name), listOf(info.targetPackage, info.packageName, info.name))
    assertEquals("Tests for $own", info.loadLabel(pm).toString())
    val same = pm.getInstrumentationInfo(ComponentName(tests, info.name), 0)
    assertEquals(info.sourceDir, same.sourceDir)
    assertEquals(0, pm.queryInstrumentation(none, 0).size)
    val other = ComponentName(tests, "none")
    refused<NameNotFoundException>(other.toString()) { pm.getInstrumentationInfo(other, 0) }

    // An APK of another package, by its path.
    val archive = pm.getPackageArchiveInfo(info.sourceDir, PackageManager.GET_INSTRUMENTATION)!!
    assertEquals(tests, archive.packageName)
    assertEquals(info.name, archive.instrumentation!!.single().name)
  }

  private fun file(name: String, content: ByteArray) = File(context.cacheDir, name).apply { writeBytes(content) }

  @Test
  @Suppress("DEPRECATION")
  fun anApkFileThatIsNotInstalled() {
    val bytes = File(context.applicationInfo.sourceDir).readBytes()
    val apk = file("archive.apk", bytes)
    val changed = file("changed.apk", bytes.clone().also { it[it.size / 2] = (it[it.size / 2] + 1).toByte() })
    val junk = file("junk.apk", "no APK".toByteArray())
    try {
      val wanted = pm.getPackageInfo(own, PackageManager.GET_ACTIVITIES or PackageManager.GET_PERMISSIONS or PackageManager.GET_SIGNATURES or
        PackageManager.GET_META_DATA or PackageManager.MATCH_DISABLED_COMPONENTS)
      val plain = pm.getPackageArchiveInfo(apk.path, 0)!!
      assertEquals(listOf(own, wanted.versionName, wanted.longVersionCode), listOf(plain.packageName, plain.versionName, plain.longVersionCode))
      assertEquals(listOf(null, null, null, null), listOf(plain.activities, plain.requestedPermissions, plain.signatures, plain.signingInfo))
      assertEquals(0L, plain.firstInstallTime)
      val info = plain.applicationInfo!!
      assertEquals(listOf(apk.path, apk.path), listOf(info.sourceDir, info.publicSourceDir))
      assertEquals(context.applicationInfo.targetSdkVersion, info.targetSdkVersion)
      assertEquals(0, info.flags and ApplicationInfo.FLAG_INSTALLED)
      assertNull(info.metaData)
      assertEquals(context.applicationInfo.loadLabel(pm).toString(), info.loadLabel(pm).toString())
      assertTrue(info.loadIcon(pm).intrinsicWidth > 1)
      assertEquals(context.getString(R.string.app_name), pm.getResourcesForApplication(info).getString(R.string.app_name))

      val all = pm.getPackageArchiveInfo(apk.path, PackageManager.GET_ACTIVITIES or PackageManager.GET_PERMISSIONS or
        PackageManager.GET_SIGNATURES or PackageManager.GET_SIGNING_CERTIFICATES or PackageManager.GET_META_DATA)!!
      assertEquals(wanted.activities!!.map { it.name }.toSet(), all.activities!!.map { it.name }.toSet())
      assertEquals(wanted.requestedPermissions!!.toSet(), all.requestedPermissions!!.toSet())
      assertTrue(all.requestedPermissionsFlags!!.none { it and android.content.pm.PackageInfo.REQUESTED_PERMISSION_GRANTED != 0 })
      assertTrue("$own.tree.FIXED" in all.permissions!!.map { it.name })
      assertArrayEquals(wanted.signatures, all.signatures)
      assertArrayEquals(wanted.signatures, all.signingInfo!!.apkContentsSigners)
      val main = all.activities!!.single { it.name == MainActivity::class.java.name }
      assertEquals(wanted.activities!!.single { it.name == main.name }.metaData.keySet(), main.metaData.keySet())

      assertNull("the installed file", pm.getPackageArchiveInfo(context.applicationInfo.sourceDir, 0)!!.activities)

      // The signature is looked at when it is asked for.
      assertNotNull(pm.getPackageArchiveInfo(changed.path, 0))
      assertNull(pm.getPackageArchiveInfo(changed.path, PackageManager.GET_SIGNING_CERTIFICATES))
      for (path in listOf(junk.path, "${junk.path}.none", "")) assertNull(path, pm.getPackageArchiveInfo(path, 0))
      assertNull(pm.getPackageArchiveInfo(junk.path, PackageManager.PackageInfoFlags.of(0)))
    } finally {
      listOf(apk, changed, junk).forEach { it.delete() }
    }
  }

  /** Issue 1818. Libraries compare an app's signature with this package's, or ask what it is. */
  @Test
  @Suppress("DEPRECATION")
  fun theSystemItself() {
    val all = PackageManager.GET_SIGNATURES or PackageManager.GET_SIGNING_CERTIFICATES or PackageManager.GET_PERMISSIONS
    val info = pm.getPackageInfo("android", all)
    assertEquals(Process.SYSTEM_UID, pm.getInstalledPackages(all).single { it.packageName == "android" }.applicationInfo!!.uid)
    assertEquals(Process.SYSTEM_UID, pm.getInstalledApplications(0).single { it.packageName == "android" }.uid)
    assertEquals(Process.SYSTEM_UID, pm.getInstalledApplications(PackageManager.ApplicationInfoFlags.of(0)).single { it.packageName == "android" }.uid)
    assertEquals(listOf("android", "android.uid.system", Build.VERSION.SDK_INT), listOf(info.packageName, info.sharedUserId, info.versionCode))
    assertEquals(Build.VERSION.RELEASE, info.versionName)
    assertTrue(android.Manifest.permission.CAMERA in info.permissions!!.map { it.name })
    val app = info.applicationInfo!!
    for (each in listOf(app, pm.getApplicationInfo("android", 0), pm.getApplicationInfo("android", PackageManager.ApplicationInfoFlags.of(0)))) {
      assertEquals(listOf("system", "/system/framework/framework-res.apk", "/system/framework/framework-res.apk", "/data/system"),
        listOf(each.processName, each.sourceDir, each.publicSourceDir, each.dataDir))
      assertEquals(listOf(Process.SYSTEM_UID, Build.VERSION.SDK_INT, true), listOf(each.uid, each.targetSdkVersion, each.enabled))
      // SYSTEM, PERSISTENT, INSTALLED, HARDWARE_ACCELERATED and what its manifest leaves as it is, without HAS_CODE
      assertEquals("30c8be09", Integer.toHexString(each.flags))
      assertEquals("Android System", each.loadLabel(pm).toString())
      assertTrue(each.loadIcon(pm).intrinsicWidth > 0)
      assertEquals("Android System", pm.getResourcesForApplication(each).getString(each.labelRes))
    }

    val signer = info.signatures!!.single()
    assertEquals(listOf(signer), info.signingInfo!!.apkContentsSigners.toList())
    fun digest(bytes: ByteArray) = MessageDigest.getInstance("SHA-256").digest(bytes)
    if (Build.TAGS == "test-keys") // platform.x509.pem of AOSP
      assertEquals("c8a2e9bccf597c2fb6dc66bee293fc13f2fc47ec77bc6b2b0d52c11f51192ab8", digest(signer.toByteArray()).joinToString("") { "%02x".format(it) })
    assertTrue(pm.hasSigningCertificate("android", signer.toByteArray(), PackageManager.CERT_INPUT_RAW_X509))
    assertTrue(pm.hasSigningCertificate("android", digest(signer.toByteArray()), PackageManager.CERT_INPUT_SHA256))
    assertFalse(pm.hasSigningCertificate(own, signer.toByteArray(), PackageManager.CERT_INPUT_RAW_X509))
    assertEquals(PackageManager.SIGNATURE_NO_MATCH, pm.checkSignatures("android", own))
    assertEquals(PackageManager.SIGNATURE_MATCH, pm.checkSignatures("android", "android"))
    val plain = pm.getPackageInfo("android", PackageManager.PackageInfoFlags.of(0))
    assertEquals(listOf(null, null, null), listOf(plain.signatures, plain.signingInfo, plain.permissions))

    assertEquals(Process.SYSTEM_UID, pm.getPackageUid("android", 0))
    assertTrue("android" in pm.getPackagesForUid(Process.SYSTEM_UID)!!)
    assertEquals("android.uid.system:1000", pm.getNameForUid(Process.SYSTEM_UID))
    assertEquals(PackageManager.COMPONENT_ENABLED_STATE_DEFAULT, pm.getApplicationEnabledSetting("android"))
    assertEquals(Build.VERSION.SDK_INT, pm.getTargetSdkVersion("android"))
    assertTrue(pm.canPackageQuery(own, "android"))
    assertFalse(pm.isPackageSuspended("android"))
    for ((uids, match) in listOf((Process.SYSTEM_UID to Process.myUid()) to PackageManager.SIGNATURE_NO_MATCH,
      (Process.SYSTEM_UID to Process.SYSTEM_UID) to PackageManager.SIGNATURE_MATCH, (Process.myUid() to Process.myUid()) to PackageManager.SIGNATURE_MATCH,
      (Process.ROOT_UID to Process.myUid()) to PackageManager.SIGNATURE_UNKNOWN_PACKAGE,
      (Process.myUid() to 19998) to PackageManager.SIGNATURE_UNKNOWN_PACKAGE)) assertEquals("$uids", match, pm.checkSignatures(uids.first, uids.second))

    assertEquals("root has no package", listOf(null, null), listOf(pm.getPackagesForUid(Process.ROOT_UID)?.toList(), pm.getNameForUid(Process.ROOT_UID)))

    // Nobody installed it.
    assertNull(pm.getInstallerPackageName("android"))
    val source = pm.getInstallSourceInfo("android")
    assertEquals(listOf(null, null, null, null, null), listOf(source.initiatingPackageName, source.initiatingPackageSigningInfo, source.originatingPackageName,
      source.installingPackageName, source.updateOwnerPackageName))
    assertEquals(PackageInstaller.PACKAGE_SOURCE_UNSPECIFIED, source.packageSource)

    // A context "for" it is a copy of the one that is asked, with the app's own name and resources.
    for (name in listOf("android", "system")) context.createPackageContext(name, 0).let {
      assertEquals(listOf(own, context.getString(R.string.app_name)), listOf(it.packageName, it.getString(R.string.app_name)))
      assertNotSame(context, it)
    }
    assertThrows(PackageManager.NameNotFoundException::class.java) { context.createPackageContext("dev.apksim.no.such", 0) }
  }

  @Test
  @Suppress("DEPRECATION")
  fun theListHasTheSignatures() {
    val flags = PackageManager.GET_SIGNATURES or PackageManager.GET_SIGNING_CERTIFICATES
    val held = pm.getPackageInfo(own, flags).signatures!!.toList()
    for (all in listOf(pm.getInstalledPackages(flags), pm.getInstalledPackages(PackageManager.PackageInfoFlags.of(flags.toLong())))) {
      val info = all.single { it.packageName == own }
      assertEquals(listOf(held, held), listOf(info.signatures?.toList(), info.signingInfo?.apkContentsSigners?.toList()))
    }
    val plain = pm.getInstalledPackages(0).single { it.packageName == own }
    assertEquals(listOf(null, null), listOf(plain.signatures, plain.signingInfo))
  }

  /** Issue 1818: none throws for "android" what it throws for a package that is not there. One that answers false or null is not seen here. */
  @Test
  fun everyCallKnowsTheSystem() {
    val ofSomethingElse = setOf("getPermissionInfo", "getPermissionGroupInfo", "queryPermissionsByGroup", "getModuleInfo", "getProperty", "getMimeGroup")
    val names = setOf(String::class.java, Array<String>::class.java, VersionedPackage::class.java)
    val asking = calls.filter { it.name !in ofSomethingElse && it.parameterTypes.any(names::contains) && Regex("(get|is|has|can|query|check)[A-Z].*").matches(it.name) }
    fun refusal(method: java.lang.reflect.Method, name: String) = try {
      method.invoke(pm, *method.parameterTypes.map { argument(it, name) }.toTypedArray())
      null
    } catch (e: InvocationTargetException) {
      e.cause!!.takeIf { it is NameNotFoundException || it is IllegalArgumentException }?.let { "${it.message}" }
    }
    val unknown = asking.filter { method -> refusal(method, none).let { it != null && it.replace(none, "android") == refusal(method, "android") } }
    assertEquals("", unknown.joinToString("\n"))
    assertTrue(asking.count { refusal(it, none) != null } > 10)
  }

  @Test
  fun aPermissionsMetaData() {
    val meta = PackageManager.GET_META_DATA
    fun of(info: android.content.pm.PackageItemInfo) = info.metaData?.getString("of")
    val permission = "$own.tree.FIXED"
    val text = context.getString(R.string.app_name)
    assertEquals(listOf(null, text), listOf(0, meta).map { of(pm.getPermissionInfo(permission, it)) })
    assertEquals(text, of(inGroup(null, meta).single { it.name == permission }))
    val internet = arrayOf(android.Manifest.permission.INTERNET)
    for (flags in listOf(0, meta)) for (info in listOf(pm.getPackageInfo(own, PackageManager.GET_PERMISSIONS or flags),
      pm.getPackagesHoldingPermissions(internet, PackageManager.GET_PERMISSIONS or flags).single { it.packageName == own },
      pm.getPackageArchiveInfo(context.applicationInfo.sourceDir, PackageManager.GET_PERMISSIONS or flags)!!)) {
      assertEquals(if (flags == 0) null else text, of(info.permissions!!.single { it.name == permission }))
    }
    assertNull("the platform's have none", pm.getPermissionInfo(android.Manifest.permission.CAMERA, meta).metaData)
  }

  private fun splits(folder: File, vararg names: String) = names.forEach { name ->
    folder.mkdirs()
    InstrumentationRegistry.getInstrumentation().context.assets.open("splits/$name.apk").use { from -> File(folder, "$name.apk").outputStream().use { from.copyTo(it) } }
  }

  private val parts = PackageManager.GET_ACTIVITIES or PackageManager.GET_RECEIVERS or PackageManager.GET_SERVICES or PackageManager.GET_PROVIDERS or
    PackageManager.GET_META_DATA

  /** The APKs are of scripts/make-split-fixtures.sh. */
  @Test
  fun whatTheSystemMakesOfAManifestsFlags() {
    val folder = File(context.cacheDir, "flags")
    try {
      splits(folder, "base")
      val info = pm.getPackageArchiveInfo("$folder/base.apk", parts)!!
      assertEquals(3, info.baseRevisionCode)
      val app = info.applicationInfo!!
      assertEquals(Integer.toHexString(ApplicationInfo.FLAG_SUPPORTS_NORMAL_SCREENS or ApplicationInfo.FLAG_SUPPORTS_LARGE_SCREENS or
        ApplicationInfo.FLAG_SUPPORTS_XLARGE_SCREENS or ApplicationInfo.FLAG_RESIZEABLE_FOR_SCREENS or ApplicationInfo.FLAG_SUPPORTS_SCREEN_DENSITIES or
        ApplicationInfo.FLAG_ALLOW_TASK_REPARENTING or ApplicationInfo.FLAG_ALLOW_BACKUP or ApplicationInfo.FLAG_FULL_BACKUP_ONLY or
        ApplicationInfo.FLAG_RESTORE_ANY_VERSION or ApplicationInfo.FLAG_USES_CLEARTEXT_TRAFFIC or ApplicationInfo.FLAG_MULTIARCH), Integer.toHexString(app.flags))
      val components = info.activities!!.map { it to it.flags } + info.receivers!!.map { it to it.flags } + info.services!!.map { it to it.flags } +
        info.providers!!.map { it to it.flags }
      assertEquals(mapOf("Base" to "10040", "Flags" to "93c07fbf", "Alias" to "310040", "Receiver" to "10040", "Service" to "10001f", "Provider" to "100000"),
        components.associate { (each, flags) -> each.name.substringAfterLast('.') to Integer.toHexString(flags) })
      val (base, flags) = listOf("Base", "Flags").map { name -> info.activities!!.single { it.name.endsWith(".$name") } }
      // Android 17 makes no activity again for these, unless it asks for that.
      assertEquals(listOf("40fa", "407b", "0"), listOf(base, flags, info.receivers!![0]).map { Integer.toHexString(it.configChanges) })
      assertEquals(listOf(3, 8, 0), listOf(base, flags, info.receivers!![0]).map { it.maxRecents })
    } finally {
      folder.deleteRecursively()
    }

    val wanted = ApplicationInfo.FLAG_HARDWARE_ACCELERATED or ApplicationInfo.FLAG_ALLOW_CLEAR_USER_DATA or ApplicationInfo.FLAG_SUPPORTS_NORMAL_SCREENS or
      ApplicationInfo.FLAG_SUPPORTS_SCREEN_DENSITIES or ApplicationInfo.FLAG_INSTALLED or ApplicationInfo.FLAG_HAS_CODE
    assertEquals(wanted, context.applicationInfo.flags and wanted)
    val main = pm.getActivityInfo(ComponentName(context, MainActivity::class.java), 0)
    assertEquals(0x407b, main.configChanges and 0x407b)
    assertEquals(android.content.pm.ActivityInfo.FLAG_HARDWARE_ACCELERATED, main.flags and android.content.pm.ActivityInfo.FLAG_HARDWARE_ACCELERATED)
    val receiver = pm.getReceiverInfo(ComponentName(context, ReminderReceiver::class.java), 0)
    assertEquals(listOf(0, 0), listOf(receiver.configChanges, receiver.flags and android.content.pm.ActivityInfo.FLAG_HARDWARE_ACCELERATED))
  }

  @Test
  @Suppress("DEPRECATION")
  fun aFolderOfSplitsIsOnePackage() {
    val folder = File(context.cacheDir, "splits")
    try {
      splits(folder, "payments", "feature", "config", "base")
      File(folder, "notes.txt").writeText("not read")
      val info = pm.getPackageArchiveInfo(folder.path, parts or PackageManager.GET_SIGNATURES or PackageManager.GET_SIGNING_CERTIFICATES)!!
      assertEquals(listOf("dev.apksim.splits", 5, "1.5", 3), listOf(info.packageName, info.versionCode, info.versionName, info.baseRevisionCode))
      assertEquals(listOf("config.de", "feature", "payments"), info.splitNames!!.toList())
      assertEquals(listOf(0, 4, 0), info.splitRevisionCodes.toList())
      val app = info.applicationInfo!!
      assertEquals(listOf("$folder/base.apk", "$folder/base.apk"), listOf(app.sourceDir, app.publicSourceDir))
      for (paths in listOf(app.splitSourceDirs, app.splitPublicSourceDirs)) assertEquals(listOf("config", "feature", "payments").map { "$folder/$it.apk" }, paths!!.toList())
      assertEquals(listOf("config.de", "feature", "payments"), app.splitNames!!.toList())
      assertEquals("Splits", app.loadLabel(pm).toString())
      assertEquals(listOf("feature", "of the split"), listOf("from", "more").map { app.metaData.getString(it) })
      assertEquals(ApplicationInfo.FLAG_ALLOW_BACKUP, app.flags and ApplicationInfo.FLAG_ALLOW_BACKUP) // the base's alone are read
      val found = (info.activities!!.toList() + info.services!!).associateBy { it.name.substringAfterLast('.') }
      assertEquals(mapOf("Base" to null, "Flags" to null, "Alias" to null, "Service" to null, "Feature" to "feature", "Work" to "feature", "Other" to "other", "Pay" to "payments"),
        found.mapValues { it.value.splitName })
      for (name in listOf("Work", "Pay")) assertTrue(name, found.getValue(name).enabled) // by a resource of its split
      assertEquals(1, info.signatures!!.size)
      assertArrayEquals(info.signatures, info.signingInfo!!.apkContentsSigners)

      val nested = File(folder, "nested")
      splits(File(nested, "one"), "base", "feature")
      assertEquals(listOf("feature"), pm.getPackageArchiveInfo("$nested/", 0)!!.splitNames!!.toList())

      // What is no package: no base, a split twice, another version or package, a split alone.
      File(nested, "one/again.apk").writeBytes(File(folder, "feature.apk").readBytes())
      assertNull(pm.getPackageArchiveInfo(nested.path, 0))
      nested.deleteRecursively()
      assertNull(pm.getPackageArchiveInfo(nested.apply { mkdirs() }.path, 0))
      splits(nested, "feature", "config")
      assertNull(pm.getPackageArchiveInfo(nested.path, 0))
      splits(nested, "base")
      File(nested, "config.apk").writeBytes(InstrumentationRegistry.getInstrumentation().context.assets.open("signing/v2-ec.apk").use { it.readBytes() })
      assertNull(pm.getPackageArchiveInfo(nested.path, 0))
      // The signature is the base's, and nothing looks at a split's before it is installed.
      splits(nested, "config")
      fun damage(name: String) = File(nested, name).run { writeBytes(readBytes().also { it[40]++ }) }
      damage("config.apk")
      assertNotNull(pm.getPackageArchiveInfo(nested.path, PackageManager.GET_SIGNATURES))
      damage("base.apk")
      assertNull(pm.getPackageArchiveInfo(nested.path, PackageManager.GET_SIGNATURES))
    } finally {
      folder.deleteRecursively()
    }
  }

  /** A permission has no path of its APK, and its package is not installed: no other resource may answer for its numbers. */
  @Test
  fun aPermissionOfAnotherPackagesFile() {
    val other = own.dropLast(1) + "_"
    fun text(name: String) = String(name.toByteArray(Charsets.UTF_16LE), Charsets.ISO_8859_1)
    val apk = File(context.cacheDir, "other.apk")
    try {
      ZipFile(context.applicationInfo.sourceDir).use { from ->
        ZipOutputStream(apk.outputStream()).use { to ->
          for (name in listOf("AndroidManifest.xml", "resources.arsc")) {
            var bytes = from.getInputStream(from.getEntry(name)).readBytes()
            if (name == "AndroidManifest.xml") bytes = String(bytes, Charsets.ISO_8859_1).replace(text(own), text(other)).toByteArray(Charsets.ISO_8859_1)
            to.putNextEntry(ZipEntry(name))
            to.write(bytes)
          }
        }
      }
      val info = pm.getPackageArchiveInfo(apk.path, PackageManager.GET_PERMISSIONS)!!
      assertEquals(other, info.packageName)
      val fixed = info.permissions!!.single { it.name == "$other.tree.FIXED" }
      assertEquals(R.string.app_name, fixed.labelRes)
      assertEquals(fixed.name, fixed.loadLabel(pm).toString())
      assertEquals(R.string.app_name, fixed.descriptionRes)
      assertNull(fixed.loadDescription(pm))
      // Last, as the framework keeps the text it read from the file, under the package's name and the number.
      assertEquals(context.getString(R.string.app_name), info.applicationInfo!!.loadLabel(pm).toString())
    } finally {
      apk.delete()
    }
  }

  @Test
  fun anApksManifestIsParsed() {
    val apk = File(context.applicationInfo.sourceDir)
    val read = { parser: XmlResourceParser ->
      val found = mutableListOf<String>()
      while (parser.next() != XmlPullParser.END_DOCUMENT) {
        if (parser.eventType != XmlPullParser.START_TAG) continue
        if (parser.name == "manifest") found += parser.getAttributeValue(null, "package")
        if (parser.name == "uses-permission") found += parser.getAttributeValue("http://schemas.android.com/apk/res/android", "name")
      }
      found
    }
    val found = pm.parseAndroidManifest(apk, read)
    assertEquals(own, found[0])
    assertTrue(android.Manifest.permission.CAMERA in found)
    ParcelFileDescriptor.open(apk, ParcelFileDescriptor.MODE_READ_ONLY).use { assertEquals(found, pm.parseAndroidManifest(it, read)) }
    refused<IllegalStateException>("mine") { pm.parseAndroidManifest(apk) { error("mine") } }

    val junk = file("junk.apk", "no APK".toByteArray())
    try {
      refused<IOException>("Failed to load asset path ${junk.path}") { pm.parseAndroidManifest(junk, read) }
      refused<IOException>("Failed to load asset path ${junk.path}.none") { pm.parseAndroidManifest(File("${junk.path}.none"), read) }
      ParcelFileDescriptor.open(junk, ParcelFileDescriptor.MODE_READ_ONLY).use {
        refused<IOException>("Failed to load asset path $it from fd ${it.fd}") { pm.parseAndroidManifest(it, read) }
      }
    } finally {
      junk.delete()
    }
  }

  /** The default engine takes any installer, which a test can then ask for. */
  @Test
  @Suppress("DEPRECATION")
  fun onlyAnInstallerNamesOne() {
    assumeTrue(Build.FINGERPRINT.startsWith("apksim/standalone/"))
    refused<IllegalArgumentException>("Unknown target package: $none") { pm.setInstallerPackageName(none, null) }
    refused<IllegalArgumentException>("Unknown installer package: $none") { pm.setInstallerPackageName(own, none) }
    refused<SecurityException>("Neither user ${Process.myUid()} nor current process has android.permission.INSTALL_PACKAGES") {
      pm.setInstallerPackageName(own, own)
    }
    assertNull(pm.getInstallerPackageName(own))
  }
}
