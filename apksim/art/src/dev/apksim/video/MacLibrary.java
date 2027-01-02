package dev.apksim.video;

import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;

/** This installation's own native libraries, on a Mac. */
public final class MacLibrary {
  private MacLibrary() {}

  /** Loads runtime/NAME beside the engine's jar; false when there is none for this machine. */
  public static boolean load(String name) {
    if (!"Mac OS X".equals(System.getProperty("os.name")) || !"aarch64".equals(System.getProperty("os.arch"))) return false;
    try {
      Path jar = Path.of(MacLibrary.class.getProtectionDomain().getCodeSource().getLocation().toURI()).toRealPath();
      Path lib = jar.resolveSibling("runtime").resolve(name);
      if (!Files.isRegularFile(jar) || !Files.isDirectory(lib.getParent(), LinkOption.NOFOLLOW_LINKS)
          || !Files.isRegularFile(lib, LinkOption.NOFOLLOW_LINKS)) return false;
      System.load(lib.toString());
      return true;
    } catch (Exception | LinkageError unavailable) { return false; }
  }
}
