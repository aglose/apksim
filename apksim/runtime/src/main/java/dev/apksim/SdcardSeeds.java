package dev.apksim;

import java.nio.charset.StandardCharsets;

/**
 * {@code --sdcard-file PATH=VALUE} (repeatable, -Dapksim.sdcard.N): a file written to /sdcard in the data slot before
 * Application.onCreate (the Application object itself is already constructed and attached, as with --setting) ({@link SlotDevice#seedFiles}), for apps that read a config file once at
 * Application.onCreate. VALUE is inline, never a host file: {@code text:TEXT} as UTF-8, else base64. apksim serve and
 * beam check their launch options with {@link #parse} too.
 */
public final class SdcardSeeds {
  /** A file, and all of a launch's, {@code --data-file}s ({@link DataSeeds}) included (the exec budget of an argument list, which a launch repeats in its reproduction line, bounds the total). */
  public static final int FILE_MAX = 64 * 1024;
  public static final int TOTAL_MAX = 72 * 1024;  // base64 is 96 KB of arguments: twice in a launch's argv stays under macOS's 256 KB
  /** The arguments' text in all (what the launcher checks). */
  public static final int ARG_CHARS_MAX = 100_000;
  /** Seeds in a launch (each also costs option and property names in the argument lists). */
  public static final int COUNT_MAX = 32;

  private SdcardSeeds() {}

  /** `path`: relative to /sdcard, validated. */
  public record File(String path, byte[] bytes) {}

  /**
   * The seed PATH=VALUE. PATH is under /sdcard (a leading /sdcard/ or /storage/emulated/0/ is allowed) with no empty,
   * "." or ".." parts and no NUL. Throws IllegalArgumentException with the reason when it is not valid.
   */
  public static File parse(String s) {
    int eq = s.indexOf('=');
    if (eq <= 0) throw new IllegalArgumentException("--sdcard-file " + abbreviate(s) + ": expected PATH=text:TEXT or PATH=BASE64");
    String path = s.substring(0, eq);
    String v = s.substring(eq + 1);
    for (String prefix : new String[] {"/sdcard/", "/storage/emulated/0/"}) {
      if (path.startsWith(prefix)) path = path.substring(prefix.length());
    }
    if (path.startsWith("/") || path.indexOf('\0') >= 0) {
      throw new IllegalArgumentException("--sdcard-file " + abbreviate(path) + ": the path must be under /sdcard");
    }
    checkParts("--sdcard-file", path);
    return new File(path, contents("--sdcard-file", path, v));
  }

  /** No empty, "." or ".." parts. */
  static void checkParts(String option, String path) {
    for (String seg : path.split("/", -1)) {
      if (seg.isEmpty() || seg.equals(".") || seg.equals("..")) {
        throw new IllegalArgumentException(option + " " + abbreviate(path) + ": no empty, . or .. parts in a path");
      }
    }
  }

  /** The bytes of a seed's VALUE, at most {@link #FILE_MAX}. */
  static byte[] contents(String option, String path, String v) {
    byte[] bytes;
    if (v.startsWith("text:")) {
      bytes = v.substring(5).getBytes(StandardCharsets.UTF_8);
    } else {
      try {
        bytes = java.util.Base64.getDecoder().decode(v);
      } catch (IllegalArgumentException e) {
        throw new IllegalArgumentException(option + " " + abbreviate(path) + ": the value is neither text:TEXT nor base64");
      }
    }
    if (bytes.length > FILE_MAX) {
      throw new IllegalArgumentException(option + " " + abbreviate(path) + ": over " + FILE_MAX / 1024 + " KB");
    }
    return bytes;
  }

  static String abbreviate(String s) {
    return s.length() > 80 ? s.substring(0, 80) + "..." : s;
  }
}
