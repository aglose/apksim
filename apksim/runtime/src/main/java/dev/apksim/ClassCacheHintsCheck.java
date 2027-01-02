package dev.apksim;

import java.io.IOException;
import java.nio.file.DirectoryStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.nio.file.StandardOpenOption;
import java.nio.file.attribute.FileTime;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeSet;
import java.util.function.Predicate;

/**
 * Checks what the class cache keeps of an app across a change of its key, and the key itself
 * (scripts/check-class-cache-hints.sh, CI). The key ({@link ClassCache#runtimeHash}) changes with the translator, and
 * the first launch under a new one translates every class: the load hints (the classes the app loaded, in order) let it
 * translate them ahead on other threads, so they outlive the key. One process per mode: the key is worked out once per
 * process.
 * <ul>
 *   <li>{@code cache ROOT}: {@link AppClasses#hintsUsable} refuses another build's list (in R8's names) and takes a
 *       rebuilt build's, whose own names can be a minority of its package's list; both of its rules are checked at
 *       their bounds (a quarter of the sample, names for one in 50 of the APK's classes). A cache with no list of its
 *       own borrows the newest file among the other keys' folders, without touching it, and its first save writes the
 *       borrowed names; its own list wins over a newer one elsewhere. Opening a cache sets the time of its folder,
 *       with a list or without one, and of its own list (a launch that finds every class cached saves nothing, and
 *       the sweeps judge both by their times). A save's sweep drops the current folder's lists unused for 14 days,
 *       links the lists under 14 days old of a key's folder unused for a day into the current folder, never over one
 *       it has (a rename would replace it), keeping their time, then drops that folder, and leaves a folder used
 *       within the day. The times sit either side of each bound (an hour for the day, a day for the 14 days), so a
 *       sweep that judged by other spans would fail.
 *   <li>{@code key} prints the key, in a process that never noted its jar (a tool, another check: the guard below
 *       is off); {@code copy KEY} and {@code reordered KEY}, run from a copy of the jar in another folder or from
 *       another machine's build of the same classes (its entries in another order, with another time), must find the
 *       same one with the guard on (scripts/build.sh's jar adds the files in the order the file system lists them,
 *       which differs between machines).
 *   <li>{@code swap time|size JAR}, run from the copy of the jar at JAR, renames a file of another time (or size) over
 *       it after {@link ClassCache.JarNote#note}, as scripts/build.sh renames a new jar over the one instances run: the
 *       process must keep no classes (no key, no cache), or the old translator's would be filed under the new key.
 * </ul>
 */
public final class ClassCacheHintsCheck {
  private static final long MINUTE = 60_000L, HOUR = 60 * MINUTE, DAY = 24 * HOUR;
  /** File times may be kept to the second (or two) on some file systems. */
  private static final long SLACK = 2_000L;
  private static final byte[] HASH = {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16};
  private static final byte[] CODE = {(byte) 0xca, (byte) 0xfe, 1, 2, 3};

  private ClassCacheHintsCheck() {}

  public static void main(String[] a) throws Exception {
    // First thing, as Main does: the jar this process runs, which runtimeHash compares. Not in `key`, a process that
    // never noted its jar, which must have a key all the same.
    if (!a[0].equals("key")) ClassCache.JarNote.note();
    System.setProperty("apksim.quiet", "true");
    switch (a[0]) {
      case "cache" -> cache(Path.of(a[1]));
      case "key" -> System.out.println(key("the jar, in a process that never noted it (a tool, another check)"));
      case "copy" -> sameKey(a[1], "a copy of the jar in another folder", "the key must not depend on its folder");
      case "reordered" -> sameKey(a[1], "a copy of the jar with its entries in another order and of another time", "the"
          + " key must hash the jar's entries by name and content alone, in name order (scripts/build.sh's jar adds"
          + " them in file-system order, which differs between machines, with the time of the build)");
      case "swap" -> swap(a[1], Path.of(a[2]));
      default -> fail("unknown mode " + a[0]);
    }
  }

  private static void cache(Path base) throws IOException {
    usable(1, 64, 2123, 34818, false, "another build's list, in R8's names (1 of 64 sampled names a class of the APK,"
        + " about 33 of its 34818)");
    usable(15, 64, 8992, 7239, true, "a rebuilt build's list, its own names a minority of its package's (about 2107"
        + " of the APK's 7239 classes)");
    usable(12, 64, 14915, 11199, true, "a rebuilt build's list, its own names a minority of its package's (about 2796"
        + " of the APK's 11199 classes)");
    usable(16, 64, 100, 1_000_000, true, "a short list, a quarter of its sampled names classes of the APK");
    usable(15, 64, 100, 1_000_000, false, "a short list, under a quarter of its sampled names classes of the APK and"
        + " those about 23 of its 1000000");
    usable(0, 0, 0, 34818, true, "an empty list (nothing sampled)");
    // The second rule at its bound: 2 of 64 sampled names over a list of 16000 is about 500, one in 50 of 25000.
    usable(2, 64, 16000, 25000, true, "a list whose names make one in 50 of the APK's classes (about 500 of 25000)");
    usable(2, 64, 15999, 25000, false, "a list whose names make just under one in 50 of the APK's classes");
    String key = key("the jar");
    long now = System.currentTimeMillis();
    own(base.resolve("own"), key, now);
    borrow(base.resolve("borrow"), key, now);
    sweep(base.resolve("sweep"), key, now);
    System.out.println("ok cache");
  }

  private static void usable(int found, int sampled, int size, long classes, boolean want, String what) {
    if (AppClasses.hintsUsable(found, sampled, size, classes) != want) {
      fail("AppClasses.hintsUsable(" + found + ", " + sampled + ", " + size + ", " + classes + ") is " + !want
          + ": " + what + " would be " + (want ? "refused" : "used") + " as load hints");
    }
  }

  /** A cache with a list of its own: it reads that one, and opening marks the folder and the list in use. */
  private static void own(Path root, String key, long now) throws IOException {
    Path classes = root.resolve("classes"), dir = classes.resolve(key);
    Path mine = plant(dir, "p.pkg.classes", "p/Own\n", now - 3 * DAY);
    Path newer = plant(classes.resolve("other"), "p.pkg.classes", "p/Other\n", now - MINUTE);
    age(dir, now - 2 * DAY);  // last: planting the list set the folder's time
    long before = System.currentTimeMillis();
    ClassCache c = open(root);
    if (!c.hints().equals(List.of("p/Own"))) {
      fail("a cache with load hints of its own read " + c.hints() + ", not its own [p/Own] (another key's list is"
          + " newer)");
    }
    if (time(dir) < before - SLACK) {
      fail("opening a cache left its folder's time " + ago(dir) + " ago, with nothing saved: a launch that finds every"
          + " class cached writes nothing there, and another key's sweep drops a folder unused for a day");
    }
    if (time(mine) < before - SLACK) {
      fail("the cache's own load hints, read at open, kept their time from " + ago(mine) + " ago: a save rewrites the"
          + " list only when the app loads a class it does not name, and the sweep drops lists unused for 14 days");
    }
    if (!about(time(newer), now - MINUTE)) fail("opening a cache changed the time of another key's list");
  }

  /** A cache with no list of its own takes the newest under another key, read only, and saves it as its own. */
  private static void borrow(Path root, String key, long now) throws IOException {
    Path classes = root.resolve("classes"), dir = classes.resolve(key);
    // Folder names no key can have (a key is hex).
    Path older = plant(classes.resolve("key-x"), "p.pkg.classes", "p/Old1\np/Old2\n", now - 2 * HOUR);
    Path newer = plant(classes.resolve("key-y"), "p.pkg.classes", "p/New1\np/New2\n", now - HOUR);
    // The newer list's folder is the older one: a folder's time is set by any launch of its key, of any app.
    age(classes.resolve("key-x"), now - 10 * MINUTE);
    age(classes.resolve("key-y"), now - 3 * HOUR);
    ClassCache c = open(root);
    List<String> borrowed = List.of("p/New1", "p/New2");
    if (!c.hints().equals(borrowed)) {
      fail("a cache with no load hints of its own read " + c.hints() + ", not the newest list under another key "
          + borrowed + " (newest by the list's own time; the older list's folder is the newer)");
    }
    if (!about(time(newer), now - HOUR) || !about(time(older), now - 2 * HOUR)) {
      fail("borrowing another key's load hints changed the time of its list: only the cache's own list is marked in"
          + " use");
    }
    c.loaded("p/New1");  // a class the borrowed list names
    c.put(0, "p/T", CODE, Map.of(), () -> HASH);  // a translation, which is what makes the first save
    ClassCache.flush();
    List<String> saved = lines(dir.resolve("p.pkg.classes"));
    if (!borrowed.equals(saved)) {
      fail("the first save of a cache with borrowed load hints wrote " + (saved == null ? "no list" : saved)
          + " into its own folder, not the borrowed names " + borrowed + " (its launch loaded no class they do not"
          + " name): borrowed hints are not this key's until a save writes them");
    }
    c.loaded("p/Third");
    ClassCache.flush();
    saved = lines(dir.resolve("p.pkg.classes"));
    if (!List.of("p/New1", "p/New2", "p/Third").equals(saved)) {
      fail("a save after the app loaded a new class wrote " + saved + ", not [p/New1, p/New2, p/Third]");
    }
    if (!Files.exists(newer)) {
      fail("a save's sweep removed the folder of the list the cache borrowed, used 3 hours ago: it must leave a key's"
          + " folder used within the day");
    }
    if (!borrowed.equals(lines(newer)) || !about(time(newer), now - HOUR)) {
      fail("saving a cache with borrowed load hints changed the list it borrowed them from");
    }
  }

  /**
   * A save's sweep: it drops the current folder's lists unused for 14 days, and keeps the recent ones of the other
   * keys' folders it drops, never over the current folder's. The cache is for an app with no list under any key, whose
   * opening must still mark its folder in use.
   */
  private static void sweep(Path root, String key, long now) throws IOException {
    Path classes = root.resolve("classes"), dir = classes.resolve(key);
    Path old = classes.resolve("old"), recent = classes.resolve("recent");
    plant(dir, "q.pkg.classes", "q/Own\n", now - HOUR);  // this key's own lists for other apps
    plant(dir, "u.pkg.classes", "u/1\n", now - 15 * DAY);
    plant(dir, "v.pkg.classes", "v/1\n", now - 13 * DAY);
    plant(old, "r.pkg.classes", "r/1\nr/2\n", now - 13 * DAY);
    plant(old, "s.pkg.classes", "s/1\n", now - 15 * DAY);
    plant(old, "q.pkg.classes", "q/Old\n", now - 3 * DAY);
    plant(old, "0123.pack", "x", now - 3 * DAY);
    plant(recent, "t.pkg.classes", "t/1\n", now - 3 * DAY);
    plant(recent, "4567.pack", "y", now - 3 * DAY);
    age(dir, now - 2 * DAY);  // last: planting the files set the folders' times
    age(old, now - DAY - HOUR);
    age(recent, now - DAY + HOUR);
    long before = System.currentTimeMillis();
    ClassCache c = open(root);
    if (!c.hints().isEmpty()) fail("a cache for an app with no load hints under any key read " + c.hints());
    if (time(dir) < before - SLACK) {
      fail("opening a cache with no load hints, of its own or to borrow, left its folder's time " + ago(dir) + " ago:"
          + " the folder is in use whether or not the app has a list, and another key's sweep drops it after a day");
    }
    c.loaded("p/New");
    ClassCache.flush();
    if (!List.of("p/New").equals(lines(dir.resolve("p.pkg.classes")))) {
      fail("the save wrote no load hints into " + root.relativize(dir) + ": the cache's folder must be named"
          + " runtimeHash() (" + key + ")");
    }
    // Which folders went first, so that a sweep judging folders by another span is named as such.
    if (Files.exists(old)) {
      Set<String> rest = names(old);
      fail("the sweep left a key's folder unused for 25 hours" + (rest.isEmpty() ? " (emptied, not removed)" : ": "
          + rest) + ": folders unused for a day go");
    }
    Set<String> left = Files.isDirectory(recent) ? names(recent) : Set.of();
    List<String> recentList = lines(recent.resolve("t.pkg.classes"));
    if (!left.equals(Set.of("4567.pack", "t.pkg.classes")) || !List.of("t/1").equals(recentList)) {
      fail("the sweep changed a key's folder used 23 hours ago (left " + left + "): only folders unused for a day go");
    }
    if (Files.exists(dir.resolve("t.pkg.classes"))) {
      fail("the sweep carried load hints over from a key's folder used 23 hours ago, which it must leave as it is");
    }
    Path carried = dir.resolve("r.pkg.classes");
    List<String> linked = lines(carried);
    if (!List.of("r/1", "r/2").equals(linked)) {
      fail("the sweep did not carry an old key's load hints 13 days old into the current folder (found "
          + (linked == null ? "none" : linked) + "): the first launch of that app under this key would speculate");
    }
    if (!about(time(carried), now - 13 * DAY)) {
      fail("the sweep gave the load hints it carried over a new time (" + ago(carried) + " ago, not 13 days): they"
          + " must go 14 days after their app last ran, as under the old key, not live on with each new key");
    }
    if (Files.exists(dir.resolve("s.pkg.classes"))) {
      fail("the sweep carried an old key's load hints 15 days old into the current folder: lists unused for 14 days"
          + " go");
    }
    List<String> kept = lines(dir.resolve("q.pkg.classes"));
    if (!List.of("q/Own").equals(kept)) {
      fail("the sweep replaced the current folder's own load hints [q/Own] with an old key's " + kept + ": it must"
          + " link a list over only where the folder has none (a rename replaces a list another process just saved)");
    }
    // The current folder's own lists go after 14 days unused too (what marking a list in use at open is for).
    if (Files.exists(dir.resolve("u.pkg.classes"))) {
      fail("the sweep kept load hints of the current folder unused for 15 days: lists unused for 14 days go");
    }
    if (!List.of("v/1").equals(lines(dir.resolve("v.pkg.classes")))) {
      fail("the sweep dropped load hints of the current folder used 13 days ago: only lists unused for 14 days go");
    }
  }

  /** The key, or a failure: from a jar no one replaced there must be one. */
  private static String key(String what) {
    String key = ClassCache.runtimeHash();
    if (key == null) {
      fail("no key from " + what + ": ClassCache.runtimeHash() is null though no one replaced the jar (the jar guard,"
          + " ClassCache.JarNote, may withhold it only when someone did)");
    }
    return key;
  }

  private static void sameKey(String expected, String what, String why) {
    String key = key(what);
    if (!key.equals(expected)) {
      fail("the key from " + what + " is " + key + ", not " + expected + " as from the jar itself: " + why);
    }
    System.out.println("ok " + what);
  }

  /**
   * Renames a file over the jar this process runs, after it noted the jar, and checks that it keeps no classes. Only
   * the copy named JAR, which this process must be running from: never a checkout's jar.
   */
  private static void swap(String how, Path jar) throws Exception {
    Path running = Path.of(ClassCache.class.getProtectionDomain().getCodeSource().getLocation().toURI());
    if (!Files.isSameFile(running, jar)) fail("swap replaces only the copy of the jar it runs from, not " + running);
    if (!how.equals("time") && !how.equals("size")) fail("swap time|size, not " + how);
    // Loaded and initialized before its file goes: what is left of this mode needs no other class of the jar.
    Class.forName(ClassCache.class.getName());
    Predicate<String> keyed = ClassCache::keyPart;
    FileTime t = Files.getLastModifiedTime(jar);
    long size = Files.size(jar);
    Path next = jar.resolveSibling("apksim.jar.next");
    Files.copy(jar, next);
    if (how.equals("time")) {
      Files.setLastModifiedTime(next, FileTime.fromMillis(t.toMillis() - HOUR));  // a new build of the same size
    } else {
      Files.write(next, new byte[16], StandardOpenOption.APPEND);  // a zip reader passes over bytes after its end
      Files.setLastModifiedTime(next, t);  // and of the same time
    }
    Files.move(next, jar, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
    boolean timeChanged = time(jar) != t.toMillis(), sizeChanged = Files.size(jar) != size;
    if (timeChanged != how.equals("time") || sizeChanged != how.equals("size")) {
      fail("the file renamed over the jar differs in time " + timeChanged + " and in size " + sizeChanged + ": the"
          + " check would not test what it says");
    }
    // The new file is a jar the key can be read from: no key below is the guard's doing, not an unreadable file's.
    if (ClassCache.computeRuntimeHash(keyed, true, Runtime.version().feature()) == null) {
      fail("no key can be read from the jar renamed over this process's: the check would prove nothing");
    }
    String what = how.equals("time") ? "a file of the same size and another time" : "a file of the same time and"
        + " another size";
    String key = ClassCache.runtimeHash();
    if (key != null) {
      fail("apksim.jar was replaced by " + what + " after the process noted it, and runtimeHash() still gives a key ("
          + key + "): the jar guard (ClassCache.JarNote) missed it, and this process would file the old translator's"
          + " classes under the new jar's key");
    }
    System.setProperty("apksim.cacheRoot", jar.resolveSibling("cache").toString());  // in the check's folder, if any
    if (ClassCache.open(new String[] {"k1"}, "p.pkg") != null) {
      fail("ClassCache.open gave a cache after apksim.jar was replaced by " + what + ": with no key, no classes are"
          + " kept");
    }
    System.out.println("ok swap " + how);
  }

  private static ClassCache open(Path root) {
    System.setProperty("apksim.cacheRoot", root.toString());  // read at each open
    ClassCache c = ClassCache.open(new String[] {"k1"}, "p.pkg");
    if (c == null) fail("no cache (ClassCache.open gave null)");
    return c;
  }

  private static Path plant(Path dir, String name, String text, long time) throws IOException {
    Files.createDirectories(dir);
    Path f = dir.resolve(name);
    Files.writeString(f, text);
    age(f, time);
    return f;
  }

  private static void age(Path p, long time) throws IOException {
    Files.setLastModifiedTime(p, FileTime.fromMillis(time));
  }

  private static long time(Path p) throws IOException {
    return Files.getLastModifiedTime(p).toMillis();
  }

  private static boolean about(long time, long want) {
    return Math.abs(time - want) <= SLACK;
  }

  private static String ago(Path p) throws IOException {
    long ms = System.currentTimeMillis() - time(p);
    return ms >= DAY ? ms / DAY + " days" : ms >= HOUR ? ms / HOUR + " hours" : ms / 1000 + " s";
  }

  /** The lines of a file, or null when there is none. */
  private static List<String> lines(Path f) throws IOException {
    return Files.isRegularFile(f) ? Files.readAllLines(f) : null;
  }

  private static Set<String> names(Path dir) throws IOException {
    Set<String> s = new TreeSet<>();
    try (DirectoryStream<Path> d = Files.newDirectoryStream(dir)) {
      for (Path p : d) s.add(p.getFileName().toString());
    }
    return s;
  }

  private static void fail(String why) {
    System.err.println("FAIL: " + why);
    System.exit(1);
  }
}
