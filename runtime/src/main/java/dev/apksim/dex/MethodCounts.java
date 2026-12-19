package dev.apksim.dex;

import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

/**
 * How often each method of the app's DEX files ran, for a Baseline Profile (`--record-profile`,
 * docs/baseline-profile.md). Off unless {@code -Dapksim.recordProfile=FILE} is set; the translator then starts every
 * method that has code with an increment of one slot of {@link #counts}. Off, classes are byte-identical to before.
 *
 * <p>A slot is the method's index in its DEX file plus that file's {@link DexFile#countBase}, so a counter needs no name,
 * no table and no field in the class: the app's reflection sees the members it has anyway, and what is written out is read
 * from the DEX file by that index, never from the translated class. The increments are plain (two threads at once may lose
 * one), so a count is approximate, but that of a method that ran is never 0.
 *
 * <p>The app's start is told from the rest by copies of the array ({@link #mark}): nothing a method runs knows the phase.
 */
public final class MethodCounts {
  public static final boolean ON = System.getProperty("apksim.recordProfile") != null && System.getProperty("apksim.instrument") == null;

  /** The phases a class is loaded in: before the first frame, then before the app says it is fully drawn, then after. */
  public static final int TO_FIRST_FRAME = 0, TO_FULLY_DRAWN = 1, AFTER = 2;

  /** Read and written by every probed method. Set once, before the app's first class is translated. */
  public static int[] counts = new int[0];
  private static volatile int[] firstFrame, fullyDrawn;
  private static volatile int phase = TO_FIRST_FRAME;
  /** Internal class name to the phase the app first asked for it in. */
  private static final Map<String, Integer> LOADED = new ConcurrentHashMap<>();

  private MethodCounts() {}

  /** Gives each DEX file its range of slots, in the order the class loader searches them. */
  public static void layOut(Iterable<DexFile> dexes) {
    int n = 0;
    for (DexFile d : dexes) {
      d.countBase = n;
      n += d.methodIdsSize;
    }
    counts = new int[n];
  }

  /** The class loader asked for this class, so something ran or resolved it. */
  public static void loaded(String internalName) {
    LOADED.putIfAbsent(internalName, phase);
  }

  public static Map<String, Integer> loaded() {
    return LOADED;
  }

  /** The first frame is drawn ({@link #TO_FULLY_DRAWN} begins), or the app is fully drawn ({@link #AFTER} begins). */
  public static synchronized void mark(int next) {
    if (next == TO_FULLY_DRAWN && firstFrame == null) firstFrame = counts.clone();
    if (next == AFTER) {
      fullyDrawn = counts.clone();
      LOADED.replaceAll((c, in) -> Math.min(in, TO_FULLY_DRAWN));  // those since an earlier end are the start's now
    }
    phase = Math.max(phase, next);
  }

  /** The counts as the app's start ended: at reportFullyDrawn, else at the first frame; null when neither came. */
  public static int[] startup() {
    return fullyDrawn != null ? fullyDrawn : firstFrame;
  }

  public static boolean fullyDrawn() {
    return fullyDrawn != null;
  }

  /** Whether a class loaded in {@code in} was loaded by the end of the app's start, as {@link #startup} has it. */
  public static boolean inStartup(int in) {
    return in == TO_FIRST_FRAME || in == TO_FULLY_DRAWN && (fullyDrawn != null || firstFrame == null);
  }

  /** The class cache's key part for classes with counters: their slots hold for this set of DEX files alone. */
  public static String cacheKey(String[] dexKeys) {
    return !ON ? "" : "-prof" + Integer.toHexString(java.util.Arrays.hashCode(dexKeys));
  }
}
