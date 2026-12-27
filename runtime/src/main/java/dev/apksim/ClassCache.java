package dev.apksim;

import java.io.ByteArrayOutputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.lang.invoke.MethodHandles;
import java.lang.invoke.VarHandle;
import java.nio.ByteBuffer;
import java.nio.channels.FileChannel;
import java.nio.charset.StandardCharsets;
import java.nio.file.DirectoryStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.nio.file.StandardOpenOption;
import java.nio.file.attribute.FileTime;
import java.util.ArrayList;
import java.util.Enumeration;
import java.util.HashMap;
import java.util.IdentityHashMap;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.function.Supplier;
import java.util.function.ToIntFunction;
import java.util.zip.CRC32;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

/**
 * Translated classes kept between launches. There is one pack per DEX file, named by the DEX's CRC, so a rebuilt
 * APK reuses the classes of every DEX file that did not change (debug builds put each library in its own).
 *
 * <p>A DEX file whose CRC is new is not all new: a rebuilt debug app changes the checksum of nearly every file while
 * ~99.7% of its classes are what they were (a string added anywhere moves every index after it). So each saved
 * class is also recorded in an index, by a hash of its own definition with the indices resolved to names
 * ({@link dev.apksim.dex.ClassHash}), pointing at the pack that holds it. A class missing from its DEX file's pack is
 * looked up there, and a hit is used and copied into the new pack, so the next launch of this build takes the
 * ordinary path. {@code -Dapksim.classContent=false} turns it off.
 *
 * <p>A translation reads two things outside its own class: whether each class it calls is an interface, and, for a
 * super call that names an interface, the superclasses and interfaces on the way to it (AppClasses keeps each of
 * those as 14 bits of a hash, under two keys that start with NUL). Each entry records those answers and is used only while they
 * still hold, so a pack stays valid whatever the other DEX files
 * now contain. Packs live under a directory named for the translator's build and the class path ({@link
 * #runtimeHash}), since a different translator writes different code; a release that leaves the translator alone keeps
 * every app's translated classes.
 *
 * <p>It also remembers which classes each app loaded, in order, so the next launch can translate the ones whose DEX
 * file changed on other threads while the framework starts ({@link #hints}).
 */
final class ClassCache {
  private static final int MAGIC = 0x41584332; // "AXC2"
  /** An owner's answer: an app class, an app interface, or not an app class (the framework, which is fixed). */
  static final byte CLASS = 0, INTERFACE = 1, NOT_APP = 2;

  private record Entry(ByteBuffer pack, int offset, int length, String[] owners, byte[] answers) {}

  /**
   * A pack file, mapped: the magic, the number of classes, where the table is, whether every class of the DEX file was
   * translated into it ({@link #whole}, 1 or 0); the classes (name, recorded answers,
   * bytes) one after another; the table, a name's hash and its class's offset, sorted by hash. A class is read when it is asked
   * for: reading every entry into a map as the pack was opened cost each test process its packs' whole size in strings
   * (a pack holds what every test loaded, or the whole DEX file once `apksim --prepare` filled it), for the part it uses.
   */
  private static final class Pack {
    static final int HEAD = 16;
    static final long TOUCH_SKIP_MS = 300_000L;
    static final Pack NONE = new Pack(null, 0, 0, false, null);
    private final ByteBuffer b;
    final int count;
    private final int table;
    final boolean whole;
    /** Which file this was (its inode where there is one, and size): another is there once a process saved. */
    private final Object file;
    private final ConcurrentHashMap<String, Entry> read = new ConcurrentHashMap<>();

    private Pack(ByteBuffer b, int count, int table, boolean whole, Object file) {
      this.b = b;
      this.count = count;
      this.table = table;
      this.whole = whole;
      this.file = file;
    }

    /** A pack that cannot be used holds nothing, but knows which file it was: looked at again only once that is replaced. */
    static Pack open(Path path, boolean touch) {
      if (!Files.isRegularFile(path)) return NONE;
      Object file = null;
      long mtime = 0;
      try {
        var a = Files.readAttributes(path, java.nio.file.attribute.BasicFileAttributes.class);
        file = identity(a);
        mtime = a.lastModifiedTime().toMillis();
      } catch (IOException ignored) {
      }
      try (FileChannel ch = FileChannel.open(path, StandardOpenOption.READ)) {
        // Windows refuses a rename over a mapped pack, even by its reader. A save can
        // extend the same pack several times during one launch. Keep a private snapshot.
        ByteBuffer b;
        if (HostOs.WINDOWS) {
          b = ByteBuffer.allocateDirect(Math.toIntExact(ch.size()));
          while (b.hasRemaining()) if (ch.read(b) < 0) throw new IOException("short pack");
          b = b.flip().asReadOnlyBuffer();
        } else {
          b = ch.map(FileChannel.MapMode.READ_ONLY, 0, ch.size());
        }
        if (b.getInt(0) != MAGIC) return new Pack(null, 0, 0, false, file);
        int count = b.getInt(4), table = b.getInt(8);
        if (count < 0 || table < HEAD || (long) table + 8L * count != ch.size()) throw new IOException("not whole");
        // Touching the file marks it as in use for sweep(). Skip when already touched within TOUCH_SKIP_MS so warm
        // launches do not issue a filesystem write per DEX pack; capPacks() widens its 1 h guard by TOUCH_SKIP_MS.
        // Not a beamed instance's, nor a pack of the seed (read only, and an earlier build's packs are never judged by it).
        long now = System.currentTimeMillis();
        if (touch && (mtime == 0 || now - mtime > TOUCH_SKIP_MS)) {
          try {
            Files.setLastModifiedTime(path, FileTime.fromMillis(now));
          } catch (IOException e) {
            // a read-only cache: used as it is
          }
        }
        return new Pack(b, count, table, b.getInt(12) == 1, file);
      } catch (IOException | RuntimeException e) {
        System.err.println("[apksim] ignoring damaged class cache " + path.getFileName() + ": " + e);
        return new Pack(null, 0, 0, false, file);
      }
    }

    private static Object identity(java.nio.file.attribute.BasicFileAttributes a) {
      return a.fileKey() + "/" + a.size();
    }

    private static Object identity(Path path) {
      try {
        return identity(Files.readAttributes(path, java.nio.file.attribute.BasicFileAttributes.class));
      } catch (IOException e) {
        return null;
      }
    }

    /** Whether the file there now is another than this one: a process saved classes since. */
    boolean replaced(Path path) {
      Object now = identity(path);
      return now != null && !now.equals(file);
    }

    /** The class's entry, or null. Thread-safe: the mapped buffer is read-only and {@link #read} is concurrent. */
    Entry get(String name) {
      if (count == 0) return null;
      Entry e = read.get(name);
      if (e != null) return e;
      try {
        int h = name.hashCode(), lo = 0, hi = count;
        while (lo < hi) {
          int mid = (lo + hi) >>> 1;
          if (b.getInt(table + 8 * mid) < h) lo = mid + 1;
          else hi = mid;
        }
        for (; lo < count && b.getInt(table + 8 * lo) == h; lo++) {
          ByteBuffer d = b.duplicate().position(b.getInt(table + 8 * lo + 4));
          if (!readString(d).equals(name)) continue;
          String[] owners = new String[d.getShort() & 0xffff];
          byte[] answers = new byte[owners.length];
          for (int j = 0; j < owners.length; j++) {
            owners[j] = readString(d);
            answers[j] = d.get();
          }
          int len = d.getInt();
          if (len < 0 || len > table - d.position()) throw new IllegalArgumentException("an entry of " + len + " bytes");
          e = new Entry(b, d.position(), len, owners, answers);
          Entry prev = read.putIfAbsent(name, e);
          return prev != null ? prev : e;
        }
      } catch (RuntimeException ex) {
        System.err.println("[apksim] damaged class cache entry " + name + ": " + ex);
      }
      return null;
    }

    /** Calls {@code out} with each class's name and where its entry starts and ends, in file order. */
    void each(Span out) {
      if (count == 0) return;
      ByteBuffer d = b.duplicate().position(HEAD);
      for (int i = 0; i < count; i++) {
        int start = d.position();
        String name = readString(d);
        for (int n = d.getShort() & 0xffff; n > 0; n--) d.position(d.position() + 3 + (d.getShort(d.position()) & 0xffff));
        int len = d.getInt();
        d.position(d.position() + len);
        out.entry(name, start, d.position());
      }
    }

    interface Span {
      void entry(String name, int start, int end);
    }
  }

  /** {@code hash} is known for a class found by content; a translated one carries {@code lazy}, worked out at the save. */
  private record Fresh(byte[] bytes, String[] owners, byte[] answers, byte[] hash, Supplier<byte[]> lazy) {}

  /** A class's content hash as a map key. */
  private record Hash(long a, long b) {
    static Hash of(byte[] h) {
      ByteBuffer bb = ByteBuffer.wrap(h);
      return new Hash(bb.getLong(), bb.getLong());
    }
  }

  /** The caches this process opened (the app's, and a test APK's), for {@link #flush} on the way out. */
  private static final List<ClassCache> OPEN = new java.util.concurrent.CopyOnWriteArrayList<>();

  private final Path dir;
  /** Read only, where dir has nothing yet: a beamed instance's build cache (BeamSandbox), else null. */
  private final Path seed;
  /** Read only: earlier builds' class folders (a beamed instance's, issue 578), the content lookup's other source. */
  private final List<Path> siblings;
  private final Object saving = new Object();
  private static final VarHandle PACKS = MethodHandles.arrayElementVarHandle(Pack[].class);

  /** The packs, one per DEX file. Only {@link #slot} changes these, by putting longer copies in their place. */
  private String[] keys;
  private volatile Pack[] loaded;
  private Map<String, Fresh>[] fresh;
  /** When each pack's file was last looked at for another process's save ({@link #renewed}). */
  private long[] checked;
  private final Path hintFile;
  private final LinkedHashSet<String> hints = new LinkedHashSet<>();
  private volatile List<String> previous;
  private volatile Set<String> previousSet = Set.of();
  private final boolean content;
  private final Path indexFile;
  /** Content hash to the key of the pack holding that class; read when the first class misses its own pack. */
  private Map<Hash, String> index;
  /**
   * Earlier builds' index entries (read only, beam): consulted after {@link #index}, never written out. Read on a thread
   * of its own as the cache opens (issue 583: under the cache's lock at the first lookup, every class load waited).
   */
  private final java.util.concurrent.CompletableFuture<Map<Hash, String>> siblingIndex;
  private final Map<String, Pack> otherPacks = new HashMap<>();
  private final Map<Hash, String> indexAdds = new HashMap<>();
  /**
   * A test run (issue 602): many processes start together on an empty cache, and each hashed every class it had
   * translated, on up to 6 threads for up to 1.5 s at its exit, for an index only a later build of the app reads.
   * Test processes hash on one thread and for 150 ms at exit; what is left stays unindexed (a later build
   * translates it again).
   */
  private static final boolean TEST_RUN = System.getProperty("apksim.instrument") != null;
  private volatile boolean exiting;
  private int hintsSaved;
  private int unsaved;
  private final AtomicInteger hits = new AtomicInteger();

  int hits() {
    return hits.get();
  }
  /** How many of {@link #hits} came from another build's pack, by content. */
  int contentHits;

  @SuppressWarnings("unchecked")
  private ClassCache(Path dir, Path seed, List<Path> siblings, String[] keys, String pkg) {
    this.dir = dir;
    this.seed = seed;
    this.siblings = siblings;
    this.keys = keys;
    content = Boolean.parseBoolean(System.getProperty("apksim.classContent", "true"))
        && !Boolean.getBoolean("apksim.debugInfo") && dev.apksim.dex.Coverage.cacheKey().isEmpty()
        && !dev.apksim.dex.MethodCounts.ON
        && pkg != null && !pkg.isEmpty();
    indexFile = pkg == null || pkg.isEmpty() ? null : dir.resolve(pkg + ".index");
    hintFile = pkg == null || pkg.isEmpty() ? null : dir.resolve(pkg + ".classes");
    Path hintsIn = hintFile == null ? null : read(hintFile.getFileName().toString());
    // A beamed build's first launch has no hints of its own: the newest earlier build's (issue 583) let the classes
    // its app loaded be looked up by content and translated on worker threads, as outside beam, where hints are kept
    // per package, rather than one by one on the main thread.
    boolean borrowed = false;
    if (hintFile != null && (hintsIn == null || !Files.isRegularFile(hintsIn))) {
      String name = hintFile.getFileName().toString();
      // Which classes an app loads does not depend on the translator: after a change to it (a new folder, below) the
      // last launch's list, kept under the folder of the translator before, predicts this one as well as its own would.
      // This build's first (local folders, a beamed build's own cache), then earlier builds' (siblings) as above.
      List<Path> parents = new ArrayList<>();
      parents.add(dir.getParent());
      if (seed != null) parents.add(seed.getParent());
      Path q = newestElsewhere(parents, name);
      for (Path sib : q == null ? siblings : List.<Path>of()) {
        Path s = sib.resolve(name);
        if (Files.isRegularFile(s, java.nio.file.LinkOption.NOFOLLOW_LINKS)) {
          q = s;
          break;
        }
      }
      if (q == null) {
        parents.clear();
        for (Path sib : siblings) parents.add(sib.getParent());
        q = newestElsewhere(parents, name);
      }
      if (q != null) {
        hintsIn = q;
        borrowed = true;
      }
    }
    if (hintsIn != null && Files.isRegularFile(hintsIn)) {
      try {
        hints.addAll(Files.readAllLines(hintsIn));
        // In use, for sweep(), as a pack is when read: a save rewrites the list only when the app loaded a class it did
        // not name, so an app that loads the same classes every time lost it two weeks after the last change.
        if (!borrowed && !BeamSandbox.ON && hintsIn.equals(hintFile)) {
          Files.setLastModifiedTime(hintsIn, FileTime.fromMillis(System.currentTimeMillis()));
        }
      } catch (IOException ignored) {
        // Hints only speed things up.
      }
    }
    // In use, for the sweeps of other translators' folders, which judge a folder by its own time: a launch that finds
    // every class cached writes nothing into it, and a --debug or coverage launch's sweep dropped it after a day.
    if (!BeamSandbox.ON) {
      try {
        Files.setLastModifiedTime(dir, FileTime.fromMillis(System.currentTimeMillis()));
      } catch (IOException ignored) {
        // not made yet (the first save makes it), or read only
      }
    }
    // Borrowed hints are not this build's yet: its first save writes them, or a build whose launch loaded only classes
    // the sibling named would keep none, and get no siblings once it has packs of its own (Serve.beamSiblings).
    hintsSaved = borrowed ? 0 : hints.size();
    previous = List.copyOf(hints);
    previousSet = Set.copyOf(hints);
    loaded = new Pack[keys.length];
    checked = new long[keys.length];
    fresh = new Map[keys.length];
    for (int i = 0; i < keys.length; i++) fresh[i] = new HashMap<>();
    if (content && indexFile != null && !siblings.isEmpty()) {
      siblingIndex = new java.util.concurrent.CompletableFuture<>();
      Thread t = new Thread(() -> {
        Map<Hash, String> m = Map.of();
        try {
          m = readSiblingIndexes();
        } finally {
          siblingIndex.complete(m);  // always: a lookup waits for it
        }
      }, "apksim-class-index");
      t.setDaemon(true);
      t.start();
    } else {
      siblingIndex = java.util.concurrent.CompletableFuture.completedFuture(Map.of());
    }
  }

  /**
   * The cache for these DEX files (keys from their CRCs), or null when it is off or this runtime is not a jar. Load
   * hints are kept under {@code hintName} (the package, or the package plus ".test" for its test APK).
   */
  static ClassCache open(String[] keys, String hintName) {
    return open(keys, hintName, false);
  }

  static ClassCache open(String[] keys, String hintName, boolean stripKotlinMetadata) {
    if (!Boolean.parseBoolean(System.getProperty("apksim.classCache", "true"))) return null;
    String runtime = runtimeHash();
    if (runtime == null) return null;
    // Classes translated with debug info (--debug) are kept apart, so neither kind is ever used for the other.
    if (Boolean.getBoolean("apksim.debugInfo")) runtime += "-debug";
    else if (!dev.apksim.dex.ClassTranslator.PEEPHOLE) runtime += "-raw";
    if (stripKotlinMetadata) runtime += "-nokm";
    runtime += dev.apksim.dex.Probes.cacheKey();  // test-impact recording: probed classes
    runtime += dev.apksim.dex.Coverage.cacheKey();  // coverage: classes with counters
    runtime += dev.apksim.dex.MethodCounts.cacheKey(keys);  // --record-profile: methods with counters
    // A maestro run (scripts/maestro.py, the launcher's APKSIM_MAESTRO_CLASSES): writes its own folder, kept between runs,
    // and reads the launcher's classes (the seed) and never writes them. Its folder is one APK's, so no other APK's
    // packs are read there.
    String maestro = System.getProperty("apksim.maestroClasses"), maestroSeed = System.getProperty("apksim.maestroSeed");
    Path root = BeamSandbox.ON ? BeamSandbox.classCacheRoot()
        : maestro != null ? Path.of(maestro) : Path.of(System.getProperty("apksim.cacheRoot"), "classes");
    Path seed = BeamSandbox.ON ? BeamSandbox.classCacheSeed()
        : maestro != null && maestroSeed != null ? Path.of(maestroSeed) : null;
    List<Path> siblings = new java.util.ArrayList<>();
    if (BeamSandbox.ON) for (Path p : BeamSandbox.classCacheSiblings()) siblings.add(p.resolve(runtime));
    ClassCache cache = new ClassCache(root.resolve(runtime), seed == null ? null : seed.resolve(runtime), siblings, keys, hintName);
    Thread saver = new Thread(cache::saveLoop, "apksim-class-cache");
    saver.setDaemon(true);
    saver.setPriority(Thread.MIN_PRIORITY);
    saver.start();
    OPEN.add(cache);
    if (maestro != null && !STOP_HOOK.getAndSet(true)) {
      // A maestro run is stopped with SIGTERM (scripts/maestro.py), which ends the JVM without flush(): what it translated
      // since the last idle save is saved here, within flush's hash budget.
      Runtime.getRuntime().addShutdownHook(new Thread(ClassCache::flush, "apksim-class-cache-stop"));
    }
    return cache;
  }

  /** Whether a maestro run's shutdown hook is in place (once per process). */
  private static final java.util.concurrent.atomic.AtomicBoolean STOP_HOOK = new java.util.concurrent.atomic.AtomicBoolean();

  /**
   * The caches of DEX files the app's class loaders open while it runs (DexLoading), by whether Kotlin's metadata is left
   * out: one for all files, as an app may open hundreds. Opened with the first such file, so a launch that loads no code
   * pays nothing. No load hints and no lookup by content: a file that changed is translated again.
   */
  private static final Map<Boolean, ClassCache> AT_RUN_TIME = new HashMap<>();

  /** The cache for DEX files loaded at run time, or null as {@link #open}. */
  static ClassCache atRunTime(boolean stripKotlinMetadata) {
    synchronized (AT_RUN_TIME) {
      ClassCache c = AT_RUN_TIME.get(stripKotlinMetadata);
      if (c == null && (c = open(new String[0], null, stripKotlinMetadata)) != null) AT_RUN_TIME.put(stripKotlinMetadata, c);
      return c;
    }
  }

  /** {@link #trimIdle} for those caches. */
  static void trimRunTime() {
    List<ClassCache> all;
    synchronized (AT_RUN_TIME) {
      all = List.copyOf(AT_RUN_TIME.values());
    }
    for (ClassCache c : all) c.trimIdle();
  }

  /** The index of the pack of this key, added if it is new. */
  @SuppressWarnings("unchecked")
  synchronized int slot(String key) {
    for (int i = 0; i < keys.length; i++) if (keys[i].equals(key)) return i;
    int n = keys.length;
    String[] k = java.util.Arrays.copyOf(keys, n + 1);
    Pack[] l = java.util.Arrays.copyOf(loaded, n + 1);
    Map<String, Fresh>[] f = java.util.Arrays.copyOf(fresh, n + 1);
    k[n] = key;
    f[n] = new HashMap<>();
    checked = java.util.Arrays.copyOf(checked, n + 1);
    keys = k;
    loaded = l;
    fresh = f;
    return n;
  }

  /** What the cached translation of a class was made from (its recorded questions), or null: there is none. */
  synchronized String[] owners(int dex, String name) {
    if (loaded[dex] == null) PACKS.setRelease(loaded, dex, openPack(packFile(keys[dex] + ".pack")));
    Entry e = loaded[dex].get(name);
    if (e == null && renewed(dex)) e = loaded[dex].get(name);
    Fresh f = fresh[dex].get(name);
    if (e == null || f == null) return f != null ? f.owners : e != null ? e.owners : null;
    // Translated again in this run, as the kept one no longer held: get() looks at both.
    LinkedHashSet<String> both = new LinkedHashSet<>(List.of(e.owners));
    both.addAll(List.of(f.owners));
    return both.toArray(new String[0]);
  }

  /** The newest file of this name in another folder of these (each holds a folder per translator), or null. */
  private static Path newestElsewhere(List<Path> parents, String name) {
    Path best = null;
    long bestTime = Long.MIN_VALUE;
    for (Path parent : parents) {
      if (parent == null || !Files.isDirectory(parent, java.nio.file.LinkOption.NOFOLLOW_LINKS)) continue;
      try (DirectoryStream<Path> folders = Files.newDirectoryStream(parent)) {
        for (Path f : folders) {
          Path q = f.resolve(name);
          if (!Files.isDirectory(f, java.nio.file.LinkOption.NOFOLLOW_LINKS) || !Files.isRegularFile(q, java.nio.file.LinkOption.NOFOLLOW_LINKS)) continue;
          long t = Files.getLastModifiedTime(q, java.nio.file.LinkOption.NOFOLLOW_LINKS).toMillis();
          if (t > bestTime) {
            best = q;
            bestTime = t;
          }
        }
      } catch (IOException | RuntimeException e) {
        // Hints only speed things up.
      }
    }
    return best;
  }

  /** Opens a pack; only a pack of this cache's own folder is touched (the seed and other folders are read only). */
  private Pack openPack(Path p) {
    return Pack.open(p, !BeamSandbox.ON && (seed == null || !p.startsWith(seed)));
  }

  /** A file of this cache to read: this process's own, else the seed's (a beamed instance's build cache). */
  private Path read(String name) {
    Path own = dir.resolve(name);
    return seed == null || Files.exists(own) ? own : seed.resolve(name);
  }

  /** A pack to read for the content lookup: this process's, the seed's, else an earlier build's (read only). */
  private Path packFile(String name) {
    Path p = read(name);
    if (Files.exists(p)) return p;
    for (Path s : siblings) {
      Path q = s.resolve(name);
      if (Files.isRegularFile(q)) return q;
    }
    return p;
  }

  /** Drops parsed pack indices on idle trim; reloaded lazily from the pack files if another class is loaded later. */
  void trimIdle() {
    previous = List.of();
    previousSet = Set.of();
    synchronized (saving) {
      synchronized (this) {
        for (int i = 0; i < loaded.length; i++) PACKS.setRelease(loaded, i, null);
        otherPacks.clear();
        index = null;
      }
    }
  }

  /** Flushes any unsaved classes/hints before idle trim so the background saver does not re-inflate DEX caches after trim. */
  static void saveBeforeTrim() {
    for (ClassCache cache : OPEN) {
      synchronized (cache.saving) {
        synchronized (cache) {
          if (cache.unsaved == 0) continue;
        }
        cache.save(Long.MAX_VALUE);
      }
    }
  }

  /** Classes the last launches of this app loaded, in the order they first loaded them. */
  List<String> hints() {
    return previous;
  }

  /** Notes that the app loaded this class, for the next launch's {@link #hints}. */
  void loaded(String name) {
    if (previousSet.contains(name)) return;
    synchronized (this) {
      if (hints.add(name)) unsaved++;
    }
  }

  /** Whether a usable translation of the class is cached. */
  boolean has(int dex, String name, ToIntFunction<String> answer, Supplier<byte[]> hash) {
    synchronized (this) {
      if (valid(dex, name, answer) != null || fresh[dex].containsKey(name)) return true;
      if (hash == null || !contentPossible()) return false;
    }
    byte[] h = hash.get(); // outside the lock: the walk is the slow part
    synchronized (this) {
      return fresh[dex].containsKey(name) || (h != null && byContent(dex, name, answer, h) != null);
    }
  }

  /** Whether a content lookup can find anything: it is on, and the index has an entry (read at the first ask). */
  private boolean contentPossible() {
    if (!content) return false;
    if (index == null) index = loadIndex();
    return !index.isEmpty() || !siblingIndex().isEmpty();
  }

  private static final long RECHECK_NANOS = 50_000_000L;

  private Entry valid(int dex, String name, ToIntFunction<String> answer) {
    if (loaded[dex] == null) PACKS.setRelease(loaded, dex, openPack(packFile(keys[dex] + ".pack")));
    Entry e = check(loaded[dex].get(name), answer);
    return e == null && renewed(dex) ? check(loaded[dex].get(name), answer) : e;
  }

  /**
   * Whether a test process found its pack's file replaced, and opened the new one. Test processes start together: what one
   * (or `apksim --prepare`, beside them) has saved since this one opened the pack is there for a look at the file, where
   * translating the class again costs ~50 times that.
   */
  private boolean renewed(int dex) {
    if (!TEST_RUN) return false;
    long now = System.nanoTime();
    if (checked[dex] != 0 && now - checked[dex] <= RECHECK_NANOS) return false;
    checked[dex] = now;
    Path f = packFile(keys[dex] + ".pack");
    if (!loaded[dex].replaced(f)) return false;
    PACKS.setRelease(loaded, dex, openPack(f));
    return true;
  }

  private static Entry check(Entry e, ToIntFunction<String> answer) {
    if (e == null) return null;
    for (int i = 0; i < e.owners.length; i++) {
      if (answer.applyAsInt(e.owners[i]) != e.answers[i]) return null;
    }
    return e;
  }

  /**
   * The entry of an identical class (by content hash) in a pack of another build, if the index knows one. A hit is
   * kept to be saved into this DEX file's own pack, so the next launch of this build need not look.
   */
  private Entry byContent(int dex, String name, ToIntFunction<String> answer, byte[] h) {
    if (!content || h == null) return null;
    if (fresh[dex].containsKey(name)) return null;  // taken meanwhile by another thread: callers look in `fresh`
    if (index == null) index = loadIndex();
    String key = index.get(Hash.of(h));
    if (key == null) key = siblingIndex().get(Hash.of(h));
    if (key == null || key.equals(keys[dex])) return null;
    Pack pack = otherPacks.get(key);
    if (pack == null) otherPacks.put(key, pack = openPack(packFile(key + ".pack")));
    Entry e = check(pack.get(name), answer);
    if (e == null) return null;
    byte[] bytes = new byte[e.length];
    e.pack.get(e.offset, bytes);
    fresh[dex].put(name, new Fresh(bytes, e.owners, e.answers, h, null));
    unsaved++;
    contentHits++;
    return e;
  }

  /** The cached translation of a class in DEX file {@code dex}, if its recorded answers still hold. */
  byte[] get(int dex, String name, ToIntFunction<String> answer, Supplier<byte[]> hash) {
    return (byte[]) get(dex, name, answer, hash, false);
  }

  /**
   * The same, and with {@code mapped} the pack's own bytes where a pack has the class (a read-only ByteBuffer, for
   * {@link MappedClass}), not a copy of them. A pack is only ever replaced by a rename, so a mapped one never changes.
   */
  Object get(int dex, String name, ToIntFunction<String> answer, Supplier<byte[]> hash, boolean mapped) {
    Pack[] packs = loaded;
    Pack p = dex < packs.length ? (Pack) PACKS.getAcquire(packs, dex) : null;
    if (p != null) {
      Entry e = check(p.get(name), answer);
      if (e != null) return hit(e, mapped);
    }
    synchronized (this) {
      Entry e = valid(dex, name, answer);
      if (e != null) return hit(e, mapped);
      Fresh f = fresh[dex].get(name);
      if (f != null) {
        // Translated or taken from another build's pack since the last save, and not yet in this one's pack.
        for (int i = 0; i < f.owners.length; i++) {
          if (answer.applyAsInt(f.owners[i]) != f.answers[i]) return null;
        }
        hits.incrementAndGet();
        return f.bytes.clone();
      }
      if (!contentPossible()) return null;
    }
    byte[] h = hash.get(); // outside the lock: the walk is the slow part
    synchronized (this) {
      Entry e = byContent(dex, name, answer, h);
      if (e != null) return hit(e, mapped);
      Fresh f = fresh[dex].get(name);  // put or found by another thread while this one hashed
      if (f == null) return null;
      for (int i = 0; i < f.owners.length; i++) {
        if (answer.applyAsInt(f.owners[i]) != f.answers[i]) return null;
      }
      hits.incrementAndGet();
      return f.bytes.clone();
    }
  }

  private Object hit(Entry e, boolean mapped) {
    hits.incrementAndGet();
    if (mapped) return e.pack.slice(e.offset, e.length);
    byte[] out = new byte[e.length];
    e.pack.get(e.offset, out);
    return out;
  }

  void put(int dex, String name, byte[] bytes, Map<String, Byte> answers, Supplier<byte[]> hash) {
    // The hash (only for the index, which a later build reads) is worked out at the save, on the idle saver thread:
    // here it was on the thread that translates, and a launch that finds nothing to reuse paid for it (issue 571).
    putFresh(dex, name, bytes, answers, content ? hash : null);
  }

  private synchronized void putFresh(int dex, String name, byte[] bytes, Map<String, Byte> answers, Supplier<byte[]> lazy) {
    String[] owners = answers.keySet().toArray(new String[0]);
    byte[] a = new byte[owners.length];
    for (int i = 0; i < owners.length; i++) a[i] = answers.get(owners[i]);
    fresh[dex].put(name, new Fresh(bytes, owners, a, null, lazy));
    unsaved++;
  }

  /** {@link #fillLock} was waited for in vain: a test APK's cache does not wait as long again after its app's. */
  private static volatile boolean fillLockStuck;

  /**
   * Held while a process fills this folder's packs ({@link AppClasses#translateAll}); closing it lets the next one look.
   * Null where there are no locks, and when another process held it for all of {@code waitMs} (one stopped, or on a
   * machine slow enough): {@code orWithout} says whether to fill without it then, or not at all (an exception).
   */
  FileChannel fillLock(long waitMs, boolean orWithout) throws IOException, InterruptedException {
    if (fillLockStuck) waitMs = 0;
    FileChannel ch = null;
    Files.createDirectories(dir);
    if (!Files.isWritable(dir)) throw new IOException("cannot write to " + dir);  // (a volume mounted read only)
    try {
      ch = FileChannel.open(dir.resolve("prepare.lock"), StandardOpenOption.CREATE, StandardOpenOption.WRITE);
      boolean held = ch.tryLock() != null;
      for (long end = System.nanoTime() + waitMs * 1_000_000; !held && System.nanoTime() < end; held = ch.tryLock() != null) Thread.sleep(20);
      if (held) return ch;
      fillLockStuck = true;
      ch.close();
    } catch (IOException | RuntimeException e) {
      try {
        if (ch != null) ch.close();
      } catch (IOException ignored) {
        // Nothing held.
      }
      return null;
    }
    if (!orWithout) throw new IOException("another process has been filling them for " + waitMs / 1000 + " s");
    return null;
  }

  /** Saves once translating has paused for a few seconds, so writing never competes with startup. */
  private void saveLoop() {
    int seen = 0;
    try {
      while (true) {
        Thread.sleep(3000);
        int now;
        synchronized (this) {
          now = unsaved;
        }
        if (now > 0 && now == seen) {
          synchronized (saving) {
            save(TEST_RUN ? 150_000_000L : Long.MAX_VALUE);
          }
          seen = 0;
        } else {
          seen = now;
        }
      }
    } catch (InterruptedException ignored) {
      // Daemon thread: the process is going away.
    }
  }

  /** Saves what this process translated since the last save, before it exits (it halts, so no daemon gets to). */
  static void flush() {
    String loadedCode = AppClasses.runTimeReport();
    if (loadedCode != null && !Boolean.getBoolean("apksim.quiet")) System.err.println(loadedCode);
    for (ClassCache cache : OPEN) cache.exiting = true;  // a saver in the middle of hashing lets go of `saving`
    for (ClassCache cache : OPEN) {
      synchronized (cache.saving) {
        synchronized (cache) {
          if (cache.unsaved == 0) continue;
        }
        cache.save(TEST_RUN ? 150_000_000L : 1_500_000_000L);
      }
    }
  }

  private void save(long hashBudgetNanos) {
    // Hash first, before anything leaves `fresh`, so a class stays findable meanwhile. The saver stops as an exit begins
    // (`exiting`: flush takes over, with a budget); past the budget the rest go unindexed.
    List<Fresh> work = new ArrayList<>();
    synchronized (this) {
      for (int i = 0; i < keys.length; i++) {
        for (Fresh f : fresh[i].values()) if (f.lazy != null) work.add(f);
      }
    }
    long deadline = hashBudgetNanos == Long.MAX_VALUE ? Long.MAX_VALUE : System.nanoTime() + hashBudgetNanos;
    Map<Fresh, byte[]> hashes = new IdentityHashMap<>();
    if (work.size() >= 64) {
      int nThreads = TEST_RUN ? 1 : Math.min(Math.max(2, Runtime.getRuntime().availableProcessors() / 2), 6);
      byte[][] results = new byte[work.size()][];
      java.util.concurrent.atomic.AtomicInteger nextIdx = new java.util.concurrent.atomic.AtomicInteger();
      Thread[] pool = new Thread[nThreads];
      for (int t = 0; t < nThreads; t++) {
        pool[t] = new Thread(() -> {
          for (int i; (i = nextIdx.getAndIncrement()) < work.size(); ) {
            if (hashBudgetNanos == Long.MAX_VALUE ? exiting : System.nanoTime() > deadline) return;
            try {
              results[i] = work.get(i).lazy.get();
            } catch (RuntimeException ignored) {
              // Unindexed only: a later build translates it again.
            }
          }
        }, "apksim-class-hash-" + t);
        pool[t].setDaemon(true);
        pool[t].start();
      }
      for (Thread th : pool) {
        try {
          th.join();
        } catch (InterruptedException e) {
          Thread.currentThread().interrupt();
          break;
        }
      }
      for (int i = 0; i < work.size(); i++) {
        if (results[i] != null) hashes.put(work.get(i), results[i]);
      }
    } else {
      for (Fresh f : work) {
        if (hashBudgetNanos == Long.MAX_VALUE ? exiting : System.nanoTime() > deadline) break;
        try {
          byte[] h = f.lazy.get();
          if (h != null) hashes.put(f, h);
        } catch (RuntimeException ignored) {
          // Unindexed only: a later build translates it again.
        }
      }
    }
    if (hashBudgetNanos == Long.MAX_VALUE && exiting) return;  // flush saves it all, under the same lock, next
    Map<Integer, Map<String, Fresh>> todo = new LinkedHashMap<>();
    List<String> names = null;
    synchronized (this) {
      if (hintFile != null && hints.size() != hintsSaved) {
        names = new ArrayList<>(hints);
        hintsSaved = names.size();
      }
      for (int i = 0; i < keys.length; i++) {
        if (fresh[i].isEmpty()) continue;
        todo.put(i, fresh[i]);
        for (Fresh f : fresh[i].values()) {
          byte[] h = f.hash != null ? f.hash : hashes.get(f);
          if (h != null) indexAdds.put(Hash.of(h), keys[i]);
        }
        fresh[i] = new HashMap<>();
      }
      unsaved = 0;
    }
    int written = 0;
    try {
      Files.createDirectories(dir);
      // One process at a time from reading the pack to renaming the new one over it: test processes save at the same
      // moments, and each wrote what it had read plus its own, so the last one's file lost the others' classes.
      try (Saving lock = todo.isEmpty() ? null : Saving.take(dir)) {
        for (Map.Entry<Integer, Map<String, Fresh>> t : todo.entrySet()) {
          int dex = t.getKey();
          Path pack = dir.resolve(keys[dex] + ".pack");
          written += write(pack, openPack(read(keys[dex] + ".pack")), t.getValue(), false);
          Pack now = openPack(pack);
          synchronized (this) {
            PACKS.setRelease(loaded, dex, now);
          }
        }
      }
      if (!todo.isEmpty()) saveIndex();
      if (names != null) {
        Path tmp = dir.resolve(hintFile.getFileName() + Storage.tmpTag());
        Files.write(tmp, names);
        Files.move(tmp, hintFile, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
      }
      if (!BeamSandbox.ON) sweep();  // a beamed instance's folder is new each launch, and the agent's to tidy
    } catch (IOException e) {
      System.err.println("[apksim] could not save translated classes: " + e);
      return;
    }
    if (!Boolean.getBoolean("apksim.quiet")) {
      if (contentHits > 0) System.err.printf("[apksim] saved %d translated classes (%d found by content in another build's pack)%n", written, contentHits);
      else System.err.printf("[apksim] saved %d translated classes%n", written);
    }
  }

  private static final int INDEX_MAGIC = 0x41584931; // "AXI1"

  /** The index on disk (empty when there is none or it is damaged: a lookup then finds nothing). */
  private Map<Hash, String> loadIndex() {
    return readIndex(indexFile == null ? null : read(indexFile.getFileName().toString()));
  }

  /** Earlier builds' indexes (a beamed instance's siblings), newest first, as read ahead. */
  private Map<Hash, String> siblingIndex() {
    return siblingIndex.join();
  }

  private Map<Hash, String> readSiblingIndexes() {
    Map<Hash, String> m = new HashMap<>();
    try {
      for (Path s : siblings) {
        for (Map.Entry<Hash, String> e : readIndex(s.resolve(indexFile.getFileName().toString())).entrySet()) m.putIfAbsent(e.getKey(), e.getValue());
      }
    } catch (RuntimeException e) {
      // Nothing found by content in a sibling: translated as without one.
    }
    return m;
  }

  private static Map<Hash, String> readIndex(Path f) {
    Map<Hash, String> m = new HashMap<>();
    if (f == null || !Files.isRegularFile(f)) return m;
    try {
      ByteBuffer b = ByteBuffer.wrap(Files.readAllBytes(f));
      if (b.getInt() != INDEX_MAGIC) return m;
      int nk = b.getInt();
      String[] names = new String[nk];
      for (int i = 0; i < nk; i++) {
        names[i] = readString(b);
        // A pack key names a file beside the index: never a path (an app's own instance wrote this file). Checked once
        // per name, not per entry (a pattern compiled for each of ~30,000 entries, issue 583).
        if (!names[i].matches("[0-9a-zA-Z_-]{1,80}")) names[i] = null;
      }
      int n = b.getInt();
      for (int i = 0; i < n; i++) {
        long hi = b.getLong();
        long lo = b.getLong();
        String k = names[b.getInt()];
        if (k != null) m.put(new Hash(hi, lo), k);
      }
    } catch (IOException | RuntimeException e) {
      System.err.println("[apksim] ignoring damaged class index " + f.getFileName() + ": " + e);
      return new HashMap<>();
    }
    return m;
  }

  /** Adds what this save wrote to the index, dropping entries whose pack is gone, and writes it. Under {@code saving}. */
  private void saveIndex() throws IOException {
    if (!content || indexFile == null) return;
    Map<Hash, String> all;
    synchronized (this) {
      if (index == null) index = loadIndex();
      index.putAll(indexAdds);
      indexAdds.clear();
      all = new HashMap<>(index);
    }
    Map<String, Boolean> alive = new HashMap<>();
    // A pack is alive in this process's folder or, for a beamed instance, in its build's cache (the seed): its out
    // folder holds only the packs this launch rewrote, and the agent moves this index over the build's, so entries
    // for the others were lost at every launch but the first (issue 583).
    all.values().removeIf(k -> !alive.computeIfAbsent(k, key -> Files.exists(read(key + ".pack"))));
    List<String> names = new ArrayList<>(new LinkedHashSet<>(all.values()));
    Map<String, Integer> at = new HashMap<>();
    for (int i = 0; i < names.size(); i++) at.put(names.get(i), i);
    ByteArrayOutputStream bytes = new ByteArrayOutputStream(all.size() * 20 + 1024);
    DataOutputStream out = new DataOutputStream(bytes);
    out.writeInt(INDEX_MAGIC);
    out.writeInt(names.size());
    for (String k : names) writeString(out, k);
    out.writeInt(all.size());
    for (Map.Entry<Hash, String> e : all.entrySet()) {
      out.writeLong(e.getKey().a());
      out.writeLong(e.getKey().b());
      out.writeInt(at.get(e.getValue()));
    }
    out.flush();
    Path tmp = dir.resolve(indexFile.getFileName() + Storage.tmpTag());
    Files.write(tmp, bytes.toByteArray());
    Files.move(tmp, indexFile, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
    synchronized (this) {
      index = all;
    }
  }

  /** The classes of {@code old} and {@code add} (which win) as a pack, renamed over {@code pack}; how many are added. {@code whole}: {@link Pack#whole}. */
  private static int write(Path pack, Pack old, Map<String, Fresh> add, boolean whole) throws IOException {
    ByteArrayOutputStream bytes = new ByteArrayOutputStream(1 << 20);
    DataOutputStream out = new DataOutputStream(bytes);
    List<long[]> table = new ArrayList<>(old.count + add.size());  // a name's hash, and its entry's offset
    for (Map.Entry<String, Fresh> f : add.entrySet()) {
      Fresh v = f.getValue();
      table.add(new long[] {f.getKey().hashCode(), (long) Pack.HEAD + out.size()});
      writeEntry(out, f.getKey(), v.owners, v.answers, v.bytes);
    }
    out.flush();
    // The old entries as they are, in runs: usually all of them in one.
    List<int[]> runs = new ArrayList<>();
    long[] at = {(long) Pack.HEAD + bytes.size()};
    try {
      old.each((name, start, end) -> {
        if (add.containsKey(name)) return;
        table.add(new long[] {name.hashCode(), at[0]});
        at[0] += end - start;
        int[] last = runs.isEmpty() ? null : runs.get(runs.size() - 1);
        if (last != null && last[1] == start) last[1] = end;
        else runs.add(new int[] {start, end});
      });
    } catch (RuntimeException e) {
      System.err.println("[apksim] ignoring damaged class cache " + pack.getFileName() + ": " + e);
      return write(pack, Pack.NONE, add, whole);
    }
    if (at[0] + 8L * table.size() > Integer.MAX_VALUE) throw new IOException(pack.getFileName() + " would pass 2 GB");
    table.sort((x, y) -> x[0] != y[0] ? Long.compare(x[0], y[0]) : Long.compare(x[1], y[1]));
    ByteBuffer head = ByteBuffer.allocate(Pack.HEAD).putInt(MAGIC).putInt(table.size()).putInt((int) at[0]).putInt(whole || old.whole ? 1 : 0).flip();
    ByteBuffer tail = ByteBuffer.allocate(8 * table.size());
    for (long[] e : table) tail.putInt((int) e[0]).putInt((int) e[1]);
    Path tmp = pack.resolveSibling(pack.getFileName() + Storage.tmpTag());
    try (FileChannel ch = FileChannel.open(tmp, StandardOpenOption.CREATE_NEW, StandardOpenOption.WRITE)) {
      all(ch, head);
      all(ch, ByteBuffer.wrap(bytes.toByteArray()));
      for (int[] r : runs) all(ch, old.b.duplicate().limit(r[1]).position(r[0]));
      all(ch, tail.flip());
    } catch (IOException | RuntimeException e) {
      Files.deleteIfExists(tmp);
      throw e;
    }
    // Rename over the old pack: a process that mapped it keeps reading the old file.
    Files.move(tmp, pack, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
    return add.size();
  }

  /** {@link #sweep}, for a process that filled packs whole and has nothing else to save. */
  void tidy() {
    try {
      sweep();
    } catch (IOException e) {
      // the next save's
    }
  }

  /** Whether every class of this DEX file was translated into its pack ({@link #saveWhole}), as its file says now. */
  boolean whole(int dex) {
    Pack p = openPack(packFile(keys[dex] + ".pack"));
    synchronized (this) {
      PACKS.setRelease(loaded, dex, p);
    }
    return p.whole;
  }

  /**
   * Saves this DEX file's classes at once, as all there are ({@link Prepare}; {@code all}: whether they are). Not in the index by content: working a
   * class's hash out takes about as long as translating it, and only a later build's launch reads it.
   */
  void saveWhole(int dex, boolean all) throws IOException {
    synchronized (saving) {
      Map<String, Fresh> add;
      synchronized (this) {
        add = fresh[dex];
        fresh[dex] = new HashMap<>();
        unsaved = Math.max(0, unsaved - add.size());
      }
      Files.createDirectories(dir);
      try (Saving lock = Saving.take(dir)) {
        Path pack = dir.resolve(keys[dex] + ".pack");
        write(pack, openPack(read(keys[dex] + ".pack")), add, all);
        Pack now = openPack(pack);
        synchronized (this) {
          PACKS.setRelease(loaded, dex, now);
        }
      }
    }
  }

  private static void all(FileChannel ch, ByteBuffer b) throws IOException {
    while (b.hasRemaining()) ch.write(b);
  }

  /**
   * The folder's save lock: one process (and in it one cache: the app's and a test APK's may be one APK's) replaces
   * packs at a time. A process waits for it 3 s at most, and not again until it has had it once more (a stopped process may hold
   * it, and a fill saves a pack per DEX file), and then saves as before the lock, the last one winning, as it does where the
   * file system has no locks.
   */
  private record Saving(FileChannel file, java.util.concurrent.locks.ReentrantLock own) implements AutoCloseable {
    private static final java.util.concurrent.locks.ReentrantLock IN_PROCESS = new java.util.concurrent.locks.ReentrantLock();
    private static long patienceNanos = 3_000_000_000L;  // under IN_PROCESS

    static Saving take(Path dir) {
      IN_PROCESS.lock();
      FileChannel ch = null;
      try {
        ch = FileChannel.open(dir.resolve("save.lock"), StandardOpenOption.CREATE, StandardOpenOption.WRITE);
        long end = System.nanoTime() + patienceNanos;
        boolean held;
        while (!(held = ch.tryLock() != null) && System.nanoTime() < end) Thread.sleep(5);
        patienceNanos = held ? 3_000_000_000L : 0;
      } catch (IOException | RuntimeException e) {
        // no locks here: saved without one
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
      }
      return new Saving(ch, IN_PROCESS);
    }

    @Override
    public void close() {
      try {
        if (file != null) file.close();  // and the lock with it
      } catch (IOException ignored) {
        // released at the process's end
      }
      own.unlock();
    }
  }

  private static void writeEntry(DataOutputStream out, String name, String[] owners, byte[] answers, byte[] bytes)
      throws IOException {
    writeString(out, name);
    out.writeShort(owners.length);
    for (int i = 0; i < owners.length; i++) {
      writeString(out, owners[i]);
      out.writeByte(answers[i]);
    }
    out.writeInt(bytes.length);
    out.write(bytes);
  }

  private static void writeString(DataOutputStream out, String s) throws IOException {
    byte[] b = s.getBytes(StandardCharsets.UTF_8);
    out.writeShort(b.length);
    out.write(b);
  }

  private static String readString(ByteBuffer b) {
    byte[] s = new byte[b.getShort() & 0xffff];
    b.get(s);
    return new String(s, StandardCharsets.UTF_8);
  }

  /**
   * Drops packs unused for two weeks and the caches of other translators unused for a day (a launch that uses a folder
   * sets its time), keeping their load hints (moved into this folder when it has none for that app: the next launch of
   * an app not run since predicts its classes).
   */
  private void sweep() throws IOException {
    long now = System.currentTimeMillis(), day = 24L * 3600_000;
    capPacks(now);
    // Other processes sweep the same folders at once (a test APK's cache in the same process, parallel test shards): a
    // file or folder one of them has just moved or deleted is passed over, not reported as a failed save.
    try (DirectoryStream<Path> packs = Files.newDirectoryStream(dir, "*.{pack,classes}")) {
      for (Path p : packs) {
        if (olderThan(p, now, 14 * day)) Files.deleteIfExists(p);
      }
    }
    // What a process killed while it saved left behind: up to a whole pack, which nothing else counts or drops.
    try (DirectoryStream<Path> parts = Files.newDirectoryStream(dir, "*.tmp")) {
      for (Path p : parts) {
        if (olderThan(p, now, 3600_000)) Files.deleteIfExists(p);
      }
    }
    try (DirectoryStream<Path> builds = Files.newDirectoryStream(dir.getParent())) {
      for (Path d : builds) {
        if (d.equals(dir) || !Files.isDirectory(d) || !olderThan(d, now, day)) continue;
        try (DirectoryStream<Path> files = Files.newDirectoryStream(d)) {
          for (Path f : files) {
            if (f.getFileName().toString().endsWith(".classes") && !olderThan(f, now, 14 * day)) {
              try {
                // A link, not a rename: rename(2) replaces a list another process has saved here meanwhile.
                Files.createLink(dir.resolve(f.getFileName().toString()), f);
              } catch (IOException | UnsupportedOperationException e) {
                // this folder has one (kept), or the file system has no links: dropped with the rest
              }
            }
            Files.deleteIfExists(f);
          }
        } catch (java.nio.file.NoSuchFileException e) {
          continue;  // swept meanwhile
        }
        try {
          Files.deleteIfExists(d);
        } catch (java.nio.file.DirectoryNotEmptyException e) {
          // written to meanwhile: the next sweep judges it again
        }
      }
    }
  }

  /**
   * Keeps this folder's packs to {@code -Dapksim.classCacheMB} (2048), dropping the longest unused first, never one opened
   * in the last hour: two weeks of builds, each with packs of its own for every DEX file it changed, had no other limit, and
   * packs filled whole (apksim --prepare) are 2 to 3 times the size of what a run loads.
   */
  private void capPacks(long now) throws IOException {
    record Used(Path file, long at, long bytes) {}
    List<Used> all = new ArrayList<>();
    long total = 0;
    try (DirectoryStream<Path> packs = Files.newDirectoryStream(dir, "*.pack")) {
      for (Path p : packs) {
        try {
          var a = Files.readAttributes(p, java.nio.file.attribute.BasicFileAttributes.class);
          all.add(new Used(p, a.lastModifiedTime().toMillis(), a.size()));
          total += a.size();
        } catch (java.nio.file.NoSuchFileException e) {
          // dropped by another process's sweep
        }
      }
    }
    long cap = Long.getLong("apksim.classCacheMB", 2048) << 20;
    if (total <= cap) return;
    all.sort((x, y) -> Long.compare(x.at, y.at));
    for (Used u : all) {
      if (total <= cap || now - u.at < 3600_000L + Pack.TOUCH_SKIP_MS) return;
      try {
        Files.deleteIfExists(u.file);
        total -= u.bytes;
      } catch (IOException e) {
        // another user's, in a shared folder: the next one, and the rest of the sweep
      }
    }
  }

  /** Whether a file was last changed more than {@code ms} ago: false for one gone meanwhile. */
  private static boolean olderThan(Path p, long now, long ms) throws IOException {
    try {
      return now - Files.getLastModifiedTime(p).toMillis() > ms;
    } catch (java.nio.file.NoSuchFileException e) {
      return false;
    }
  }

  /** Identifies what translated classes depend on; see {@link #runtimeHash}. */
  private static String runtimeHash;
  /** Whether {@link #runtimeHash} has been worked out: it may be null (no class cache) for good. */
  private static boolean runtimeHashKnown;

  /**
   * Names the folder translated classes are kept in (memoized: it reads every entry name of apksim.jar, and the jar a
   * process runs does not change under it). A standby computes it before it waits. Only what a translation depends on
   * counts ({@link #keyPart}, the class path's jar names, the Android jar the framework was made from and the JDK's
   * release), not the rest of apksim: every release used to start every app's classes again, though none of the ten
   * before this rule changed the translator. Null (no class cache) when apksim.jar is no longer the file this process
   * started from.
   */
  static synchronized String runtimeHash() {
    if (!runtimeHashKnown) {
      String hash = computeRuntimeHash(ClassCache::keyPart, true);
      String at = JarNote.atStart;
      runtimeHash = at == null || at.equals(JarNote.stamp()) ? hash : null;
      runtimeHashKnown = true;
    }
    return runtimeHash;
  }

  /**
   * Which apksim.jar this process runs, noted first thing in {@link Main}. scripts/build.sh renames a new jar over the
   * old one, and the key read from it would file this process's translations (the old translator's) under the new
   * translator's folder, where they would stay in use until the translator next changes; a process that finds another
   * file there by the time it reads the key keeps no classes ({@link #runtimeHash}). A rename during the JVM's own
   * start, before this, is not seen. A class of its own that reads only the class path and java.io: noting the jar
   * through ClassCache's code source loaded this class and the NIO and URI classes first thing, ~9 ms on the main
   * thread of a JVM without the startup cache.
   */
  static final class JarNote {
    /** The jar's time and size when this process started, or null. */
    static volatile String atStart;

    private JarNote() {}

    static void note() {
      atStart = stamp();
    }

    /** The time and size of the class path's apksim.jar now, or null (none there). */
    static String stamp() {
      for (String e : System.getProperty("java.class.path", "").split(java.io.File.pathSeparator)) {
        java.io.File jar = new java.io.File(e);
        if (jar.getName().equals("apksim.jar")) {
          long t = jar.lastModified();
          return t == 0 ? null : t + "/" + jar.length();
        }
      }
      return null;
    }
  }

  /** Identifies this build of apksim.jar as a whole (every class), for reports: two builds may share a {@link #runtimeHash}. */
  static String jarHash() {
    return computeRuntimeHash(entry -> true, false);
  }

  /**
   * Whether an entry of apksim.jar is one translated classes depend on: the translator ({@code dev/apksim/dex/}, which
   * also names every runtime class translated code calls, by string), how its answers about other classes are worked out
   * and kept (AppClasses), and this cache's own format; and the stand-ins the jar holds outside apksim's own package
   * (window extensions, GLES, wearable), which an app's code can call: what a translation learned about a class the app
   * does not define (whether it is an interface) is not checked again ({@link #NOT_APP}). Not the copies of Robolectric's
   * classes, which change often: they differ from Robolectric's own (whose jar's name is keyed) only in their code, and
   * no app names them; nor JUnit's (a test APK brings its own). The translator reads nothing else while it translates:
   * scripts/class-cache-key-check.py (CI) fails if one of its classes, or AppClasses or this one, starts to use another
   * apksim class, and ({@link ClassCacheKeyCheck}) if a class this leaves out outside apksim's package is no copy of the
   * same kind.
   */
  static boolean keyPart(String entry) {
    if (entry.startsWith("META-INF/")) return false;  // the manifest names the JDK that built the jar
    if (entry.startsWith("org/robolectric/") || entry.startsWith("org/junit/")) return false;
    if (!entry.startsWith("dev/apksim/") || entry.startsWith("dev/apksim/dex/")) return true;
    for (String c : KEYED_CLASSES) {
      // The class and its nested classes (AppClasses$Ahead), not another whose name starts the same.
      if (entry.length() > c.length() && entry.startsWith(c) && (entry.charAt(c.length()) == '.' || entry.charAt(c.length()) == '$')) return true;
    }
    return false;
  }

  static final String[] KEYED_CLASSES = {"dev/apksim/AppClasses", "dev/apksim/ClassCache"};

  /** A CRC of the jar's entries {@code part} takes and the class path's names; with {@code key}, more of what a translation reads. */
  private static String computeRuntimeHash(java.util.function.Predicate<String> part, boolean key) {
    return computeRuntimeHash(part, key, Runtime.version().feature());
  }

  /** As above, for a JDK of release {@code jdk} (ClassCacheKeyCheck). */
  static String computeRuntimeHash(java.util.function.Predicate<String> part, boolean key, int jdk) {
    try {
      Path jar = Path.of(ClassCache.class.getProtectionDomain().getCodeSource().getLocation().toURI());
      if (!Files.isRegularFile(jar)) return null;
      CRC32 crc = new CRC32();
      // In name order: scripts/build.sh's `jar` adds the files in the order the file system lists them, which on Linux
      // differs from one machine to the next.
      java.util.TreeMap<String, Long> entries = new java.util.TreeMap<>();
      try (ZipFile z = new ZipFile(jar.toFile())) {
        Enumeration<? extends ZipEntry> e = z.entries();
        while (e.hasMoreElements()) {
          ZipEntry entry = e.nextElement();
          if (part.test(entry.getName())) entries.put(entry.getName(), entry.getCrc());
        }
      }
      for (var entry : entries.entrySet()) {
        crc.update(entry.getKey().getBytes(StandardCharsets.UTF_8));
        long c = entry.getValue();
        for (int i = 0; i < 8; i++) crc.update((int) (c >>> (i * 8)));
      }
      // The class path names the framework jars and their versions; link paths differ by folder, so names only.
      for (String part0 : System.getProperty("java.class.path").split(java.io.File.pathSeparator)) {
        crc.update(Path.of(part0).getFileName().toString().getBytes(StandardCharsets.UTF_8));
      }
      // Except the Android framework's own: the launcher puts android-all-flat.jar there (a constant name,
      // FrameworkFlattener) in place of the instrumented jar it was made from, whose name carries the version.
      String deps = key ? System.getProperty("robolectric.dependency.dir") : null;
      if (deps != null && !deps.isEmpty()) {
        List<String> names = new ArrayList<>();
        try (DirectoryStream<Path> jars = Files.newDirectoryStream(Path.of(deps), "android-all*.jar")) {
          for (Path p : jars) names.add(p.getFileName().toString());
        } catch (IOException | RuntimeException e) {
          // the class path's names only
        }
        java.util.Collections.sort(names);
        for (String n : names) crc.update(n.getBytes(StandardCharsets.UTF_8));
      }
      // The JDK answers whether the java.* classes an app calls are interfaces: its release, not its updates.
      if (key) crc.update(("jdk " + jdk).getBytes(StandardCharsets.UTF_8));
      return Long.toHexString(crc.getValue());
    } catch (Exception e) {
      return null;
    }
  }
}
