package dev.apksim;

import java.io.IOException;
import java.nio.file.Path;

/**
 * {@code apksim --prepare [OPTIONS] APP.apk} (with {@code --instrument TEST.apk}: the pair): fills what the first run of
 * these APKs on a machine would fill, without running any of their code. That is the APK's cache entry (the decoded manifest,
 * the extracted {@code .so} files, inflated DEX files and resource table) and every class of every DEX file
 * translated into its pack ({@link ClassCache}).
 *
 * <p>For test runs of many processes (instrument.py --isolate, --shards): started together on an empty cache, each
 * translates the same classes itself, in a JVM that has compiled nothing yet, and so on its first test's clock (a large
 * app's first test: 22 s against 11). One process translating them all, in DEX order, with the translator compiled after the first few
 * thousand, takes ~0.1 ms of CPU a class. The packs land one DEX file at a time, and test processes look again for
 * what they miss ({@link ClassCache#valid}), so it may run beside them.
 *
 * <p>A pack remembers that it was filled whole, so a second call costs a JVM's start and opening the files. Two calls at
 * once do not both translate: the second waits for the first's lock and finds its packs (for a minute, then it fills
 * them itself; a listing waits 5 s and leaves them to the first, which may be a stopped process).
 */
final class Prepare {
  private Prepare() {}

  private static volatile Thread filling;

  /** {@code --prepare}. With {@code -e log true}, or as a worker that lists it first, the process lists the suite as well ({@link #beside}). */
  static boolean requested() {
    return Boolean.getBoolean("apksim.prepare");
  }

  /** The whole process: the APKs are opened as a launch opens them, their caches filled, and nothing is run. */
  static void main(String[] args) throws Exception {
    MappedClassPath.install(true);
    Path apk = Path.of(args[0]).toAbsolutePath();
    // Nothing is guessed or defined ahead of a first frame that never comes, and an APK with no launcher activity (a
    // library's test APK) is as good as any.
    System.setProperty("apksim.speculate", "false");
    System.setProperty("apksim.loadAhead", "false");
    String test = System.getProperty("apksim.instrument");
    if (test == null && System.getProperty("apksim.activity") == null) System.setProperty("apksim.noActivity", "true");
    Storage.initScratch();
    AppClasses app = Main.prepareApk(apk, ApkCache.start(Path.of(System.getProperty("apksim.cacheRoot")), apk));
    if (app == null) return;  // it said why, and ended the process
    boolean ok = fill(app, test == null ? null : AppClasses.installTest(Path.of(test).toAbsolutePath(), app), false);
    ClassCache.flush();
    Storage.deleteScratch();
    Standby.halt(ok ? 0 : 1);
  }

  /** Fills the caches on a thread of its own while this process lists the suite; {@link #await} before its result. */
  static void beside(AppClasses app, AppClasses tests) {
    Thread t = new Thread(() -> fill(app, tests, true), "apksim-prepare");
    t.setDaemon(true);
    filling = t;
    t.start();
  }

  /** Waits for the fill, half a minute at most: its packs land one by one, and the listing must not hang or time out for it. */
  static void await() throws InterruptedException {
    if (filling == null) return;
    filling.join(30_000);
    if (filling.isAlive()) System.err.println("[apksim] prepare: stopped after 30 s, the rest is translated on demand");
  }

  /**
   * Fills the caches for the app and, in a test run, its test APK; a line on stderr says what there was to do. Never
   * fails the process it runs in (a listing): what could not be filled is filled on demand, as without it.
   */
  static boolean fill(AppClasses app, AppClasses tests, boolean beside) {
    long t0 = System.nanoTime();
    try {
      ElfLoader.libraryDir();
      int[] n = app.translateAll(beside);
      int classes = n[0], packs = n[1], of = app.dexFiles().size();
      if (tests != null) {
        n = tests.translateAll(beside);
        classes += n[0];
        packs += n[1];
        of += tests.dexFiles().size();
      }
      AppClasses.flushDexCache();
      System.err.printf("[apksim] prepare: %s (%d ms)%n", packs == 0 ? "the caches of " + of + " DEX files are filled already"
          : classes + " classes of " + packs + " of " + of + " DEX files translated", (System.nanoTime() - t0) / 1_000_000);
      return true;
    } catch (IOException | RuntimeException | LinkageError e) {
      System.err.println("[apksim] prepare: stopped, the rest is translated on demand: " + e);
      return false;
    }
  }
}
