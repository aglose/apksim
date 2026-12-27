package dev.apksim;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.Collection;
import java.util.List;
import java.util.Set;
import java.util.TreeSet;

/**
 * The app's classes a hot fix replaced (files put ahead of the APK on the app's path, {@link AppLoader}), kept for the
 * APK's next launches. Those load the classes the app used last time ahead of it ({@link AppClasses#loadAhead}), or map
 * them from the APK's own AOT cache, and a class loaded before the fix is put in place stays the APK's: the fix worked
 * at the first launch and never again. The classes listed are left for the app to ask for, and the launcher uses no
 * per-APK AOT cache while the list is there.
 */
final class ReplacedClasses {
  private ReplacedClasses() {}

  /** {@code cache/replaced/INODE_SIZE_MTIME}, the APK's name as the launcher has it (apk_cds_info's APK_CDS_KEY), or null. */
  private static Path file() {
    String apk = System.getProperty("apksim.apk"), root = System.getProperty("apksim.cacheRoot");
    if (apk == null || root == null || BeamSandbox.ON) return null;
    try {
      if (HostOs.WINDOWS) {
        // No unix:ino or per-APK AOT here. Keep the load-ahead exclusions for this file version.
        Path path = Path.of(apk).toRealPath();
        var attrs = Files.readAttributes(path, java.nio.file.attribute.BasicFileAttributes.class);
        return Path.of(root, "replaced", "win-" + java.util.UUID.nameUUIDFromBytes(
            path.toString().getBytes(java.nio.charset.StandardCharsets.UTF_8)) + "_" + attrs.size()
            + "_" + attrs.lastModifiedTime().toMillis());
      }
      var a = Files.readAttributes(Path.of(apk), "unix:ino,size,lastModifiedTime");
      long time = ((java.nio.file.attribute.FileTime) a.get("lastModifiedTime")).to(java.util.concurrent.TimeUnit.SECONDS);
      return Path.of(root, "replaced", Long.toUnsignedString((Long) a.get("ino")) + "_" + a.get("size") + "_" + time);
    } catch (IOException | RuntimeException e) {
      return null;
    }
  }

  /** The classes ("a/b/C") earlier launches of this APK found replaced. */
  static Set<String> known() {
    Path f = file();
    if (f == null || !Files.isRegularFile(f)) return Set.of();
    try {
      return Set.copyOf(Files.readAllLines(f));
    } catch (IOException | RuntimeException e) {
      return Set.of();
    }
  }

  static void note(Collection<DexLoading.Opened> first) {
    TreeSet<String> names = new TreeSet<>();
    for (DexLoading.Opened o : first) {
      for (String n : o.classNames()) {
        String name = n.replace('.', '/');
        if (AppClasses.installedHas(name)) names.add(name);
      }
    }
    Path f = file();
    if (names.isEmpty() || f == null || known().containsAll(names)) return;
    names.addAll(known());
    try {
      Files.createDirectories(f.getParent());
      Path tmp = f.resolveSibling(f.getFileName() + Storage.tmpTag());
      Files.write(tmp, List.copyOf(names));
      Files.move(tmp, f, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
    } catch (IOException e) {
      System.err.println("[apksim] could not note the classes a hot fix replaces: " + e);
    }
  }
}
