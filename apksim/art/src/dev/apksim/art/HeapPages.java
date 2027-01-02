package dev.apksim.art;

import java.nio.file.Files;
import java.nio.file.Path;

/**
 * A collection that gives the heap's empty pages back to the system. HotSpot keeps every page it has written: after a launch the
 * young generation holds up to 48 MB of them with nothing in it, and malloc keeps what the JVM's compiler freed. The native side
 * is the default engine's (native/heaptrim.c). It replaces the free part of each space inside the collection's pause, where no
 * thread can allocate, and only after its reading of the heap's layout agreed with the JVM's own numbers.
 *
 * <p>Without the library (the jar alone, Windows), with another collector or an unknown JDK, this is an ordinary collection.
 */
final class HeapPages {
  private HeapPages() {}

  private static final boolean LOG = Boolean.getBoolean("apksim.heapTrim.log");
  /** 0 not tried, 1 usable, -1 not. */
  private static int state;

  /** Only for an app at rest: the pages come back one fault at a time. */
  static synchronized void collect() {
    if (!ready()) {
      System.gc();
      return;
    }
    nativeArm(true);
    try { System.gc(); }
    finally { nativeArm(false); }
    nativeMallocTrim();
  }

  static synchronized boolean ready() {
    if (state != 0) return state > 0;
    state = -1;
    if ("false".equals(System.getProperty("apksim.heapTrim"))) return false;
    try {
      Path jar = Path.of(HeapPages.class.getProtectionDomain().getCodeSource().getLocation().toURI());
      Path library = jar.resolveSibling("runtime").resolve(System.mapLibraryName("heaptrim"));
      if (!Files.isRegularFile(library)) return false;
      System.load(library.toRealPath().toString());
      // Eden, a survivor space and the old generation, as both see them. The old generation may grow in between.
      long before = Runtime.getRuntime().totalMemory(), found = nativeInit(), after = Runtime.getRuntime().totalMemory();
      if (found > 0 && (found == before || found == after)) state = 1;
      if (LOG) System.err.println("[apksim] heap trim: found " + found + ", the heap is " + after);
    } catch (Exception | LinkageError e) {
      if (LOG) System.err.println("[apksim] heap trim: off (" + e + ")");
    }
    return state > 0;
  }

  private static native long nativeInit();
  private static native void nativeArm(boolean on);
  private static native void nativeMallocTrim();
}
