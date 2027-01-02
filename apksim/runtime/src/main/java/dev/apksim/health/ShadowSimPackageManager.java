package dev.apksim.health;

import android.app.ApplicationPackageManager;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.SharedLibraryInfo;
import android.content.pm.Signature;
import android.content.pm.SigningDetails;
import android.content.pm.SigningInfo;
import android.content.pm.VersionedPackage;
import android.os.Process;
import dev.apksim.InstallState;
import dev.apksim.PermissionTable;
import dev.apksim.PlatformPackage;
import dev.apksim.SystemLibraries;
import dev.apksim.serve.ApkSigners;
import java.nio.file.Path;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadows.ShadowApplicationPackageManager;

/**
 * The app's own PackageInfo says which of its permissions are granted (REQUESTED_PERMISSION_GRANTED), as the
 * granted set the app's checkSelfPermission reads. Robolectric keeps the two apart: grants (ShadowApplication's, which
 * the permission prompt, {@code permission grant}, {@code pm grant} and {@code --permissions grant} change) never
 * reached the PackageInfo flags, and AndroidX's HealthConnectClient reads exactly those for
 * {@code getGrantedPermissions()} on API 34+, so an app that had been granted everything still saw nothing granted.
 * {@code PackageManager.checkPermission} of the app's own package answers from that set too (Robolectric: granted,
 * whatever the manifest asks for). It also stamps the app's install
 * times ({@link #stampInstallTime}) and populates the app's own signing certificates lazily from its APK for
 * {@code GET_SIGNATURES}, {@code GET_SIGNING_CERTIFICATES} and {@code hasSigningCertificate} (issue 800).
 * The manifest's {@code <property>} elements are {@link dev.apksim.ManifestProperties}'s.
 */
@Implements(value = ApplicationPackageManager.class, isInAndroidSdk = false)
public class ShadowSimPackageManager extends ShadowApplicationPackageManager {
  private record CachedSigners(String apkPath, SigningDetails details) {}
  private static volatile CachedSigners cachedSigners;
  private static final dev.apksim.PerApk<SigningDetails> PEER_SIGNERS = new dev.apksim.PerApk<>(apk -> loadSigningDetails(apk.toString()));
  /** The one asked: in Application.attachBaseContext the application has none of its own yet. */
  @RealObject private ApplicationPackageManager self;

  /** The app's Application, or null until super.attachBaseContext has given it a context: before that it answers nothing. */
  private static android.app.Application application() {
    android.app.Application app = RuntimeEnvironment.getApplication();
    return app == null || app.getBaseContext() == null ? null : app;
  }

  private static String ownPackage() {
    android.app.Application app = application();
    return app != null ? app.getPackageName() : android.app.ActivityThread.currentPackageName();
  }

  /** The system refuses a class the app's manifest lacks. Robolectric keeps a state for any name. */
  @Implementation
  @Override
  protected void setComponentEnabledSetting(android.content.ComponentName component, int state, int flags) {
    if (component.getPackageName().equals(ownPackage()) && !declared(component)) {
      throw new IllegalArgumentException("Component class " + component.getClassName() + " does not exist in " + component.getPackageName());
    }
    super.setComponentEnabledSetting(component, state, flags);
  }

  private boolean declared(android.content.ComponentName component) {
    PackageInfo all;
    try {
      all = super.getPackageInfo(component.getPackageName(), PackageManager.GET_ACTIVITIES | PackageManager.GET_RECEIVERS
          | PackageManager.GET_SERVICES | PackageManager.GET_PROVIDERS | PackageManager.MATCH_DISABLED_COMPONENTS);
    } catch (PackageManager.NameNotFoundException e) {
      return true; // before the package is installed here: super's to answer
    }
    for (android.content.pm.ComponentInfo[] kind : new android.content.pm.ComponentInfo[][] {all.activities, all.receivers, all.services, all.providers}) {
      if (kind != null) for (android.content.pm.ComponentInfo info : kind) if (component.getClassName().equals(info.name)) return true;
    }
    return false;
  }

  @Implementation
  @Override
  protected PackageInfo getPackageInfo(String packageName, int flags) throws PackageManager.NameNotFoundException {
    if (isPlatform(packageName)) return platform(flags);
    syncPackageInfo(packageName);
    PackageInfo pi = super.getPackageInfo(packageName, flags);
    applySignatures(packageName, Integer.toUnsignedLong(flags), pi);
    return asked(pi, flags);
  }

  @Implementation
  @Override
  public java.util.List<PackageInfo> getInstalledPackages(int flags) {
    return listed(super.getInstalledPackages(flags), Integer.toUnsignedLong(flags));
  }

  @Implementation(minSdk = 33)
  @Override
  protected java.util.List<PackageInfo> getInstalledPackages(
      @org.robolectric.annotation.ClassName("android.content.pm.PackageManager$PackageInfoFlags") Object flags) {
    return listed(super.getInstalledPackages(flags), ((PackageManager.PackageInfoFlags) flags).getValue());
  }

  private java.util.List<PackageInfo> listed(java.util.List<PackageInfo> all, long flags) {
    for (PackageInfo pi : all) {
      applySignatures(pi.packageName, flags, pi);
      asked(pi, flags);
    }
    if (isPlatform(PlatformPackage.NAME) && all.stream().noneMatch(pi -> PlatformPackage.NAME.equals(pi.packageName))) {
      try {
        var withSystem = new java.util.ArrayList<>(all);
        withSystem.add(platform((int) flags));
        return withSystem;
      } catch (PackageManager.NameNotFoundException ignored) {}
    }
    return all;
  }

  @Implementation
  @Override
  protected java.util.List<android.content.pm.ApplicationInfo> getInstalledApplications(int flags) {
    return applications(super.getInstalledApplications(flags), flags);
  }

  @Implementation(minSdk = 33)
  @Override
  protected java.util.List<android.content.pm.ApplicationInfo> getInstalledApplications(
      @org.robolectric.annotation.ClassName("android.content.pm.PackageManager$ApplicationInfoFlags") Object flags) {
    return applications(super.getInstalledApplications(flags), (int) ((PackageManager.ApplicationInfoFlags) flags).getValue());
  }

  private java.util.List<android.content.pm.ApplicationInfo> applications(java.util.List<android.content.pm.ApplicationInfo> all, int flags) {
    if (isPlatform(PlatformPackage.NAME) && all.stream().noneMatch(app -> PlatformPackage.NAME.equals(app.packageName))) {
      try {
        var withSystem = new java.util.ArrayList<>(all);
        withSystem.add(platform(flags).applicationInfo);
        return withSystem;
      } catch (PackageManager.NameNotFoundException ignored) {}
    }
    return all;
  }

  private static final int MATCH_FACTORY_ONLY = 0x200000; // hidden in PackageManager
  private static final int INET_GID = 3003; // android.os.Process.INET_GID, hidden

  /**
   * PackageInfo.gids is null unless GET_GIDS asks for it; Robolectric parses packages with every flag and answers with
   * them always. Obtainium's list of apps fails on one that is not null. Asked for, they are the group of android.permission.INTERNET
   * or none, as with ART; Robolectric says 0, root's, which no app has. Each answer is a copy, but for MATCH_FACTORY_ONLY,
   * which has the stored object: left as it is.
   */
  private static PackageInfo asked(PackageInfo pi, long flags) {
    if (pi == null || (flags & MATCH_FACTORY_ONLY) != 0) return pi;
    // Robolectric does so for the components.
    if ((flags & PackageManager.GET_META_DATA) == 0 && pi.permissions != null) {
      for (android.content.pm.PermissionInfo each : pi.permissions) each.metaData = null;
    }
    if ((flags & PackageManager.GET_GIDS) == 0) pi.gids = null;
    else if (java.util.Arrays.equals(pi.gids, new int[] {0})) {
      boolean internet = pi.requestedPermissions != null
          && java.util.Arrays.asList(pi.requestedPermissions).contains(android.Manifest.permission.INTERNET);
      pi.gids = internet ? new int[] {INET_GID} : new int[0];
    }
    return pi;
  }

  @Implementation
  @Override
  protected int checkPermission(String permission, String packageName) {
    android.app.Application app = application();
    if (app != null && packageName != null) {
      if (app.getPackageName().equals(packageName)) {
        return app.checkPermission(permission, Process.myPid(), Process.myUid());
      }
      if (dev.apksim.DesktopIpc.active && dev.apksim.DesktopIpc.hasPackage(packageName)) {
        int uid = dev.apksim.DesktopIpc.uidOf(packageName);
        if (uid >= 0) return app.checkPermission(permission, Process.myPid(), uid);
      }
    }
    return super.checkPermission(permission, packageName);
  }

  @Implementation(minSdk = 33)
  @Override
  protected PackageInfo getPackageInfo(
      String packageName,
      @org.robolectric.annotation.ClassName("android.content.pm.PackageManager$PackageInfoFlags") Object flags)
      throws PackageManager.NameNotFoundException {
    long flagBits = flags instanceof PackageManager.PackageInfoFlags pif ? pif.getValue() : 0L;
    if (isPlatform(packageName)) return platform((int) flagBits);
    syncPackageInfo(packageName);
    PackageInfo pi = super.getPackageInfo(packageName, flags);
    applySignatures(packageName, flagBits, pi);
    return asked(pi, flagBits);
  }

  // The package "android", the system itself, which Robolectric does not have (issue 1818).

  /** Unless a test installed a package with that name. */
  private boolean isPlatform(String packageName) {
    return PlatformPackage.NAME.equals(packageName) && getInternalMutablePackageInfo(packageName) == null;
  }

  /** The framework reads its own manifest, each time it is asked: about 10 ms. The rest is what the system adds to it when it starts. */
  private PackageInfo platform(int flags) throws PackageManager.NameNotFoundException {
    PackageInfo info;
    try {
      info = self.getPackageArchiveInfo(InstallState.frameworkJar().toString(), flags & ~(PackageManager.GET_SIGNATURES | PackageManager.GET_SIGNING_CERTIFICATES));
    } catch (java.net.URISyntaxException e) {
      info = null;
    }
    if (info == null) throw new PackageManager.NameNotFoundException(PlatformPackage.NAME);
    android.content.pm.ApplicationInfo app = info.applicationInfo;
    app.uid = PlatformPackage.UID;
    app.flags |= PlatformPackage.FLAGS;
    app.scanSourceDir = app.scanPublicSourceDir = app.sourceDir = app.publicSourceDir = PlatformPackage.APK;
    app.dataDir = PlatformPackage.DATA;
    app.deviceProtectedDataDir = app.credentialProtectedDataDir = null;
    if (info.permissions != null) for (android.content.pm.PermissionInfo each : info.permissions) each.flags |= PermissionTable.INSTALLED;
    if ((flags & PackageManager.GET_SIGNATURES) != 0) info.signatures = platformSigner().getSignatures();
    if ((flags & PackageManager.GET_SIGNING_CERTIFICATES) != 0) info.signingInfo = new SigningInfo(platformSigner());
    return info;
  }

  private static SigningDetails platformSigner() {
    try {
      return new SigningDetails(new Signature[] {new Signature(PlatformPackage.certificate())}, PlatformPackage.SCHEME);
    } catch (java.security.cert.CertificateException e) {
      throw new IllegalStateException(e);
    }
  }

  /** Robolectric's other calls for the uid of a package come here. */
  @Implementation
  @Override
  protected int getPackageUid(String packageName, int flags) throws PackageManager.NameNotFoundException {
    return isPlatform(packageName) ? PlatformPackage.UID : super.getPackageUid(packageName, flags);
  }

  /** None for root, as on a phone: Robolectric gives each package whose uid is not known here, in no order. */
  @Implementation
  @Override
  protected String[] getPackagesForUid(int uid) {
    if (uid == Process.ROOT_UID) return null;
    String[] names = super.getPackagesForUid(uid);
    return names == null && uid == PlatformPackage.UID ? new String[] {PlatformPackage.NAME} : names;
  }

  @Implementation
  @Override
  protected String getNameForUid(int uid) {
    if (uid == Process.ROOT_UID) return null;
    String name = super.getNameForUid(uid);
    return name == null && uid == PlatformPackage.UID ? PlatformPackage.UID_NAME : name;
  }

  @Implementation
  @Override
  protected int getApplicationEnabledSetting(String packageName) {
    return isPlatform(packageName) ? PackageManager.COMPONENT_ENABLED_STATE_DEFAULT : super.getApplicationEnabledSetting(packageName);
  }

  @Implementation
  @Override
  protected boolean isPackageSuspended(String packageName) throws PackageManager.NameNotFoundException {
    return !isPlatform(packageName) && super.isPackageSuspended(packageName);
  }

  /** Robolectric says that any two uids match. Packages that share one are signed alike. */
  @Implementation
  @Override
  protected int checkSignatures(int uid1, int uid2) {
    String[] first = getPackagesForUid(uid1), second = getPackagesForUid(uid2);
    return first == null || second == null ? PackageManager.SIGNATURE_UNKNOWN_PACKAGE : checkSignatures(first[0], second[0]);
  }

  /** Robolectric gives what it stores, whatever the flags. */
  @Implementation
  @Override
  protected java.util.List<PackageInfo> getPackagesHoldingPermissions(String[] permissions, int flags) {
    java.util.List<PackageInfo> found = new java.util.ArrayList<>();
    for (PackageInfo each : super.getPackagesHoldingPermissions(permissions, flags)) {
      try {
        found.add(getPackageInfo(each.packageName, flags));
      } catch (PackageManager.NameNotFoundException e) {
        // one that these flags leave out
      }
    }
    return found;
  }

  // API 33 gave each call that takes flags a second form with a type of their own. The framework's int form goes through
  // it; Robolectric has both forms of some calls and only the int one of these, so the other reached its IPackageManager,
  // which throws (issue 1767). Flags that do not fit an int mean nothing to any of them.

  @Implementation(minSdk = 33)
  protected android.content.pm.ActivityInfo getActivityInfo(android.content.ComponentName component,
      PackageManager.ComponentInfoFlags flags) throws PackageManager.NameNotFoundException {
    return getActivityInfo(component, (int) flags.getValue());
  }

  @Implementation(minSdk = 33)
  protected android.content.pm.ProviderInfo getProviderInfo(android.content.ComponentName component,
      PackageManager.ComponentInfoFlags flags) throws PackageManager.NameNotFoundException {
    return getProviderInfo(component, (int) flags.getValue());
  }

  @Implementation(minSdk = 33)
  protected android.content.pm.ProviderInfo resolveContentProvider(String authority, PackageManager.ComponentInfoFlags flags) {
    return resolveContentProvider(authority, (int) flags.getValue());
  }

  @Implementation(minSdk = 33)
  protected java.util.List<android.content.pm.ProviderInfo> queryContentProviders(String process, int uid,
      PackageManager.ComponentInfoFlags flags) {
    return queryContentProviders(process, uid, (int) flags.getValue());
  }

  @Implementation(minSdk = 33)
  protected java.util.List<android.content.pm.ResolveInfo> queryIntentContentProviders(android.content.Intent intent,
      PackageManager.ResolveInfoFlags flags) {
    return queryIntentContentProviders(intent, (int) flags.getValue());
  }

  @Implementation(minSdk = 33)
  protected java.util.List<android.content.pm.ResolveInfo> queryIntentActivityOptions(android.content.ComponentName caller,
      java.util.List<android.content.Intent> specifics, android.content.Intent intent, PackageManager.ResolveInfoFlags flags) {
    return queryIntentActivityOptions(caller, specifics == null ? null : specifics.toArray(new android.content.Intent[0]), intent,
        (int) flags.getValue());
  }

  @Implementation(minSdk = 33)
  protected int[] getPackageGids(String packageName, PackageManager.PackageInfoFlags flags) throws PackageManager.NameNotFoundException {
    return getPackageGids(packageName, (int) flags.getValue());
  }

  @Implementation(minSdk = 33)
  protected java.util.List<PackageInfo> getPackagesHoldingPermissions(String[] permissions, PackageManager.PackageInfoFlags flags) {
    return getPackagesHoldingPermissions(permissions, (int) flags.getValue());
  }

  @Implementation
  @Override
  protected String[] getSystemSharedLibraryNames() {
    return dev.apksim.SystemLibraries.names();
  }

  /** The framework's getSharedLibraries come here, with an int too. */
  @Implementation(minSdk = 33)
  protected java.util.List<SharedLibraryInfo> getSharedLibrariesAsUser(PackageManager.PackageInfoFlags flags, int userId) {
    return libraries();
  }

  @Implementation(minSdk = 33)
  protected java.util.List<SharedLibraryInfo> getDeclaredSharedLibraries(String packageName, PackageManager.PackageInfoFlags flags) {
    android.app.Application app = application();
    if (app == null || app.checkSelfPermission(SystemLibraries.PERMISSION) != PackageManager.PERMISSION_GRANTED) {
      throw new SecurityException(SystemLibraries.refusal(Process.myUid()));
    }
    return java.util.Objects.requireNonNull(packageName, "packageName cannot be null").equals("android") ? libraries() : new java.util.ArrayList<>();
  }

  /** The system's shared libraries, each with this app if it uses it. Other packages are not looked at. */
  private java.util.List<SharedLibraryInfo> libraries() {
    java.util.Set<String> used = java.util.Set.of();
    VersionedPackage own = null;
    try {
      PackageInfo info = self.getPackageInfo(ownPackage(), 0);
      own = new VersionedPackage(info.packageName, info.getLongVersionCode());
      Path apk = info.applicationInfo.sourceDir == null ? null : Path.of(info.applicationInfo.sourceDir);
      if (apk != null && java.nio.file.Files.isRegularFile(apk)) {
        used = SystemLibraries.used(SystemLibraries.declared(apk), info.applicationInfo.targetSdkVersion);
      }
    } catch (PackageManager.NameNotFoundException e) {
      // Before the app is installed here: it uses none yet.
    }
    java.util.List<SharedLibraryInfo> out = new java.util.ArrayList<>();
    for (SystemLibraries.Library library : SystemLibraries.ALL) {
      java.util.List<SharedLibraryInfo> needs = null;
      for (SystemLibraries.Library other : SystemLibraries.ALL) {
        if (!library.needs().contains(other.name())) continue;
        if (needs == null) needs = new java.util.ArrayList<>();
        needs.add(library(other, null, null));
      }
      out.add(library(library, used.contains(library.name()) ? java.util.List.of(own) : null, needs));
    }
    return out;
  }

  private static SharedLibraryInfo library(SystemLibraries.Library library, java.util.List<VersionedPackage> dependents,
      java.util.List<SharedLibraryInfo> needs) {
    return new SharedLibraryInfo(library.path(), null, null, library.name(), SharedLibraryInfo.VERSION_UNDEFINED,
        SharedLibraryInfo.TYPE_BUILTIN, new VersionedPackage("android", 0L), dependents, needs, false);
  }

  /** Its int form comes here too. The version chooses among those of a static shared library, and there is none here. */
  @Implementation(minSdk = 33)
  protected PackageInfo getPackageInfo(android.content.pm.VersionedPackage wanted, PackageManager.PackageInfoFlags flags)
      throws PackageManager.NameNotFoundException {
    return getPackageInfo(wanted.getPackageName(), flags);
  }

  /**
   * The enabled providers of [process] and [uid], or every one without a process, by initOrder as an app's own are
   * created. Robolectric answers null, which the framework never does.
   */
  @Implementation
  @Override
  protected java.util.List<android.content.pm.ProviderInfo> queryContentProviders(String process, int uid, int flags) {
    java.util.List<android.content.pm.ProviderInfo> found = new java.util.ArrayList<>();
    for (PackageInfo pi : getInstalledPackages(flags | PackageManager.GET_PROVIDERS)) {
      if (pi.providers == null) continue;
      int owner = pi.packageName.equals(ownPackage()) ? Process.myUid() : pi.applicationInfo == null ? -1 : pi.applicationInfo.uid;
      for (android.content.pm.ProviderInfo info : pi.providers) {
        if (process == null || process.equals(info.processName) && owner == uid) found.add(info);
      }
    }
    found.sort((a, b) -> Integer.compare(b.initOrder, a.initOrder));
    return found;
  }

  /**
   * What answers each of [specifics], then the others that [intent] finds, without [caller]. Robolectric answers null.
   * Not done: the system also leaves out an activity whose filter has an action that an earlier one's has.
   */
  @Implementation
  @Override
  protected java.util.List<android.content.pm.ResolveInfo> queryIntentActivityOptions(android.content.ComponentName caller,
      android.content.Intent[] specifics, android.content.Intent intent, int flags) {
    java.util.List<android.content.pm.ResolveInfo> found = new java.util.ArrayList<>(self.queryIntentActivities(intent, flags));
    int first = 0;
    for (int i = 0; specifics != null && i < specifics.length; i++) {
      android.content.pm.ResolveInfo one = specifics[i] == null ? null : self.resolveActivity(specifics[i], flags);
      if (one == null) continue;
      android.content.ComponentName name = one.getComponentInfo().getComponentName();
      for (int j = found.size() - 1; j >= first; j--) {
        if (found.get(j).getComponentInfo().getComponentName().equals(name)) found.remove(j);
      }
      one.specificIndex = i;
      found.add(first++, one);
    }
    found.removeIf(info -> info.getComponentInfo().getComponentName().equals(caller));
    return found;
  }

  /** The ids PackageInfo has with GET_GIDS. Robolectric answers none, for a package that is not installed too. */
  @Implementation
  @Override
  protected int[] getPackageGids(String packageName, int flags) throws PackageManager.NameNotFoundException {
    int[] gids = getPackageInfo(packageName, flags | PackageManager.GET_GIDS).gids;
    return gids == null ? new int[0] : gids;
  }

  @Implementation
  @Override
  protected int[] getPackageGids(String packageName) throws PackageManager.NameNotFoundException {
    return getPackageGids(packageName, 0);
  }

  /**
   * The package that runs ads SDKs apart from their app, as Google's images name it: ActivityThread asks for it when it
   * launches an activity itself (a tab's, inside a TabActivity), and Robolectric's IPackageManager answers no such call.
   */
  @Implementation(minSdk = 33)
  protected String getSdkSandboxPackageName() {
    return "com.google.android.sdksandbox";
  }

  /**
   * Who installed a package nothing was said about: adb did, so the shell started it and no installer is named, as
   * `adb install` leaves it (Robolectric: NameNotFoundException, "not installed", the app's own package too). One given
   * by setInstallerPackageName is named. What a test set (ShadowPackageManager.setInstallSourceInfo) wins, and a
   * package that is not installed still throws.
   */
  @Implementation(minSdk = 30)
  @Override
  protected @org.robolectric.annotation.ClassName("android.content.pm.InstallSourceInfo") Object getInstallSourceInfo(
      String packageName) throws PackageManager.NameNotFoundException {
    if (isPlatform(packageName)) { // nobody installed it
      return new android.content.pm.InstallSourceInfo(null, null, null, null, null, android.content.pm.PackageInstaller.PACKAGE_SOURCE_UNSPECIFIED);
    }
    java.util.Map<String, Object> set = org.robolectric.util.ReflectionHelpers.getStaticField(
        org.robolectric.shadows.ShadowPackageManager.class, "packageInstallSourceInfoMap");
    if (set.containsKey(packageName) || getInternalMutablePackageInfo(packageName) == null) {
      return super.getInstallSourceInfo(packageName);
    }
    return new android.content.pm.InstallSourceInfo("com.android.shell", null, null, installer(packageName), null,
        android.content.pm.PackageInstaller.PACKAGE_SOURCE_OTHER);
  }

  /** The same for the deprecated getter: null for an installed package nobody named an installer of. */
  @Implementation
  @Override
  protected String getInstallerPackageName(String packageName) {
    if (isPlatform(packageName) || installer(packageName) == null && getInternalMutablePackageInfo(packageName) != null) return null;
    return super.getInstallerPackageName(packageName);
  }

  private static String installer(String packageName) {
    java.util.Map<String, String> set = org.robolectric.util.ReflectionHelpers.getStaticField(
        org.robolectric.shadows.ShadowPackageManager.class, "packageInstallerMap");
    return set.get(packageName);
  }

  /**
   * An app's icon, its own drawable or the system's default one, unless a test set one (setApplicationIcon).
   * Robolectric answers only what was set: NameNotFoundException or null for every other package, the app's own too,
   * so an app that shows its icon, or lists the installed ones, got none.
   */
  @Implementation
  @Override
  protected android.graphics.drawable.Drawable getApplicationIcon(android.content.pm.ApplicationInfo info)
      throws PackageManager.NameNotFoundException {
    java.util.Map<String, android.graphics.drawable.Drawable> set = org.robolectric.util.ReflectionHelpers.getStaticField(
        org.robolectric.shadows.ShadowPackageManager.class, "applicationIcons");
    android.graphics.drawable.Drawable icon = set.get(info.packageName);
    return icon != null ? icon : info.loadIcon(self);
  }

  @Implementation
  @Override
  protected android.graphics.drawable.Drawable getApplicationIcon(String packageName) throws PackageManager.NameNotFoundException {
    return getApplicationIcon(getApplicationInfo(packageName, 0));
  }

  private static volatile byte[] cookie = new byte[0];

  /** An app that is not an instant one has a cookie too. This one is gone at the next launch. */
  @Implementation
  protected byte[] getInstantAppCookie() {
    return cookie.clone();
  }

  @Implementation
  protected void updateInstantAppCookie(byte[] to) {
    int max = self.getInstantAppCookieMaxBytes();
    if (to != null && to.length > max) throw new IllegalArgumentException("instant cookie longer than " + max);
    cookie = to == null ? new byte[0] : to.clone();
  }

  @Implementation
  protected boolean setInstantAppCookie(byte[] to) {
    if (to != null && to.length > self.getInstantAppCookieMaxBytes()) return false;
    updateInstantAppCookie(to);
    return true;
  }

  /** Null unless a test suspended the app with extras (setPackagesSuspended); Robolectric's IPackageManager throws here too. */
  @Implementation(minSdk = 28)
  protected android.os.Bundle getSuspendedPackageAppExtras() {
    PackageSetting own = getPackageSetting(ownPackage());
    android.os.PersistableBundle extras = own == null ? null : own.getSuspendedAppExtras();
    return extras == null ? null : new android.os.Bundle(extras);
  }

  // The rest of the public calls that reached Robolectric's IPackageManager, which throws (issue 1794). What the system says
  // is from ComputerEngine, PackageManagerService and PackageArchiver of android-17.0.0_r1. PackageManagerCallsTest finds the next.

  /** An installed package that this app sees, or null. */
  private android.content.pm.ApplicationInfo installed(String packageName) {
    try {
      return self.getApplicationInfo(java.util.Objects.requireNonNull(packageName), 0);
    } catch (PackageManager.NameNotFoundException e) {
      return null;
    }
  }

  private android.content.pm.ApplicationInfo target(String packageName, String unknown) {
    android.content.pm.ApplicationInfo info = installed(packageName);
    if (info == null) throw new IllegalArgumentException(unknown + packageName);
    return info;
  }

  @Implementation(minSdk = 33)
  protected boolean canPackageQuery(String source, String target) throws PackageManager.NameNotFoundException {
    return canPackageQuery(source, new String[] {java.util.Objects.requireNonNull(target)})[0];
  }

  /**
   * This app sees what it is shown, and another with a target below 30 sees all. What a later one sees is not known here, as its
   * {@code <queries>} are not read, so that stays unsupported.
   */
  @Implementation(minSdk = 34)
  protected boolean[] canPackageQuery(String source, String[] targets) throws PackageManager.NameNotFoundException {
    android.content.pm.ApplicationInfo from = installed(source);
    boolean known = from != null;
    for (String target : targets) known &= installed(target) != null;
    if (!known) {
      throw new PackageManager.NameNotFoundException("Package(s) " + source + " and/or " + java.util.Arrays.toString(targets) + " not found.");
    }
    boolean[] seen = new boolean[targets.length];
    for (int i = 0; i < targets.length; i++) {
      seen[i] = source.equals(ownPackage()) || source.equals(targets[i]) || from.targetSdkVersion < 30;
      if (!seen[i]) throw new UnsupportedOperationException("sorry, not supporting canPackageQuery for another app (" + source + ") yet!");
    }
    return seen;
  }

  @Implementation(minSdk = 31)
  protected int getTargetSdkVersion(String packageName) throws PackageManager.NameNotFoundException {
    return self.getApplicationInfo(packageName, 0).targetSdkVersion;
  }

  @Implementation(minSdk = 35)
  protected boolean isPackageStopped(String packageName) throws PackageManager.NameNotFoundException {
    return (self.getApplicationInfo(packageName, 0).flags & android.content.pm.ApplicationInfo.FLAG_STOPPED) != 0;
  }

  /** No app here has a uid in the Private Compute Core. */
  @Implementation(minSdk = 37)
  protected int getAppUidForPrivateComputeCoreUid(int uid) {
    return Process.INVALID_UID;
  }

  private static dev.apksim.MimeGroups mimeGroups;

  /** Between tests, which each have the app installed anew. */
  public static void resetSim() {
    synchronized (ShadowSimPackageManager.class) {
      mimeGroups = null;
      addedPermissions = null;
    }
    cookie = new byte[0];
  }

  private static synchronized dev.apksim.MimeGroups mimeGroups() {
    if (mimeGroups == null) {
      mimeGroups = new dev.apksim.MimeGroups(Path.of(application().getApplicationInfo().sourceDir), ownPackage(), component -> {
        for (String kind : new String[] {"activityFilters", "serviceFilters", "receiverFilters", "providerFilters"}) {
          java.util.Map<android.content.ComponentName, java.util.List<android.content.IntentFilter>> all =
              org.robolectric.util.ReflectionHelpers.getStaticField(org.robolectric.shadows.ShadowPackageManager.class, kind);
          if (all.containsKey(component)) return all.get(component);
        }
        return java.util.List.of();
      });
    }
    return mimeGroups;
  }

  @Implementation(minSdk = 30)
  protected java.util.Set<String> getMimeGroup(String group) {
    java.util.Set<String> types = mimeGroups().get(group);
    if (types == null) throw new IllegalArgumentException("Unknown MIME group " + group + " for package " + ownPackage());
    return new android.util.ArraySet<>(types);
  }

  @Implementation(minSdk = 30)
  protected void setMimeGroup(String group, java.util.Set<String> types) {
    for (String type : types) {
      if (type.length() > 255) throw new IllegalArgumentException("MIME type length exceeds 255 characters");
    }
    if (getMimeGroup(group).equals(types)) return;
    if (types.size() > 500) {
      throw new IllegalStateException("Max limit on MIME types for MIME group " + group + " exceeded for package " + ownPackage());
    }
    mimeGroups().set(group, types);
  }

  @Implementation(minSdk = 31)
  protected void requestChecksums(String packageName, boolean includeSplits, int required,
      java.util.List<java.security.cert.Certificate> trustedInstallers, PackageManager.OnChecksumsReadyListener listener)
      throws java.security.cert.CertificateEncodingException, PackageManager.NameNotFoundException {
    java.util.Objects.requireNonNull(packageName);
    java.util.Objects.requireNonNull(listener);
    if (trustedInstallers != PackageManager.TRUST_ALL && trustedInstallers != PackageManager.TRUST_NONE) {
      if (trustedInstallers.isEmpty()) {
        throw new IllegalArgumentException("trustedInstallers has to be one of TRUST_ALL/TRUST_NONE or a non-empty list of certificates.");
      }
      for (java.security.cert.Certificate each : trustedInstallers) each.getEncoded();
    }
    android.content.pm.ApplicationInfo info = self.getApplicationInfo(packageName, 0);
    java.util.Map<String, String> files = new java.util.LinkedHashMap<>();
    files.put(null, info.sourceDir);
    for (int i = 0; includeSplits && info.splitNames != null && i < info.splitNames.length; i++) {
      files.put(info.splitNames[i], info.splitSourceDirs[i]);
    }
    Thread thread = new Thread(() -> {
      java.util.List<android.content.pm.ApkChecksum> found = new java.util.ArrayList<>();
      files.forEach((split, file) -> {
        try {
          if (file != null) { // null for a package apksim stands in for
            dev.apksim.ApkDigests.of(Path.of(file), required, android.os.Build.VERSION.SDK_INT)
                .forEach((type, value) -> found.add(new android.content.pm.ApkChecksum(split, type, value)));
          }
        } catch (java.io.IOException | RuntimeException e) {
          System.err.println("[apksim] checksums of " + file + ": " + e); // the system leaves the file out too
        }
      });
      listener.onChecksumsReady(found);
    }, "apksim-checksums");
    thread.setDaemon(true);
    thread.start();
  }

  @Implementation
  protected void setApplicationCategoryHint(String packageName, int category) {
    target(packageName, "Unknown target package ");
    if (!ownPackage().equals(installer(packageName))) {
      throw new IllegalArgumentException("Calling package " + ownPackage() + " is not installer for " + packageName);
    }
    getInternalMutablePackageInfo(packageName).applicationInfo.category = category;
  }

  private java.util.List<android.content.pm.ResolveInfo> mainActivities(String packageName) {
    return self.queryIntentActivities(new android.content.Intent(android.content.Intent.ACTION_MAIN)
        .addCategory(android.content.Intent.CATEGORY_LAUNCHER).setPackage(packageName), 0);
  }

  /** What a store installed that can bring the app back. What adb installed has no installer, so it cannot be. */
  @Implementation(minSdk = 35)
  protected boolean isAppArchivable(String packageName) throws PackageManager.NameNotFoundException {
    android.content.pm.ApplicationInfo info = installed(packageName);
    if (info == null) throw new PackageManager.NameNotFoundException("Package " + packageName + " not found.");
    int system = android.content.pm.ApplicationInfo.FLAG_SYSTEM | android.content.pm.ApplicationInfo.FLAG_UPDATED_SYSTEM_APP;
    String installer = installer(packageName);
    return (info.flags & system) == 0 && installer != null && !self.queryBroadcastReceivers(
        new android.content.Intent(android.content.Intent.ACTION_UNARCHIVE_PACKAGE).setPackage(installer), 0).isEmpty()
        && !mainActivities(packageName).isEmpty();
  }

  /** What an archive of the package would keep, of one that is installed too. */
  @Implementation(minSdk = 35)
  protected android.content.pm.ArchivedPackageInfo getArchivedPackage(String packageName) {
    if (installed(packageName) == null) return null;
    java.util.List<android.content.pm.ArchivedActivityInfo> activities = new java.util.ArrayList<>();
    int size = RuntimeEnvironment.getApplication().getSystemService(android.app.ActivityManager.class).getLauncherLargeIconSize();
    for (android.content.pm.ResolveInfo each : mainActivities(packageName)) {
      android.content.pm.ActivityInfo info = each.activityInfo;
      android.content.pm.ArchivedActivityInfo one =
          new android.content.pm.ArchivedActivityInfo(info.loadLabel(self).toString(), info.getComponentName());
      if (info.getIconResource() != 0) {
        one.setIcon(new android.graphics.drawable.BitmapDrawable(null,
            android.content.pm.ArchivedActivityInfo.drawableToBitmap(info.loadIcon(self), size)));
      }
      activities.add(one);
    }
    if (activities.isEmpty()) throw new IllegalArgumentException("Package does not have a main activity");
    PackageInfo info;
    try {
      info = self.getPackageInfo(packageName, PackageManager.GET_SIGNING_CERTIFICATES);
    } catch (PackageManager.NameNotFoundException e) {
      return null;
    }
    SigningInfo signers = info.signingInfo == null ? new SigningInfo(SigningDetails.UNKNOWN) : info.signingInfo;
    return new android.content.pm.ArchivedPackageInfo(packageName, signers, activities)
        .setVersionCode(info.versionCode)
        .setVersionCodeMajor(info.versionCodeMajor)
        .setTargetSdkVersion(info.applicationInfo.targetSdkVersion)
        .setDefaultToDeviceProtectedStorage(String.valueOf(info.applicationInfo.isDefaultToDeviceProtectedStorage()))
        .setRequestLegacyExternalStorage(String.valueOf(info.applicationInfo.hasRequestedLegacyExternalStorage()))
        .setUserDataFragile(String.valueOf(info.applicationInfo.hasFragileUserData()));
  }

  /** It names no activity for a package without one, or one that is not there, and sending it fails then. */
  @Implementation(minSdk = 33)
  protected android.content.IntentSender getLaunchIntentSenderForPackage(String packageName) {
    android.content.Intent intent = new android.content.Intent(android.content.Intent.ACTION_MAIN)
        .addCategory(android.content.Intent.CATEGORY_INFO).setPackage(java.util.Objects.requireNonNull(packageName));
    java.util.List<android.content.pm.ResolveInfo> found = self.queryIntentActivities(intent, 0);
    if (found.isEmpty()) {
      intent.removeCategory(android.content.Intent.CATEGORY_INFO);
      found = self.queryIntentActivities(intent.addCategory(android.content.Intent.CATEGORY_LAUNCHER), 0);
    }
    intent.setFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK);
    if (!found.isEmpty()) intent.setPackage(null).setComponent(found.get(0).activityInfo.getComponentName());
    android.app.PendingIntent made = android.app.PendingIntent.getActivity(
        RuntimeEnvironment.getApplication(), 1, intent, android.app.PendingIntent.FLAG_IMMUTABLE);
    android.content.IntentSender sender = made.getIntentSender();
    if (found.isEmpty()) made.cancel();
    return sender;
  }

  /** No package has an update owner here, and the system returns then. */
  @Implementation(minSdk = 34)
  protected void relinquishUpdateOwnership(String packageName) {
    target(packageName, "Unknown target package: ");
  }

  // Permissions, their groups, instrumentations and APK files (issue 1813). What a test set with Robolectric's own calls
  // (addPermissionInfo, addPermissionGroupInfo, setPackageArchiveInfo) wins.

  private static <T> java.util.Map<String, T> setByTest(String field) {
    return org.robolectric.util.ReflectionHelpers.getStaticField(org.robolectric.shadows.ShadowPackageManager.class, field);
  }

  private static android.content.pm.PermissionInfo platformPermission(PermissionTable.Item item) {
    android.content.pm.PermissionInfo info = new android.content.pm.PermissionInfo();
    describe(info, item);
    info.group = item.group();
    info.descriptionRes = item.description();
    info.flags = item.flags() | PermissionTable.INSTALLED;
    android.app.Application app = application();
    info.protectionLevel = item.level(app == null ? android.os.Build.VERSION.SDK_INT : app.getApplicationInfo().targetSdkVersion);
    return info;
  }

  private static android.content.pm.PermissionGroupInfo platformGroup(PermissionTable.Item item) {
    android.content.pm.PermissionGroupInfo info = new android.content.pm.PermissionGroupInfo();
    describe(info, item);
    info.descriptionRes = item.description();
    info.priority = item.priority();
    info.flags = item.flags();
    return info;
  }

  private static void describe(android.content.pm.PackageItemInfo info, PermissionTable.Item item) {
    info.name = item.name();
    info.packageName = "android";
    info.labelRes = item.label();
    info.icon = item.icon();
  }

  /** Robolectric has no package "android", whose resources name the platform's permissions and the system itself. */
  @Implementation
  @Override
  protected CharSequence getText(String packageName, int id, android.content.pm.ApplicationInfo info) {
    CharSequence text = super.getText(packageName, id, info);
    return text == null && "android".equals(packageName) ? android.content.res.Resources.getSystem().getText(id, null) : text;
  }

  @Implementation
  @Override
  protected android.graphics.drawable.Drawable getDrawable(String packageName, int id, android.content.pm.ApplicationInfo info) {
    android.graphics.drawable.Drawable picture = super.getDrawable(packageName, id, info);
    if (picture != null || !"android".equals(packageName)) return picture;
    try {
      return android.content.res.Resources.getSystem().getDrawable(id, null);
    } catch (android.content.res.Resources.NotFoundException e) {
      return null;
    }
  }

  /** Robolectric has three of the platform's as samples. */
  @Implementation
  @Override
  protected android.content.pm.PermissionInfo getPermissionInfo(String name, int flags) throws PackageManager.NameNotFoundException {
    if (setByTest("extraPermissions").containsKey(name)) return super.getPermissionInfo(name, flags);
    PermissionTable.Item item = InstallState.platformPermissions().permissions.get(name);
    if (item != null) return platformPermission(item);
    android.content.pm.PermissionInfo added = addedPermissions == null ? null : addedPermissions.get(name);
    if (added != null) {
      added = new android.content.pm.PermissionInfo(added);
      if ((flags & PackageManager.GET_META_DATA) == 0) added.metaData = null;
      return added;
    }
    android.content.pm.PermissionInfo info = super.getPermissionInfo(name, flags);
    info.flags |= PermissionTable.INSTALLED;
    return info;
  }

  @Implementation
  @Override
  protected java.util.List<android.content.pm.PermissionGroupInfo> getAllPermissionGroups(int flags) {
    java.util.Map<String, android.content.pm.PermissionGroupInfo> found = new java.util.LinkedHashMap<>();
    InstallState.platformPermissions().groups.forEach((name, item) -> found.put(name, platformGroup(item)));
    for (android.content.pm.PermissionGroupInfo each : super.getAllPermissionGroups(flags)) {
      if (setByTest("permissionGroups").containsKey(each.name)) found.put(each.name, each);
    }
    return new java.util.ArrayList<>(found.values());
  }

  @Implementation
  @Override
  protected android.content.pm.PermissionGroupInfo getPermissionGroupInfo(String name, int flags) throws PackageManager.NameNotFoundException {
    for (android.content.pm.PermissionGroupInfo each : getAllPermissionGroups(flags)) if (each.name.equals(name)) return each;
    throw new PackageManager.NameNotFoundException(name);
  }

  /** Those whose declaration names the group, which for the platform's is not the one that a phone shows them in. */
  @Implementation
  @Override
  protected java.util.List<android.content.pm.PermissionInfo> queryPermissionsByGroup(String group, int flags)
      throws PackageManager.NameNotFoundException {
    if (group != null) getPermissionGroupInfo(group, 0);
    java.util.Set<String> names = new java.util.LinkedHashSet<>(InstallState.platformPermissions().permissions.keySet());
    for (PackageInfo each : self.getInstalledPackages(PackageManager.GET_PERMISSIONS)) {
      if (each.permissions != null) for (android.content.pm.PermissionInfo one : each.permissions) names.add(one.name);
    }
    if (addedPermissions != null) for (android.content.pm.PermissionInfo one : addedPermissions.all()) names.add(one.name);
    names.addAll(setByTest("extraPermissions").keySet());
    java.util.List<android.content.pm.PermissionInfo> found = new java.util.ArrayList<>();
    for (String name : names) {
      android.content.pm.PermissionInfo info = getPermissionInfo(name, flags);
      if (java.util.Objects.equals(info.group, group)) found.add(info);
    }
    return found;
  }

  @Implementation(minSdk = 31)
  @Override
  protected void getPlatformPermissionsForGroup(String group, java.util.concurrent.Executor executor,
      java.util.function.Consumer<java.util.List<String>> callback) {
    java.util.List<String> names = PermissionTable.inGroup(group);
    java.util.Map<String, android.content.pm.PermissionInfo> set = setByTest("extraPermissions");
    set.forEach((name, info) -> {
      names.remove(name);
      if (name.startsWith("android.permission.") && java.util.Objects.equals(info.group, group)) names.add(name);
    });
    executor.execute(() -> callback.accept(names));
  }

  @Implementation(minSdk = 31)
  @Override
  protected void getGroupOfPlatformPermission(String permission, java.util.concurrent.Executor executor,
      java.util.function.Consumer<String> callback) {
    if (setByTest("extraPermissions").containsKey(permission)) super.getGroupOfPlatformPermission(permission, executor, callback);
    else executor.execute(() -> callback.accept(PermissionTable.groupOf(permission)));
  }

  /** What addPermission made. It is gone at the next launch, where a device keeps it. */
  private static volatile PermissionTable.Added<android.content.pm.PermissionInfo> addedPermissions;

  private static synchronized PermissionTable.Added<android.content.pm.PermissionInfo> addedPermissions() {
    if (addedPermissions == null) {
      PermissionTable own;
      try {
        own = InstallState.permissions(Path.of(application().getApplicationInfo().sourceDir));
      } catch (java.io.IOException e) {
        System.err.println("[apksim] the manifest's permissions: " + e);
        own = new PermissionTable(value -> 0);
      }
      addedPermissions = new PermissionTable.Added<>(own, Process.myUid());
    }
    return addedPermissions;
  }

  @Implementation
  @Override
  protected boolean addPermission(android.content.pm.PermissionInfo info) {
    android.content.pm.PermissionInfo made = new android.content.pm.PermissionInfo(info);
    made.packageName = ownPackage();
    made.protectionLevel = PermissionTable.level(info.protectionLevel);
    made.flags |= PermissionTable.INSTALLED;
    return addedPermissions().add(info.name, info.labelRes, info.nonLocalizedLabel, info.nonLocalizedDescription, made);
  }

  @Implementation
  @Override
  protected boolean addPermissionAsync(android.content.pm.PermissionInfo info) {
    return addPermission(info);
  }

  @Implementation
  @Override
  protected void removePermission(String name) {
    addedPermissions().remove(name);
  }

  @Implementation(minSdk = 29)
  protected java.util.Set<String> getWhitelistedRestrictedPermissions(String packageName, int lists) {
    PermissionTable.allowlist(packageName, lists, name -> installed(name) != null);
    return new android.util.ArraySet<>();
  }

  @Implementation(minSdk = 29)
  protected boolean addWhitelistedRestrictedPermission(String packageName, String permission, int lists) {
    return changeAllowlist(packageName, permission, lists, true);
  }

  @Implementation(minSdk = 29)
  protected boolean removeWhitelistedRestrictedPermission(String packageName, String permission, int lists) {
    return changeAllowlist(packageName, permission, lists, false);
  }

  private boolean changeAllowlist(String packageName, String permission, int lists, boolean add) {
    PermissionTable.allowlist(packageName, permission, name -> {
      try {
        return new PermissionTable.Item(name, null, 0, 0, getPermissionInfo(name, 0).flags, 0, 0, 0, null);
      } catch (PackageManager.NameNotFoundException e) {
        return null;
      }
    }, lists, add, name -> installed(name) != null);
    return false;
  }

  @Implementation(minSdk = 30)
  protected boolean setAutoRevokeWhitelisted(String packageName, boolean to) {
    throw PermissionTable.autoRevoke(packageName);
  }

  @Implementation(minSdk = 30)
  protected boolean isAutoRevokeWhitelisted(String packageName) {
    throw PermissionTable.autoRevoke(packageName);
  }

  /** The test APK's that is run, and those of adb's: AndroidJUnitRunner reads its own before it parses the command line. */
  @Implementation
  @Override
  protected java.util.List<android.content.pm.InstrumentationInfo> queryInstrumentation(String targetPackage, int flags) {
    java.util.List<Path> apks = new java.util.ArrayList<>(dev.apksim.Packages.instrumentationApks());
    android.app.Application app = application();
    if (app != null && app.getApplicationInfo().sourceDir != null) apks.add(Path.of(app.getApplicationInfo().sourceDir));
    java.util.List<android.content.pm.InstrumentationInfo> found = new java.util.ArrayList<>();
    for (Path apk : apks) {
      PackageInfo info = self.getPackageArchiveInfo(apk.toString(), PackageManager.GET_INSTRUMENTATION | flags & PackageManager.GET_META_DATA);
      if (info == null || info.instrumentation == null) continue;
      for (android.content.pm.InstrumentationInfo each : info.instrumentation) {
        if (targetPackage == null || targetPackage.equals(each.targetPackage)) found.add(each);
      }
    }
    return found;
  }

  @Implementation
  @Override
  protected android.content.pm.InstrumentationInfo getInstrumentationInfo(android.content.ComponentName name, int flags)
      throws PackageManager.NameNotFoundException {
    for (android.content.pm.InstrumentationInfo each : queryInstrumentation(null, flags)) {
      if (name.getPackageName().equals(each.packageName) && name.getClassName().equals(each.name)) return each;
    }
    throw new PackageManager.NameNotFoundException(name.toString());
  }

  /** The framework reads a file that is there. Robolectric has the stored PackageInfo for an installed one, whatever the flags. */
  @Override
  protected PackageInfo getShadowPackageArchiveInfo(String path, int flags) {
    return !setByTest("packageArchiveInfo").containsKey(path) && new java.io.File(path).isFile() ? null
        : super.getShadowPackageArchiveInfo(path, flags);
  }

  /** From a copy, by its path: Robolectric's asset code finds nothing in an open file. */
  @Implementation(minSdk = 37)
  protected <T> T parseAndroidManifest(android.os.ParcelFileDescriptor apk,
      java.util.function.Function<android.content.res.XmlResourceParser, T> parser) throws java.io.IOException {
    java.util.Objects.requireNonNull(apk, "apkFileDescriptor cannot be null");
    java.util.Objects.requireNonNull(parser, "parserFunction cannot be null");
    Path copy = java.nio.file.Files.createTempFile("apksim-", ".apk");
    // Not closed, as that would close the app's. Its position stays too.
    java.nio.channels.FileChannel from = new java.io.FileInputStream(apk.getFileDescriptor()).getChannel();
    try (java.nio.channels.FileChannel to = java.nio.channels.FileChannel.open(copy, java.nio.file.StandardOpenOption.WRITE)) {
      for (long at = 0, n; (n = from.transferTo(at, Long.MAX_VALUE - at, to)) > 0; ) at += n;
      return self.parseAndroidManifest(copy.toFile(), parser);
    } catch (java.io.FileNotFoundException e) {
      throw e;
    } catch (java.io.IOException e) {
      throw new java.io.IOException("Failed to load asset path " + apk + " from fd " + apk.getFd());
    } finally {
      java.nio.file.Files.deleteIfExists(copy);
    }
  }

  // Hidden calls that a device lets any app reach by reflection.

  /** The system's handle of this app's signing keys: a KeySet is only that. */
  private static final android.os.IBinder SIGNING_KEYS = new android.os.Binder();

  @Implementation
  protected android.content.pm.KeySet getSigningKeySet(String packageName) {
    target(java.util.Objects.requireNonNull(packageName), "Unknown package: ");
    if (!packageName.equals(ownPackage())) throw new SecurityException("May not access signing KeySet of other apps.");
    return new android.content.pm.KeySet(SIGNING_KEYS);
  }

  /** The manifest's {@code <key-sets>} are not read, so there is none. */
  @Implementation
  protected android.content.pm.KeySet getKeySetByAlias(String packageName, String alias) {
    java.util.Objects.requireNonNull(alias);
    target(java.util.Objects.requireNonNull(packageName), "Unknown package: ");
    throw new IllegalArgumentException("Unknown KeySet alias: " + alias + ", aliases = {}");
  }

  @Implementation
  protected boolean isSignedBy(String packageName, android.content.pm.KeySet keys) {
    java.util.Objects.requireNonNull(keys);
    target(java.util.Objects.requireNonNull(packageName), "Unknown package: ");
    return keys.getToken() == SIGNING_KEYS && (packageName.equals(ownPackage())
        || self.checkSignatures(ownPackage(), packageName) == PackageManager.SIGNATURE_MATCH);
  }

  @Implementation
  protected boolean isSignedByExactly(String packageName, android.content.pm.KeySet keys) {
    return isSignedBy(packageName, keys);
  }

  /** An ordinary app may not choose what opens an intent, in any form of the call. Robolectric let it. */
  private static void enforcePreferred() {
    application().enforceCallingOrSelfPermission("android.permission.SET_PREFERRED_APPLICATIONS", null);
  }

  @Implementation
  @Override
  public void addPreferredActivity(android.content.IntentFilter filter, int match, android.content.ComponentName[] set,
      android.content.ComponentName activity) {
    enforcePreferred();
    super.addPreferredActivity(filter, match, set, activity);
  }

  @Implementation
  @Override
  protected void replacePreferredActivity(android.content.IntentFilter filter, int match, android.content.ComponentName[] set,
      android.content.ComponentName activity) {
    enforcePreferred();
    super.replacePreferredActivity(filter, match, set, activity);
  }

  @Implementation
  protected void addPreferredActivityAsUser(android.content.IntentFilter filter, int match, android.content.ComponentName[] set,
      android.content.ComponentName activity, int user) {
    addPreferredActivity(filter, match, set, activity);
  }

  @Implementation
  protected void replacePreferredActivityAsUser(android.content.IntentFilter filter, int match, android.content.ComponentName[] set,
      android.content.ComponentName activity, int user) {
    replacePreferredActivity(filter, match, set, activity);
  }

  // There is one user. Robolectric has these with int flags only, where two of them always answer null and one is always empty.
  // Those with a UserHandle come here too.

  @Implementation
  @Override
  protected java.util.List<android.content.pm.ResolveInfo> queryBroadcastReceiversAsUser(android.content.Intent intent, int flags, int user) {
    return self.queryBroadcastReceivers(intent, flags);
  }

  @Implementation(minSdk = 33)
  protected java.util.List<android.content.pm.ResolveInfo> queryBroadcastReceiversAsUser(
      android.content.Intent intent, PackageManager.ResolveInfoFlags flags, int user) {
    return self.queryBroadcastReceivers(intent, (int) flags.getValue());
  }

  @Implementation(minSdk = 33)
  protected java.util.List<android.content.pm.ResolveInfo> queryIntentServicesAsUser(
      android.content.Intent intent, PackageManager.ResolveInfoFlags flags, int user) {
    return self.queryIntentServices(intent, (int) flags.getValue());
  }

  @Implementation
  @Override
  protected java.util.List<android.content.pm.ResolveInfo> queryIntentContentProvidersAsUser(android.content.Intent intent, int flags, int user) {
    return self.queryIntentContentProviders(intent, flags);
  }

  @Implementation(minSdk = 33)
  protected java.util.List<android.content.pm.ResolveInfo> queryIntentContentProvidersAsUser(
      android.content.Intent intent, PackageManager.ResolveInfoFlags flags, int user) {
    return self.queryIntentContentProviders(intent, (int) flags.getValue());
  }

  @Implementation
  @Override
  protected android.content.pm.ProviderInfo resolveContentProviderAsUser(String authority, int flags, int user) {
    return self.resolveContentProvider(authority, flags);
  }

  @Implementation(minSdk = 33)
  protected android.content.pm.ProviderInfo resolveContentProviderAsUser(String authority, PackageManager.ComponentInfoFlags flags, int user) {
    return self.resolveContentProvider(authority, (int) flags.getValue());
  }

  @Implementation(minSdk = 28)
  protected boolean hasSigningCertificate(String packageName, byte[] certificate, int type) {
    if (type != PackageManager.CERT_INPUT_RAW_X509 && type != PackageManager.CERT_INPUT_SHA256) {
      throw new IllegalArgumentException("Unknown certificate type " + type);
    }
    if (packageName == null || certificate == null) return false;
    SigningDetails details = signer(packageName);
    if (details != null) return matchesCertificate(details, certificate, type);
    if (isPlatform(packageName)) return matchesCertificate(platformSigner(), certificate, type);
    PackageInfo info = getInternalMutablePackageInfo(packageName);
    if (info == null) return false;
    if (info.signingInfo != null && info.signingInfo.getSigningDetails() != null) {
      return matchesCertificate(info.signingInfo.getSigningDetails(), certificate, type);
    }
    return false;
  }

  @Implementation(minSdk = 28)
  protected boolean hasSigningCertificate(int uid, byte[] certificate, int type) {
    if (type != PackageManager.CERT_INPUT_RAW_X509 && type != PackageManager.CERT_INPUT_SHA256) {
      throw new IllegalArgumentException("Unknown certificate type " + type);
    }
    if (certificate == null) return false;
    String[] pkgs = getPackagesForUid(uid);
    if (pkgs != null && pkgs.length > 0) {
      for (String pkg : pkgs) {
        if (hasSigningCertificate(pkg, certificate, type)) return true;
      }
      return false;
    }
    android.app.Application app = application();
    int ownUid = app != null && app.getApplicationInfo() != null ? app.getApplicationInfo().uid : Process.myUid();
    if (uid == ownUid || uid == Process.myUid()) {
      return hasSigningCertificate(ownPackage(), certificate, type);
    }
    return false;
  }

  private static boolean matchesCertificate(SigningDetails details, byte[] certificate, int type) {
    return type == PackageManager.CERT_INPUT_RAW_X509
        ? details.hasCertificate(certificate)
        : details.hasSha256Certificate(certificate);
  }

  private void applySignatures(String packageName, long flags, PackageInfo pi) {
    if (pi == null || packageName == null) return;
    boolean wantLegacy = (flags & PackageManager.GET_SIGNATURES) != 0;
    boolean wantInfo = (flags & PackageManager.GET_SIGNING_CERTIFICATES) != 0;
    if (!wantLegacy && !wantInfo) return;
    SigningDetails details = signer(packageName);
    if (details == null) return;
    if (wantLegacy && pi.signatures == null) {
      Signature[] sigs = details.getSignatures();
      if (sigs != null) pi.signatures = sigs.clone();
    }
    if (wantInfo && pi.signingInfo == null) pi.signingInfo = new SigningInfo(details);
  }

  /** Of the app's own APK, or of another package's (a peer's) that has one here, unless it was installed with signatures. */
  private SigningDetails signer(String packageName) {
    if (packageName.equals(ownPackage())) return ownSigningDetails();
    PackageInfo info = getInternalMutablePackageInfo(packageName);
    if (info == null || info.signatures != null || info.signingInfo != null || info.applicationInfo == null) return null;
    String apk = info.applicationInfo.sourceDir;
    return apk != null && new java.io.File(apk).isFile() ? PEER_SIGNERS.of(Path.of(apk)) : null;
  }

  private static SigningDetails ownSigningDetails() {
    String apk = System.getProperty("apksim.apk");
    android.app.Application app = application();
    if ((apk == null || apk.isEmpty()) && app != null && app.getApplicationInfo() != null) {
      apk = app.getApplicationInfo().sourceDir;
    }
    if (apk == null || apk.isEmpty()) return null;
    CachedSigners c = cachedSigners;
    if (c != null && apk.equals(c.apkPath())) return c.details();
    SigningDetails loaded = loadSigningDetails(apk);
    cachedSigners = new CachedSigners(apk, loaded);
    return loaded;
  }

  private static SigningDetails loadSigningDetails(String apkPath) {
    try {
      ApkSigners.Certificates parsed = ApkSigners.certificatesOf(Path.of(apkPath));
      if (parsed == null || parsed.certs().isEmpty()) return null;
      Signature[] sigs = new Signature[parsed.certs().size()];
      for (int i = 0; i < sigs.length; i++) sigs[i] = new Signature(parsed.certs().get(i));
      int version = switch (parsed.scheme()) {
        case "v3" -> SigningInfo.VERSION_SIGNING_BLOCK_V3;
        case "v2" -> SigningInfo.VERSION_SIGNING_BLOCK_V2;
        default -> SigningInfo.VERSION_JAR;
      };
      return new SigningDetails(sigs, version);
    } catch (Exception e) {
      System.err.println("[apksim] APK signing certificates: " + e);
      return null;
    }
  }

  /**
   * Every package that is installed, those apksim makes itself too, is on the internal volume: ApplicationInfo.storageUuid
   * is never null on a device, and Obtainium reads it of each one in the list.
   */
  @Override
  public void addPackage(PackageInfo info, android.content.pm.PackageStats stats) {
    if (info != null && info.applicationInfo != null && info.applicationInfo.storageUuid == null) {
      info.applicationInfo.storageUuid = android.os.storage.StorageManager.UUID_DEFAULT;
    }
    super.addPackage(info, stats);
  }

  /**
   * As after `adb install`: the app's own PackageInfo gets [millis] as firstInstallTime and lastUpdateTime where they are
   * 0 (Robolectric builds it from the manifest with both 0, so an About screen showed 12/31/69; issue 505). Set once, in
   * InstallState, so getInstalledPackages and the other copies of the internal PackageInfo see it too.
   */
  public static void stampInstallTime(android.content.Context app, long millis) {
    stampInstallTime(app, millis, millis);
  }

  public static void stampInstallTime(android.content.Context app, long firstMillis, long updateMillis) {
    PackageInfo info = ((ShadowSimPackageManager) org.robolectric.shadow.api.Shadow.extract(app.getPackageManager()))
        .getInternalMutablePackageInfo(app.getPackageName());
    if (info == null) return;
    // An app updated by `adb install` keeps the time it was first installed (Updates).
    if (info.firstInstallTime == 0) info.firstInstallTime = Long.getLong("apksim.firstInstallTime", firstMillis);
    if (info.lastUpdateTime == 0) info.lastUpdateTime = updateMillis;
  }

  /**
   * The storage folders the package manager answers are the ones the app has. A copy of the ApplicationInfo (an
   * application with {@code <meta-data>}) gets a device's own paths from ApplicationInfo.initForUser, and Robolectric
   * puts only dataDir right: its deviceProtectedDataDir was /data/user_de/0/PACKAGE, which is nowhere on the host.
   */
  public static void shareStorage(android.content.Context app) {
    PackageInfo info = ((ShadowSimPackageManager) org.robolectric.shadow.api.Shadow.extract(app.getPackageManager()))
        .getInternalMutablePackageInfo(app.getPackageName());
    android.content.pm.ApplicationInfo own = app.getApplicationInfo();
    if (info == null || info.applicationInfo == null || info.applicationInfo == own) return;
    info.applicationInfo.dataDir = own.dataDir;
    info.applicationInfo.deviceProtectedDataDir = own.deviceProtectedDataDir;
    info.applicationInfo.credentialProtectedDataDir = own.credentialProtectedDataDir;
  }

  private void syncPackageInfo(String packageName) {
    android.app.Application app = application();
    if (app == null || packageName == null) return;
    int uid;
    if (packageName.equals(app.getPackageName())) {
      uid = Process.myUid();
    } else if (dev.apksim.DesktopIpc.active && dev.apksim.DesktopIpc.hasPackage(packageName)) {
      uid = dev.apksim.DesktopIpc.uidOf(packageName);
      if (uid < 0) return;
    } else {
      return;
    }
    PackageInfo info = getInternalMutablePackageInfo(packageName);
    if (info == null || info.requestedPermissions == null) return;
    if (info.requestedPermissionsFlags == null || info.requestedPermissionsFlags.length != info.requestedPermissions.length) {
      int[] f = new int[info.requestedPermissions.length];
      if (info.requestedPermissionsFlags != null) {
        System.arraycopy(info.requestedPermissionsFlags, 0, f, 0, Math.min(f.length, info.requestedPermissionsFlags.length));
      }
      info.requestedPermissionsFlags = f;
    }
    for (int i = 0; i < info.requestedPermissions.length; i++) {
      String p = info.requestedPermissions[i];
      if (p == null) continue;
      boolean granted = app.checkPermission(p, Process.myPid(), uid) == PackageManager.PERMISSION_GRANTED;
      info.requestedPermissionsFlags[i] = granted
          ? info.requestedPermissionsFlags[i] | PackageInfo.REQUESTED_PERMISSION_GRANTED
          : info.requestedPermissionsFlags[i] & ~PackageInfo.REQUESTED_PERMISSION_GRANTED;
    }
  }

  @Implementation
  @Override
  protected java.util.List<android.content.pm.ResolveInfo> queryIntentServices(android.content.Intent intent, int flags) {
    java.util.List<android.content.pm.ResolveInfo> base = super.queryIntentServices(intent, flags);
    if (!dev.apksim.ExternalBinders.hasEntries()) return base;
    return mergeExternalServices(base, dev.apksim.ExternalBinders.queryIntentServices(intent));
  }

  private static java.util.List<android.content.pm.ResolveInfo> mergeExternalServices(
      java.util.List<android.content.pm.ResolveInfo> base,
      java.util.List<android.content.pm.ResolveInfo> extra) {
    if (extra.isEmpty()) return base;
    java.util.List<android.content.pm.ResolveInfo> merged = new java.util.ArrayList<>(
        (base != null ? base.size() : 0) + extra.size());
    java.util.Set<String> seen = new java.util.LinkedHashSet<>();
    if (base != null) {
      for (android.content.pm.ResolveInfo ri : base) {
        merged.add(ri);
        if (ri != null && ri.serviceInfo != null) {
          seen.add(ri.serviceInfo.packageName + "/" + ri.serviceInfo.name);
        }
      }
    }
    for (android.content.pm.ResolveInfo ri : extra) {
      if (ri != null && ri.serviceInfo != null
          && seen.add(ri.serviceInfo.packageName + "/" + ri.serviceInfo.name)) {
        merged.add(ri);
      }
    }
    return merged;
  }

  /**
   * The resources of a package that has an APK of its own, from it: Robolectric gives the resources of the app, and empty ones for
   * every other package. By ResourcesManager, as the framework's, so they follow the device's configuration.
   */
  @Implementation
  @Override
  protected android.content.res.Resources getResourcesForApplication(android.content.pm.ApplicationInfo of)
      throws PackageManager.NameNotFoundException {
    if (isPlatform(of.packageName)) return android.content.res.Resources.getSystem();
    if (of.sourceDir == null || of.packageName.equals(ownPackage()) || !new java.io.File(of.sourceDir).isFile()) {
      return super.getResourcesForApplication(of);
    }
    android.content.res.Resources own = android.app.ResourcesManager.getInstance().getResources(null, of.sourceDir, of.splitSourceDirs, null, null, null,
        null, null, android.content.res.CompatibilityInfo.DEFAULT_COMPATIBILITY_INFO, ClassLoader.getSystemClassLoader(), null);
    if (own == null) throw new PackageManager.NameNotFoundException("Unable to open " + of.sourceDir);
    return own;
  }

  @Implementation
  @Override
  protected android.content.res.Resources getResourcesForApplication(String name) throws PackageManager.NameNotFoundException {
    return "android".equals(name) ? android.content.res.Resources.getSystem() : getResourcesForApplication(self.getApplicationInfo(name, 0));
  }

  @Implementation
  @Override
  protected PackageManager.Property getProperty(String name, String packageName) throws PackageManager.NameNotFoundException {
    return dev.apksim.ManifestProperties.get(self, name, packageName, null);
  }

  @Implementation
  @Override
  protected PackageManager.Property getProperty(String name, android.content.ComponentName component)
      throws PackageManager.NameNotFoundException {
    return dev.apksim.ManifestProperties.get(self, name, component.getPackageName(), component.getClassName());
  }

  @Implementation
  protected PackageManager.Property getPropertyAsUser(String name, String packageName, String className, int user)
      throws PackageManager.NameNotFoundException {
    return dev.apksim.ManifestProperties.get(self, name, packageName, className);
  }

  @Implementation
  protected java.util.List<PackageManager.Property> queryApplicationProperty(String name) {
    return queryProperty("application", name);
  }

  @Implementation
  protected java.util.List<PackageManager.Property> queryActivityProperty(String name) {
    return queryProperty("activity", name);
  }

  @Implementation
  protected java.util.List<PackageManager.Property> queryProviderProperty(String name) {
    return queryProperty("provider", name);
  }

  @Implementation
  protected java.util.List<PackageManager.Property> queryReceiverProperty(String name) {
    return queryProperty("receiver", name);
  }

  @Implementation
  protected java.util.List<PackageManager.Property> queryServiceProperty(String name) {
    return queryProperty("service", name);
  }

  /** Of the app's own package, the one an app can see here. */
  private java.util.List<PackageManager.Property> queryProperty(String kind, String name) {
    return dev.apksim.ManifestProperties.query(self, kind, name, ownPackage());
  }
}
