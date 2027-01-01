package dev.apksim;

import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.zip.ZipEntry;
import java.util.zip.ZipOutputStream;
import org.robolectric.res.android.AssetDir;
import org.robolectric.res.android.CppApkAssets;
import org.robolectric.res.android.CppAssetManager2;

/**
 * Checks what AssetManager.list answers (scripts/check-asset-list.sh, on a plain JVM): apksim's copy of
 * {@code CppApkAssets.ForEachFile} must name the files and the directories directly in a directory, as a device does,
 * for an archive with no entries for its directories (every APK) and for one that has them, and must not walk the
 * archive again at each call. Arguments: a folder to write the two archives in, and optionally {@code time:JAR}, an
 * archive with many entries (the framework jar) to list beside them 200 times within a time limit.
 */
public final class AssetListCheck {
  private static int failures;

  public static void main(String[] args) throws Exception {
    Path dir = Path.of(args[0]);
    String[] files = {"assets/b.txt", "assets/a.txt", "assets/ime/k1.json", "assets/ime/keyboard/x.json",
        "assets/ime/keyboard/deep/y.json", "assets/ime/theme/z.json", "res/layout/main.xml", "assetsnot/c.txt"};
    Path plain = dir.resolve("plain.apk");
    zip(plain, files);
    Path withDirs = dir.resolve("dirs.apk");
    List<String> entries = new ArrayList<>(List.of("assets/", "assets/empty/", "assets/ime/", "assets/ime/keyboard/"));
    entries.addAll(List.of(files));
    zip(withDirs, entries.toArray(new String[0]));

    for (Path apk : List.of(plain, withDirs)) {
      CppAssetManager2 am = manager(apk.toString());
      boolean dirs = apk == withDirs;
      expect(am, apk, "", dirs ? "a.txt b.txt empty ime" : "a.txt b.txt ime");
      expect(am, apk, "ime", "k1.json keyboard theme");
      expect(am, apk, "ime/", "k1.json keyboard theme");
      expect(am, apk, "ime/keyboard", "deep x.json");
      expect(am, apk, "ime/keyboard/deep", "y.json");
      expect(am, apk, "empty", "");
      expect(am, apk, "a.txt", "");
      expect(am, apk, "nothing/here", "");
      expect(am, apk, "ime/key", "");
      // Not the directory's own names under another spelling of its path: nothing is at assets// or assets/ime//.
      expect(am, apk, "/", "");
      expect(am, apk, "ime//", "");
    }
    for (String arg : args) {
      if (!arg.startsWith("time:")) continue;
      // Two archives, as an app's manager has (the framework's and its own): 200 listings, each of which walked both
      // archives' entries before (the framework jar has ~77,000: ~2 s here).
      CppAssetManager2 am = manager(arg.substring(5), plain.toString());
      expect(am, plain, "ime", "k1.json keyboard theme");
      long t0 = System.nanoTime();
      for (int i = 0; i < 200; i++) am.OpenDir(i % 2 == 0 ? "ime" : "ime/keyboard");
      long ms = (System.nanoTime() - t0) / 1_000_000;
      System.out.println("200 listings beside " + Path.of(arg.substring(5)).getFileName() + ": " + ms + " ms");
      if (ms > 400) fail("200 listings took " + ms + " ms: the archive is walked at each call");
    }
    if (failures > 0) {
      System.out.println("FAIL: " + failures + " asset listing checks failed");
      System.exit(1);
    }
    System.out.println("asset listings ok");
  }

  private static CppAssetManager2 manager(String... paths) {
    List<CppApkAssets> all = new ArrayList<>();
    for (String p : paths) {
      CppApkAssets a = CppApkAssets.Load(p, false);
      if (a == null) throw new AssertionError("did not load: " + p);
      all.add(a);
    }
    CppAssetManager2 am = new CppAssetManager2();
    am.SetApkAssets(all, false);
    return am;
  }

  /** {@code want}: the names in order (a listing does not say which are directories). */
  private static void expect(CppAssetManager2 am, Path apk, String path, String want) {
    AssetDir d = am.OpenDir(path);
    StringBuilder got = new StringBuilder();
    for (int i = 0; i < d.getFileCount(); i++) {
      if (i > 0) got.append(' ');
      got.append(d.getFileName(i).string());
    }
    if (!got.toString().equals(want)) fail(apk.getFileName() + " list(\"" + path + "\"): got [" + got + "], want [" + want + "]");
  }

  private static void fail(String what) {
    failures++;
    System.out.println("FAIL: " + what);
  }

  private static void zip(Path out, String[] names) throws Exception {
    try (ZipOutputStream z = new ZipOutputStream(Files.newOutputStream(out))) {
      for (String n : names) {
        z.putNextEntry(new ZipEntry(n));
        if (!n.endsWith("/")) z.write(n.getBytes());
        z.closeEntry();
      }
    }
  }
}
