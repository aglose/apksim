package dev.apksim;

import static org.robolectric.util.reflector.Reflector.reflector;

import android.content.pm.PackageParser;
import java.io.File;
import java.nio.file.Path;
import java.util.List;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.util.reflector.Direct;
import org.robolectric.util.reflector.ForType;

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
    if (pkg != null) addSplits(pkg, packageFile);
    if (pkg != null) addNativeLibraryDir(pkg, packageFile);
    return pkg;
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
  }
}
