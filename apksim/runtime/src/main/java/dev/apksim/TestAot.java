package dev.apksim;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.DirectoryStream;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.List;
import java.util.Set;
import java.util.TreeSet;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Test processes' side of the startup cache for a pair of APKs ({@link ApkAot}): the first processes that run a pair
 * note the APK classes they loaded ({@code -Dapksim.testClasses=DIR}, one file a test class), which is what the cache is then
 * built from, and the cache's recording run loads them all ({@code -Dapksim.aotLoad=FILE}).
 *
 * <p>A list holds names only, and the folder is writable from the sandbox: whoever writes there can at most make the
 * builder look up names the APKs do not have, or archive classes no test needs.
 */
final class TestAot {
  /** A list bigger than this is not read: a whole suite in one process loads tens of thousands of names at most. */
  private static final long MAX_LIST = 8L << 20;
  private static final long STALE_MS = 2 * 24 * 3600_000L;

  private static final String LISTS = System.getProperty("apksim.testClasses");
  private static final Set<String> LOADED = LISTS == null ? null : ConcurrentHashMap.newKeySet();
  // (when this class is first used, as the first of the app's classes is translated, not the process's start: a list's
  // millis, and recordTests' 15 s, are from there)
  private static final long START = System.nanoTime();

  private TestAot() {}

  /** One process's list: how long it ran, the first test it was asked for ("" for none), the classes it loaded. */
  record Run(long millis, String test, List<String> classes) {}

  static void loaded(String root, String internalName) {
    if (LOADED != null && !"/isolated/".equals(root)) LOADED.add(internalName);
  }

  /**
   * At the end of a test process: its list, or (a recording run) the archive's other classes. Only from a process whose
   * tests passed: one that failed may have stopped short of most of them, and a suite whose first tests all fail would
   * otherwise get a cache of little use. One list a test class: a suite's first processes run a few classes' tests, which
   * load much the same. Not from a worker ({@link TestWorker}), whose classes are those of all its units: the launcher
   * asks it for none, as it does a listing.
   */
  static void finish(int code) {
    String file = System.getProperty("apksim.aotLoad");
    if (file != null) loadAll(Path.of(file));
    if (LOADED == null || LOADED.isEmpty() || code != 0 || Boolean.getBoolean("apksim.instrument.log")) return;
    Path dir = Path.of(LISTS);
    String first = firstTest();
    String testClass = first.contains("#") ? first.substring(0, first.indexOf('#')) : first;
    String name = UUID.nameUUIDFromBytes(testClass.getBytes(StandardCharsets.UTF_8)).toString();
    if (Files.exists(dir.resolve(name))) return;
    Path tmp = dir.resolve("." + name + "-" + ProcessHandle.current().pid());
    try {
      if (!Files.isDirectory(dir)) {
        prune(dir.getParent());
        Files.createDirectories(dir);
      }
      List<String> lines = new ArrayList<>();
      lines.add((System.nanoTime() - START) / 1_000_000 + " " + first);
      lines.addAll(new TreeSet<>(LOADED));
      Files.write(tmp, lines, StandardCharsets.UTF_8);
      Files.move(tmp, dir.resolve(name), StandardCopyOption.REPLACE_EXISTING);  // (a name no glob misses, once whole)
    } catch (IOException | RuntimeException e) {
      // The next process's list does as well.
    }
  }

  /** The first test of {@code -e class}, escaped as it was given, or "" (a name with a line break is none). */
  private static String firstTest() {
    String list = System.getProperty("apksim.instrument.class", "");
    int end = 0;
    while (end < list.length() && list.charAt(end) != ',') end += list.charAt(end) == '\\' ? 2 : 1;
    String first = list.substring(0, Math.min(end, list.length())).trim();
    return first.indexOf('\n') >= 0 || first.indexOf('\r') >= 0 ? "" : first;
  }

  /** The lists in {@code dir}, those that can be read. */
  static List<Run> runs(Path dir) {
    List<Run> out = new ArrayList<>();
    if (!Files.isDirectory(dir, LinkOption.NOFOLLOW_LINKS)) return out;
    try (DirectoryStream<Path> ds = Files.newDirectoryStream(dir, p -> !p.getFileName().toString().startsWith("."))) {
      for (Path p : ds) {
        if (!Files.isRegularFile(p, LinkOption.NOFOLLOW_LINKS) || Files.size(p) > MAX_LIST) continue;
        try {
          List<String> lines = Files.readAllLines(p, StandardCharsets.UTF_8);
          String[] head = lines.isEmpty() ? new String[0] : lines.get(0).split(" ", 2);
          if (head.length == 2) out.add(new Run(Long.parseLong(head[0]), head[1], lines.subList(1, lines.size())));
        } catch (IOException | NumberFormatException e) {
          // not a list
        }
      }
    } catch (IOException e) {
      // what was read so far
    }
    return out;
  }

  /** Loads the named classes without initializing them (no app code runs), so that the recording lists them. */
  private static void loadAll(Path file) {
    int n = 0, failed = 0;
    try {
      for (String name : Files.readAllLines(file, StandardCharsets.UTF_8)) {
        try {
          Class.forName(name.replace('/', '.'), false, ClassLoader.getSystemClassLoader());
          n++;
        } catch (Throwable e) {
          failed++;  // a superclass the APKs lack: not archived, and the tests that want it fail as they would
        }
      }
    } catch (IOException e) {
      System.err.println("[apksim] apk-aot: cannot read the class list: " + e);
    }
    System.err.printf("[apksim] apk-aot: %d classes loaded to record, %d could not be%n", n, failed);
  }

  /** Lists no process has added to for two days. Kept until then: a retrained runtime's cache is built from them at once. */
  private static void prune(Path root) {
    if (!Files.isDirectory(root, LinkOption.NOFOLLOW_LINKS)) return;
    long now = System.currentTimeMillis();
    try (DirectoryStream<Path> ds = Files.newDirectoryStream(root)) {
      for (Path dir : ds) {
        if (Files.isDirectory(dir, LinkOption.NOFOLLOW_LINKS)
            && now - Files.getLastModifiedTime(dir, LinkOption.NOFOLLOW_LINKS).toMillis() > STALE_MS) {
          delete(dir);
        }
      }
    } catch (IOException e) {
      // next time
    }
  }

  private static void delete(Path dir) throws IOException {
    if (!Files.isDirectory(dir, LinkOption.NOFOLLOW_LINKS)) return;
    try (DirectoryStream<Path> ds = Files.newDirectoryStream(dir)) {
      for (Path p : ds) if (!Files.isDirectory(p, LinkOption.NOFOLLOW_LINKS)) Files.deleteIfExists(p);
    }
    Files.deleteIfExists(dir);
  }
}
