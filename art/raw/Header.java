package dev.apksim.art;

import jdk.internal.misc.Unsafe;

/**
 * Identity hashes read from an object's header. HotSpot keeps the hash there once somebody asked for it, but only its
 * x86 port reads it without entering the VM: on ARM64 each System.identityHashCode is a native call. Where the header
 * does not look as expected (another JVM, a locked object) System.identityHashCode answers.
 */
final class Header {
  private Header() {}

  private static final int HASH = 0x7fffffff;
  /** Where the hash starts in the first word of an object, or 0 when that is not known. */
  private static final int SHIFT = shift();

  private static int shift() {
    try {
      Object[] probes = new Object[32];
      long[] fresh = new long[probes.length];
      for (int i = 0; i < probes.length; i++) fresh[i] = word(probes[i] = (i & 1) == 0 ? new Object() : new Object[i]);
      for (Object o : probes) System.identityHashCode(o);
      for (int shift : new int[]{11, 8}) { // since JDK 24, and before it
        boolean found = true;
        for (int i = 0; i < probes.length; i++) {
          long word = word(probes[i]);
          found &= unlocked(fresh[i]) && unlocked(word) && (fresh[i] >>> shift & HASH) == 0
              && (word >>> shift & HASH) == System.identityHashCode(probes[i]);
        }
        if (found) return shift;
      }
    } catch (Throwable e) { /* no access to the header: an IllegalAccessError without --add-exports */ }
    return 0;
  }

  /** Any other state keeps something else in the word: the address of a monitor, or of the object's copy. */
  private static boolean unlocked(long word) { return (word & 7) == 1; }

  private static long word(Object o) { return Unsafe.getUnsafe().getLong(o, 0L); }

  /** System.identityHashCode of an object. */
  static int hash(Object o) {
    if (o == null) return 0;
    if (SHIFT != 0) {
      long word = word(o);
      int hash = (int) (word >>> SHIFT) & HASH;
      if (hash != 0 && unlocked(word)) return hash;
    }
    return System.identityHashCode(o);
  }

  /** The identity hash of an object, or 0 if nobody has asked for it yet, so no table by identity can hold it. */
  static int known(Object o) {
    if (SHIFT != 0) {
      long word = word(o);
      if (unlocked(word)) return (int) (word >>> SHIFT) & HASH;
    }
    return System.identityHashCode(o);
  }
}
