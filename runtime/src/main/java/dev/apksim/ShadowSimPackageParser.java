package dev.apksim;

import static org.robolectric.util.reflector.Reflector.reflector;

import android.content.pm.ActivityInfo;
import android.content.pm.ApplicationInfo;
import android.content.pm.ComponentInfo;
import android.content.pm.PackageParser;
import android.content.res.Resources;
import android.content.res.XmlResourceParser;
import android.os.Build;
import android.os.storage.StorageManager;
import java.io.File;
import java.io.IOException;
import java.nio.file.Path;
import java.util.List;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.util.reflector.Direct;
import org.robolectric.util.reflector.ForType;
import org.xmlpull.v1.XmlPullParserException;

/**
 * An app launched as a set of splits (Splits): the package Robolectric parses from the base APK gets its splits, as
 * PackageManagerService records a package installed with several APKs. ApplicationInfo.splitSourceDirs is what
 * LoadedApk hands ResourcesManager, which then adds each split's resource table to the app's AssetManager after the
 * base's (through apksim's copy of CppApkAssets), and splitNames is what the app reads (Play's split checks,
 * Context.createContextForSplit). Every other parse (a single APK, a test APK, a peer) is the framework's own.
 */
@Implements(value = PackageParser.class, isInAndroidSdk = false)
public class ShadowSimPackageParser {
  @RealObject private PackageParser real;

  @Implementation
  protected PackageParser.Package parsePackage(File packageFile, int flags) throws PackageParser.PackageParserException {
    PackageParser.Package pkg = reflector(Parser.class, real).parsePackage(packageFile, flags);
    if (pkg != null) addInstalled(pkg);
    if (pkg != null) addSplits(pkg, packageFile);
    if (pkg != null) addNativeLibraryDir(pkg, packageFile);
    if (pkg != null) addBackInvoked(pkg, packageFile);
    return pkg;
  }

  /**
   * The back-callback flags the device's parser sets (ParsingPackageUtils.parseBaseAppBasicFlags for the application,
   * ParsedActivityUtils.parseActivityOrAlias for an activity or activity-alias): ApplicationInfo's
   * PRIVATE_FLAG_EXT_ENABLE_ON_BACK_INVOKED_CALLBACK, from the application's android:enableOnBackInvokedCallback, which
   * defaults to on for targetSdk 36 and up; and ActivityInfo's ENABLE or DISABLE bit from the activity's own attribute,
   * which beats the application's. The legacy parser Robolectric runs does not set them, so an app opted in had no
   * callback of its own and Back reached the key path. Only where the framework has the attribute (33), and the default
   * only on 36 and up.
   */
  private static void addBackInvoked(PackageParser.Package pkg, File packageFile) {
    ApplicationInfo app = pkg.applicationInfo;
    if (app == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return;
    // The launch APK's manifest was read by AppInfo.load (no second parse); any other APK is read here.
    ManifestProperties.BackInvoked manifest = AppInfo.backInvoked(packageFile.getPath());
    if (manifest == null) manifest = ManifestProperties.backInvoked(packageFile.getPath(), pkg.packageName);
    boolean byDefault = Build.VERSION.SDK_INT >= Build.VERSION_CODES.BAKLAVA && app.targetSdkVersion >= Build.VERSION_CODES.BAKLAVA;
    app.setEnableOnBackInvokedCallback(manifest.application() != null ? manifest.application() : byDefault);
    int bits = ActivityInfo.PRIVATE_FLAG_ENABLE_ON_BACK_INVOKED_CALLBACK | ActivityInfo.PRIVATE_FLAG_DISABLE_ON_BACK_INVOKED_CALLBACK;
    for (PackageParser.Activity a : pkg.activities) {
      Boolean own = manifest.activities().get(a.info.name);
      if (own == null) continue;
      a.info.privateFlags = (a.info.privateFlags & ~bits)
          | (own ? ActivityInfo.PRIVATE_FLAG_ENABLE_ON_BACK_INVOKED_CALLBACK : ActivityInfo.PRIVATE_FLAG_DISABLE_ON_BACK_INVOKED_CALLBACK);
    }
  }

  /**
   * A resource that the manifest's {@code <application>} names in an attribute that this parser predates too: dataExtractionRules, what a backup takes
   * of an app that targets Android 12 (Backups), and localeConfig, which the app reads with LocaleConfig.
   */
  private static int resource(XmlResourceParser application, int attribute) {
    for (int i = 0; i < application.getAttributeCount(); i++) {
      if (application.getAttributeNameResource(i) == attribute) return application.getAttributeResourceValue(i, 0);
    }
    return 0;
  }

  @Implementation
  protected boolean parseBaseApplication(PackageParser.Package owner, Resources res, XmlResourceParser parser, int flags, String[] outError)
      throws XmlPullParserException, IOException {
    int extractionRules = resource(parser, android.R.attr.dataExtractionRules), locales = resource(parser, android.R.attr.localeConfig);
    boolean parsed = reflector(Parser.class, real).parseBaseApplication(owner, res, parser, flags, outError);
    if (parsed) {
      owner.applicationInfo.dataExtractionRulesRes = extractionRules;
      owner.applicationInfo.setLocaleConfigRes(locales);
    }
    return parsed;
  }

  /**
   * What PackageManagerService fills in when it installs a parsed package, here before anything makes a copy of it:
   * the process names (the parser leaves the application's null without an {@code android:process}, and with it those of
   * the components that name none), FLAG_INSTALLED and the volume the app is on. Robolectric sets the first two on the
   * ApplicationInfo it registers with the package manager, which is the app's own object unless the framework had a reason
   * to copy it: with {@code <meta-data>} on the application, the app's getApplicationInfo() had neither (issue 896).
   */
  private static void addInstalled(PackageParser.Package pkg) {
    ApplicationInfo app = pkg.applicationInfo;
    if (app == null) return;
    app.flags |= ApplicationInfo.FLAG_INSTALLED;
    if (app.storageUuid == null) app.storageUuid = StorageManager.UUID_DEFAULT;
    if (app.processName == null) app.processName = pkg.packageName;
    for (PackageParser.Activity a : pkg.activities) inProcess(a.info, app);
    for (PackageParser.Activity r : pkg.receivers) inProcess(r.info, app);
    for (PackageParser.Service s : pkg.services) inProcess(s.info, app);
    for (PackageParser.Provider p : pkg.providers) inProcess(p.info, app);
  }

  private static void inProcess(ComponentInfo component, ApplicationInfo app) {
    if (component.processName == null) component.processName = app.processName;
  }

  /**
   * The app's own package (not a test APK's or a peer's) gets ApplicationInfo.nativeLibraryDir, the folder its
   * libraries are extracted to. Robolectric leaves it null; SoLoader (React Native) makes a File of it in
   * Application.onCreate and threw a NullPointerException.
   */
  private static void addNativeLibraryDir(PackageParser.Package pkg, File packageFile) {
    String apk = System.getProperty("apksim.apk");
    if (pkg.applicationInfo == null || apk == null) return;
    // The launch's APK (a set's base: Splits); the path Robolectric parses is the one apksim.apk names.
    if (!Path.of(packageFile.getPath()).toAbsolutePath().normalize().equals(Path.of(apk).toAbsolutePath().normalize())) return;
    try {
      Timing.detail("native-lib-dir");
      String dir = ElfLoader.libraryDir().toString();
      Timing.detail("native-lib-dir-done");
      pkg.applicationInfo.nativeLibraryDir = dir;
      pkg.applicationInfo.nativeLibraryRootDir = dir;
    } catch (java.io.IOException e) {
      System.err.println("[apksim] native libraries not extracted: " + e);
    }
  }

  private static void addSplits(PackageParser.Package pkg, File packageFile) {
    Splits.Apks set = Splits.current();
    if (set == null || set.splits().isEmpty() || !Path.of(packageFile.getPath()).equals(set.base())) return;
    List<Path> paths = set.splits();
    int n = paths.size();
    String[] names = set.names().toArray(new String[0]);
    String[] codePaths = new String[n];
    for (int i = 0; i < n; i++) codePaths[i] = paths.get(i).toString();
    pkg.splitNames = names;
    pkg.splitCodePaths = codePaths;
    pkg.splitFlags = new int[n];
    pkg.splitPrivateFlags = new int[n];
    pkg.splitRevisionCodes = new int[n];
    if (pkg.applicationInfo != null) {
      pkg.applicationInfo.splitNames = names.clone();
      pkg.applicationInfo.splitSourceDirs = codePaths.clone();
      pkg.applicationInfo.splitPublicSourceDirs = codePaths.clone();
    }
  }

  @ForType(PackageParser.class)
  interface Parser {
    @Direct
    PackageParser.Package parsePackage(File packageFile, int flags) throws PackageParser.PackageParserException;

    @Direct
    boolean parseBaseApplication(PackageParser.Package owner, Resources res, XmlResourceParser parser, int flags, String[] outError)
        throws XmlPullParserException, IOException;
  }
}
