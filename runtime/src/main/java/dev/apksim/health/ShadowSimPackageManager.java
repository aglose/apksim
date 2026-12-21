package dev.apksim.health;

import android.app.ApplicationPackageManager;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.Signature;
import android.content.pm.SigningDetails;
import android.content.pm.SigningInfo;
import android.os.Process;
import dev.apksim.serve.ApkSigners;
import java.nio.file.Path;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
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
 */
@Implements(value = ApplicationPackageManager.class, isInAndroidSdk = false)
public class ShadowSimPackageManager extends ShadowApplicationPackageManager {
  private record CachedSigners(String apkPath, SigningDetails details) {}
  private static volatile CachedSigners cachedSigners;

  @Implementation
  @Override
  protected PackageInfo getPackageInfo(String packageName, int flags) throws PackageManager.NameNotFoundException {
    syncPackageInfo(packageName);
    PackageInfo pi = super.getPackageInfo(packageName, flags);
    applySignatures(packageName, Integer.toUnsignedLong(flags), pi);
    return pi;
  }

  @Implementation
  @Override
  protected int checkPermission(String permission, String packageName) {
    android.app.Application app = RuntimeEnvironment.getApplication();
    if (app != null && app.getPackageName().equals(packageName)) return app.checkPermission(permission, Process.myPid(), Process.myUid());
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
    return pi;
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

  /** No instant app: no cookie (Robolectric's IPackageManager throws for the question). */
  @Implementation
  protected byte[] getInstantAppCookie() {
    return new byte[0];
  }

  /** Null unless a test suspended the app with extras (setPackagesSuspended); Robolectric's IPackageManager throws here too. */
  @Implementation(minSdk = 28)
  protected android.os.Bundle getSuspendedPackageAppExtras() {
    android.app.Application app = RuntimeEnvironment.getApplication();
    PackageSetting self = app == null ? null : getPackageSetting(app.getPackageName());
    android.os.PersistableBundle extras = self == null ? null : self.getSuspendedAppExtras();
    return extras == null ? null : new android.os.Bundle(extras);
  }

  @Implementation(minSdk = 28)
  protected boolean hasSigningCertificate(String packageName, byte[] certificate, int type) {
    if (type != PackageManager.CERT_INPUT_RAW_X509 && type != PackageManager.CERT_INPUT_SHA256) {
      throw new IllegalArgumentException("Unknown certificate type " + type);
    }
    if (packageName == null || certificate == null) return false;
    android.app.Application app = RuntimeEnvironment.getApplication();
    if (app != null && packageName.equals(app.getPackageName())) {
      SigningDetails details = ownSigningDetails(app);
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
    android.app.Application app = RuntimeEnvironment.getApplication();
    if (app == null || certificate == null) return false;
    int ownUid = app.getApplicationInfo() != null ? app.getApplicationInfo().uid : Process.myUid();
    if (uid == ownUid || uid == Process.myUid()) {
      return hasSigningCertificate(app.getPackageName(), certificate, type);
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
    android.app.Application app = RuntimeEnvironment.getApplication();
    if (app == null || !packageName.equals(app.getPackageName())) return;
    SigningDetails details = ownSigningDetails(app);
    if (details == null) return;
    if (wantLegacy && pi.signatures == null) {
      Signature[] sigs = details.getSignatures();
      if (sigs != null) pi.signatures = sigs.clone();
    }
    if (wantInfo && pi.signingInfo == null) {
      SigningInfo info = new SigningInfo(details);
      Signature[] sigs = details.getSignatures();
      if (sigs != null) org.robolectric.Shadows.shadowOf(info).setSignatures(sigs.clone());
      pi.signingInfo = info;
    }
  }

  private static SigningDetails ownSigningDetails(android.app.Application app) {
    String apk = System.getProperty("apksim.apk");
    if ((apk == null || apk.isEmpty()) && app.getApplicationInfo() != null) {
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
   * As after `adb install`: the app's own PackageInfo gets [millis] as firstInstallTime and lastUpdateTime where they are
   * 0 (Robolectric builds it from the manifest with both 0, so an About screen showed 12/31/69; issue 505). Set once, in
   * InstallState, so getInstalledPackages and the other copies of the internal PackageInfo see it too.
   */
  public static void stampInstallTime(android.app.Application app, long millis) {
    PackageInfo info = ((ShadowSimPackageManager) org.robolectric.shadow.api.Shadow.extract(app.getPackageManager()))
        .getInternalMutablePackageInfo(app.getPackageName());
    if (info == null) return;
    if (info.firstInstallTime == 0) info.firstInstallTime = millis;
    if (info.lastUpdateTime == 0) info.lastUpdateTime = millis;
  }

  /**
   * The storage folders the package manager answers are the ones the app has. A copy of the ApplicationInfo (an
   * application with {@code <meta-data>}) gets a device's own paths from ApplicationInfo.initForUser, and Robolectric
   * puts only dataDir right: its deviceProtectedDataDir was /data/user_de/0/PACKAGE, which is nowhere on the host.
   */
  public static void shareStorage(android.app.Application app) {
    PackageInfo info = ((ShadowSimPackageManager) org.robolectric.shadow.api.Shadow.extract(app.getPackageManager()))
        .getInternalMutablePackageInfo(app.getPackageName());
    android.content.pm.ApplicationInfo own = app.getApplicationInfo();
    if (info == null || info.applicationInfo == null || info.applicationInfo == own) return;
    info.applicationInfo.dataDir = own.dataDir;
    info.applicationInfo.deviceProtectedDataDir = own.deviceProtectedDataDir;
    info.applicationInfo.credentialProtectedDataDir = own.credentialProtectedDataDir;
  }

  private void syncPackageInfo(String packageName) {
    android.app.Application app = RuntimeEnvironment.getApplication();
    if (app == null || packageName == null || !packageName.equals(app.getPackageName())) return;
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
      boolean granted = app.checkPermission(p, Process.myPid(), Process.myUid()) == PackageManager.PERMISSION_GRANTED;
      info.requestedPermissionsFlags[i] = granted
          ? info.requestedPermissionsFlags[i] | PackageInfo.REQUESTED_PERMISSION_GRANTED
          : info.requestedPermissionsFlags[i] & ~PackageInfo.REQUESTED_PERMISSION_GRANTED;
    }
  }

  @Implementation
  @Override
  protected java.util.List<android.content.pm.ResolveInfo> queryIntentServices(
      android.content.Intent intent, int flags) {
    java.util.List<android.content.pm.ResolveInfo> base = super.queryIntentServices(intent, flags);
    return appendExternalServices(intent, base);
  }

  @Implementation(minSdk = 33)
  @Override
  protected java.util.List<android.content.pm.ResolveInfo> queryIntentServices(
      android.content.Intent intent,
      @org.robolectric.annotation.ClassName("android.content.pm.PackageManager$ResolveInfoFlags") Object flags) {
    java.util.List<android.content.pm.ResolveInfo> base = super.queryIntentServices(intent, flags);
    return appendExternalServices(intent, base);
  }

  @Implementation
  @Override
  protected android.content.pm.ResolveInfo resolveService(android.content.Intent intent, int flags) {
    android.content.pm.ResolveInfo base = super.resolveService(intent, flags);
    if (base != null || (!dev.apksim.ExternalBinders.hasEntries && !dev.apksim.Plugins.ACTIVE)) return base;
    java.util.List<android.content.pm.ResolveInfo> ext = appendExternalServices(intent, java.util.List.of());
    return ext.isEmpty() ? null : ext.get(0);
  }

  private static java.util.List<android.content.pm.ResolveInfo> appendExternalServices(
      android.content.Intent intent, java.util.List<android.content.pm.ResolveInfo> base) {
    if (!dev.apksim.ExternalBinders.hasEntries && !dev.apksim.Plugins.ACTIVE) return base;
    java.util.List<android.content.pm.ResolveInfo> fromBinders = dev.apksim.ExternalBinders.resolveServices(intent);
    java.util.List<android.content.pm.ResolveInfo> fromPlugins =
        dev.apksim.Plugins.ACTIVE ? dev.apksim.Plugins.extraServices(intent) : java.util.List.of();
    if (fromBinders.isEmpty() && fromPlugins.isEmpty()) return base;
    java.util.List<android.content.pm.ResolveInfo> merged = new java.util.ArrayList<>(base.size() + fromBinders.size() + fromPlugins.size());
    merged.addAll(base);
    merged.addAll(fromBinders);
    merged.addAll(fromPlugins);
    return merged;
  }

  private static final java.util.Map<String, java.util.Map<String, PackageManager.Property>> SYNTHETIC_PROPERTIES =
      new java.util.concurrent.ConcurrentHashMap<>();
  private static volatile String cachedManifestApk;
  private static volatile java.util.Map<String, PackageManager.Property> cachedManifestProperties;

  /** Registers a synthetic {@code <property>} for a package (e.g. DWF face format version). */
  public static void registerSyntheticProperty(String packageName, String propertyName, String value) {
    if (packageName == null || propertyName == null) return;
    SYNTHETIC_PROPERTIES
        .computeIfAbsent(packageName, k -> new java.util.concurrent.ConcurrentHashMap<>())
        .put(propertyName, makeProperty(propertyName, packageName, null, value));
  }

  public static void clearSyntheticProperties() {
    SYNTHETIC_PROPERTIES.clear();
  }

  @Implementation(minSdk = 31)
  protected PackageManager.Property getProperty(String propertyName, String packageName)
      throws PackageManager.NameNotFoundException {
    if (propertyName == null || packageName == null) {
      throw new PackageManager.NameNotFoundException("property or package is null");
    }
    java.util.Map<String, PackageManager.Property> synth = SYNTHETIC_PROPERTIES.get(packageName);
    if (synth != null && synth.containsKey(propertyName)) return synth.get(propertyName);
    android.app.Application app = RuntimeEnvironment.getApplication();
    if (app != null && packageName.equals(app.getPackageName())) {
      PackageManager.Property p = loadManifestProperties(packageName).get(propertyName);
      if (p != null) return p;
    }
    throw new PackageManager.NameNotFoundException(propertyName + " not found in " + packageName);
  }

  @Implementation(minSdk = 31)
  protected PackageManager.Property getProperty(String propertyName, android.content.ComponentName component)
      throws PackageManager.NameNotFoundException {
    if (propertyName == null || component == null) {
      throw new PackageManager.NameNotFoundException("property or component is null");
    }
    String pkg = component.getPackageName();
    String key = component.getClassName() + "#" + propertyName;
    java.util.Map<String, PackageManager.Property> synth = SYNTHETIC_PROPERTIES.get(pkg);
    if (synth != null) {
      if (synth.containsKey(key)) return synth.get(key);
      if (synth.containsKey(propertyName)) return synth.get(propertyName);
    }
    android.app.Application app = RuntimeEnvironment.getApplication();
    if (app != null && pkg.equals(app.getPackageName())) {
      java.util.Map<String, PackageManager.Property> props = loadManifestProperties(pkg);
      PackageManager.Property p = props.get(key);
      if (p == null) p = props.get(propertyName);
      if (p != null) return p;
    }
    throw new PackageManager.NameNotFoundException(propertyName + " not found on " + component);
  }

  private static java.util.Map<String, PackageManager.Property> loadManifestProperties(String pkg) {
    String apk = System.getProperty("apksim.apk", "");
    if (apk.equals(cachedManifestApk) && cachedManifestProperties != null) {
      return cachedManifestProperties;
    }
    java.util.Map<String, PackageManager.Property> map = new java.util.HashMap<>();
    String cacheDir = System.getProperty("apksim.cache");
    if (cacheDir != null) {
      Path manifest = Path.of(cacheDir, "AndroidManifest.xml");
      if (java.nio.file.Files.isRegularFile(manifest)) {
        try {
          var dbf = javax.xml.parsers.DocumentBuilderFactory.newInstance();
          dbf.setNamespaceAware(true);
          org.w3c.dom.Document doc = dbf.newDocumentBuilder().parse(manifest.toFile());
          org.w3c.dom.NodeList nodes = doc.getElementsByTagName("property");
          for (int i = 0; i < nodes.getLength(); i++) {
            if (!(nodes.item(i) instanceof org.w3c.dom.Element el)) continue;
            String name = attr(el, "name");
            if (name == null || name.isEmpty()) continue;
            String value = attr(el, "value");
            String res = attr(el, "resource");
            String className = null;
            if (el.getParentNode() instanceof org.w3c.dom.Element parent) {
              String tag = parent.getTagName();
              if ("activity".equals(tag) || "service".equals(tag) || "receiver".equals(tag) || "provider".equals(tag)) {
                String cn = attr(parent, "name");
                if (cn != null && cn.startsWith(".")) cn = pkg + cn;
                className = cn;
              }
            }
            PackageManager.Property prop = makeProperty(name, pkg, className, value != null ? value : res);
            if (className != null) map.put(className + "#" + name, prop);
            else map.put(name, prop);
          }
        } catch (Exception ignored) {
        }
      }
    }
    cachedManifestApk = apk;
    cachedManifestProperties = map;
    return map;
  }

  private static String attr(org.w3c.dom.Element el, String local) {
    String v = el.getAttributeNS("http://schemas.android.com/apk/res/android", local);
    if (v != null && !v.isEmpty()) return v;
    v = el.getAttribute("android:" + local);
    if (v != null && !v.isEmpty()) return v;
    v = el.getAttribute(local);
    return (v != null && !v.isEmpty()) ? v : null;
  }

  private static PackageManager.Property makeProperty(String name, String pkg, String className, String rawValue) {
    if (rawValue != null) {
      if ("true".equalsIgnoreCase(rawValue) || "false".equalsIgnoreCase(rawValue)) {
        return new PackageManager.Property(name, Boolean.parseBoolean(rawValue), pkg, className);
      }
      try {
        return new PackageManager.Property(name, Integer.parseInt(rawValue), false, pkg, className);
      } catch (NumberFormatException ignored) {
      }
      try {
        return new PackageManager.Property(name, Float.parseFloat(rawValue), pkg, className);
      } catch (NumberFormatException ignored) {
      }
    }
    return new PackageManager.Property(name, rawValue == null ? "" : rawValue, pkg, className);
  }
}
