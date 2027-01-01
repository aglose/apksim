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

  @Implementation
  @Override
  protected android.content.pm.InstrumentationInfo getInstrumentationInfo(android.content.ComponentName name, int flags)
      throws PackageManager.NameNotFoundException {
    var info = dev.apksim.Packages.instrumentationInfo(name);
    return info != null ? info : super.getInstrumentationInfo(name, flags);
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
    syncPackageInfo(packageName);
    PackageInfo pi = super.getPackageInfo(packageName, flags);
    applySignatures(packageName, Integer.toUnsignedLong(flags), pi);
    return ownGids(pi, flags);
  }

  @Implementation
  @Override
  public java.util.List<PackageInfo> getInstalledPackages(int flags) {
    java.util.List<PackageInfo> all = super.getInstalledPackages(flags);
    for (PackageInfo pi : all) ownGids(pi, flags);
    return all;
  }

  @Implementation(minSdk = 33)
  @Override
  protected java.util.List<PackageInfo> getInstalledPackages(
      @org.robolectric.annotation.ClassName("android.content.pm.PackageManager$PackageInfoFlags") Object flags) {
    java.util.List<PackageInfo> all = super.getInstalledPackages(flags);
    for (PackageInfo pi : all) ownGids(pi, ((PackageManager.PackageInfoFlags) flags).getValue());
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
  private static PackageInfo ownGids(PackageInfo pi, long flags) {
    if (pi == null || (flags & MATCH_FACTORY_ONLY) != 0) return pi;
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
    syncPackageInfo(packageName);
    PackageInfo pi = super.getPackageInfo(packageName, flags);
    long flagBits = flags instanceof PackageManager.PackageInfoFlags pif ? pif.getValue() : 0L;
    applySignatures(packageName, flagBits, pi);
    return ownGids(pi, flagBits);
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
    if (installer(packageName) == null && getInternalMutablePackageInfo(packageName) != null) return null;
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

  /** No instant app: no cookie (Robolectric's IPackageManager throws for the question). */
  @Implementation
  protected byte[] getInstantAppCookie() {
    return new byte[0];
  }

  /** Null unless a test suspended the app with extras (setPackagesSuspended); Robolectric's IPackageManager throws here too. */
  @Implementation(minSdk = 28)
  protected android.os.Bundle getSuspendedPackageAppExtras() {
    PackageSetting own = getPackageSetting(ownPackage());
    android.os.PersistableBundle extras = own == null ? null : own.getSuspendedAppExtras();
    return extras == null ? null : new android.os.Bundle(extras);
  }

  @Implementation(minSdk = 28)
  protected boolean hasSigningCertificate(String packageName, byte[] certificate, int type) {
    if (type != PackageManager.CERT_INPUT_RAW_X509 && type != PackageManager.CERT_INPUT_SHA256) {
      throw new IllegalArgumentException("Unknown certificate type " + type);
    }
    if (packageName == null || certificate == null) return false;
    if (packageName.equals(ownPackage())) {
      SigningDetails details = ownSigningDetails();
      if (details != null) return matchesCertificate(details, certificate, type);
    }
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

  private static void applySignatures(String packageName, long flags, PackageInfo pi) {
    if (pi == null || packageName == null) return;
    boolean wantLegacy = (flags & PackageManager.GET_SIGNATURES) != 0;
    boolean wantInfo = (flags & PackageManager.GET_SIGNING_CERTIFICATES) != 0;
    if (!wantLegacy && !wantInfo) return;
    if (!packageName.equals(ownPackage())) return;
    SigningDetails details = ownSigningDetails();
    if (details == null) return;
    if (wantLegacy && pi.signatures == null) {
      Signature[] sigs = details.getSignatures();
      if (sigs != null) pi.signatures = sigs.clone();
    }
    if (wantInfo && pi.signingInfo == null) pi.signingInfo = new SigningInfo(details);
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
    return getResourcesForApplication(self.getApplicationInfo(name, 0));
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
