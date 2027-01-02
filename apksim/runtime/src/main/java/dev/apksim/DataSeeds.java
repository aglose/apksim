package dev.apksim;

import java.util.List;

/**
 * {@code --data-file PATH=VALUE} (repeatable, -Dapksim.dataFile.N): a file written into the app's own data folder, in
 * its data slot, before Application.onCreate ({@link SlotDevice#seedDataFiles}), for apps that read their startup
 * configuration from SharedPreferences or a file of their own (issue 752). PATH is relative to the data folder and
 * under one of {@link #DIRS}; VALUE is as {@link SdcardSeeds}' (inline, never a host file), with the same limits,
 * which the two options share. Unlike --sdcard-file it is written again when the app restarts its own process.
 */
public final class DataSeeds {
  /** The folders of the app's data that apksim lets in from outside (a launch here, a tab's files in TabFiles). */
  public static final List<String> DIRS = List.of("files", "cache", "shared_prefs", "databases");

  private DataSeeds() {}

  /**
   * The seed PATH=VALUE. Throws IllegalArgumentException with the reason when it is not valid. The result's path is
   * relative to the app's data folder.
   */
  public static SdcardSeeds.File parse(String s) {
    int eq = s.indexOf('=');
    if (eq <= 0) {
      throw new IllegalArgumentException("--data-file " + SdcardSeeds.abbreviate(s) + ": expected PATH=text:TEXT or PATH=BASE64");
    }
    String path = s.substring(0, eq);
    int slash = path.indexOf('/');
    if (slash <= 0 || !DIRS.contains(path.substring(0, slash)) || path.indexOf('\0') >= 0) {
      throw new IllegalArgumentException("--data-file " + SdcardSeeds.abbreviate(path)
          + ": the path is relative to the app's data folder, under " + String.join("/, ", DIRS) + "/");
    }
    SdcardSeeds.checkParts("--data-file", path);
    return new SdcardSeeds.File(path, SdcardSeeds.contents("--data-file", path, s.substring(eq + 1)));
  }

  /**
   * The files beside a seeded one that would undo or spoil it, relative to the data folder: SharedPreferences puts a
   * NAME.xml.bak left by an interrupted write back over NAME.xml, and SQLite would replay an old journal or
   * write-ahead log into a seeded database.
   */
  public static List<String> stale(String path) {
    if (path.startsWith("shared_prefs/") && path.endsWith(".xml")) return List.of(path + ".bak");
    if (path.startsWith("databases/") && !path.matches(".*-(journal|wal|shm)")) {
      return List.of(path + "-journal", path + "-wal", path + "-shm");
    }
    return List.of();
  }
}
