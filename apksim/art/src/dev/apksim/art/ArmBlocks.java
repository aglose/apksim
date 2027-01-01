package dev.apksim.art;

import java.util.HashSet;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;

/** Where translated code starts. Cold code is interpreted, and counted here until it is worth translating. */
final class ArmBlocks {
  /**
   * Executions of a branch target before it is translated. 0 leaves everything to the interpreter. A class costs
   * the JVM about as much time as some thousand interpreted rounds, and memory for good: with 30 instead of 3000,
   * an app's start takes up to twice as long and it needs 40 to 100 MB more, and is no faster afterwards.
   * The first tap of a Flutter app is slower with 300 to 1500 too, and no faster with 6000 or 12000.
   */
  static final int THRESHOLD = Integer.getInteger("apksim.art.arm64.translateAfter", 3000);
  private static final boolean NARROW = THRESHOLD >= 0 && THRESHOLD < Short.MAX_VALUE;
  private static final int REFUSED = NARROW ? Short.MIN_VALUE : Integer.MIN_VALUE;
  /** Counts of a branch target at which the interpreter stops: a translation is due, or there is one. */
  static final int STOP = THRESHOLD == 0 ? -1 : THRESHOLD - 1, CODE = NARROW ? Short.MAX_VALUE : Integer.MAX_VALUE;
  private static final int SHIFT = 12, SLOTS = 1 << SHIFT - 2;

  /** One method per region. It returns the guest address to go on from. */
  abstract static class Code {
    /** The functions it calls directly, by the number of the call. */
    Entry[] links;
    abstract long run(ArmCpu cpu, int entry);
  }

  static final class Entry {
    volatile Code code;
    int index;
  }

  /** 4 KiB of code in which something ran. */
  static final class Page {
    // Most visited pages have no translations. Allocate slots 32 at a time for code and direct calls.
    private static final int ROW = 32;
    private final Entry[][] entries = new Entry[SLOTS / ROW][];
    private final short[] hits = NARROW ? new short[SLOTS] : null;
    private final int[] wideHits = NARROW ? null : new int[SLOTS];

    Entry entry(int slot) {
      Entry[] row = entries[slot / ROW];
      return row == null ? null : row[slot % ROW];
    }

    /** Only under the ArmBlocks lock. Direct callers retain this entry even before code is available. */
    private Entry create(int slot) {
      Entry[] row = entries[slot / ROW];
      if (row == null) entries[slot / ROW] = row = new Entry[ROW];
      if (row[slot % ROW] == null) row[slot % ROW] = new Entry();
      return row[slot % ROW];
    }

    int hits(int slot) { return NARROW ? hits[slot] : wideHits[slot]; }

    private void count(int slot, int n) {
      if (NARROW) hits[slot] = (short) n;
      else wideHits[slot] = n;
    }

    /** Saturate while the translator is busy. Never wrap through CODE or count up from REFUSED. */
    void increment(int slot, int n) {
      if (n >= 0 && n < THRESHOLD) count(slot, n + 1);
    }

    /** Its instructions as ArmLoop keeps them, once it interpreted some. */
    volatile long[] ops;
  }

  final Page[] table = new Page[(int) (ArmMemory.IMAGE_END >>> SHIFT)];
  private final ArmMemory mem;
  /** Traps that continue somewhere other than after their call, so must return through ArmCpu.run. */
  final Set<Long> jumps = ConcurrentHashMap.newKeySet();
  private final Set<Long> refused = new HashSet<>();
  int regions;
  private final ArmHot translator;
  /** The guest has a handler for SIGSEGV: code translated from now on can say where it was and with which registers. */
  volatile boolean precise;

  ArmBlocks(ArmMemory mem) {
    this.mem = mem;
    translator = new ArmHot(mem, this);
  }

  /** The page of a branch target, or null for code outside the images: a guest compiler made it, and it may change. */
  Page page(long pc) {
    if (pc >= ArmMemory.ANONYMOUS && pc < ArmMemory.SPACE && (pc & 3) == 0) return null;
    if ((pc & 3) != 0 || pc < 0 || pc >= ArmMemory.IMAGE_END) throw ArmMemory.fault("invalid branch", pc);
    Page page = table[(int) (pc >>> SHIFT)];
    return page != null ? page : open(pc);
  }

  private synchronized Page open(long pc) {
    Page page = table[(int) (pc >>> SHIFT)];
    if (page == null) {
      mem.fetch(pc); // no table for a wild branch
      page = table[(int) (pc >>> SHIFT)] = new Page();
    }
    return page;
  }

  private synchronized Entry create(long pc) {
    Page page = open(pc);
    int slot = (int) (pc >>> 2) & SLOTS - 1;
    return page.create(slot);
  }

  private void count(long pc, int hits) { known(pc).count((int) (pc >>> 2) & SLOTS - 1, hits); }

  /** The page of an address if something ran there, or null. */
  Page known(long pc) { return pc >= 0 && pc < ArmMemory.IMAGE_END ? table[(int) (pc >>> SHIFT)] : null; }

  /** The decoded instructions of the page at this address, or null if its code can change without notice. */
  long[] decoded(Page page, long pc) {
    long[] ops = page.ops;
    return ops != null || !mem.fixedCode(pc) ? ops : makeRoom(page);
  }

  private synchronized long[] makeRoom(Page page) {
    long[] ops = page.ops;
    return ops != null ? ops : (page.ops = new long[ArmLoop.WORDS]);
  }

  /**
   * Forget decoded instructions: all of them when the app is quiet, or those whose access changes. The memory's lock
   * is held, so this must not wait for ours: a thread that has it may be fetching code.
   */
  void forget(long start, long end) {
    for (int i = (int) (Math.max(0, start) >>> SHIFT); i < Math.min(end, ArmMemory.IMAGE_END) >>> SHIFT; i++) {
      Page page = table[i];
      if (page != null) page.ops = null;
    }
  }

  /**
   * Whether code just interpreted came here often enough to be translated with it. Error paths and the like stay
   * out, which makes a piece half as large. If they do become hot, they get a piece of their own.
   */
  boolean warm(long pc) {
    if (THRESHOLD < 100) return true;
    Page page = known(pc);
    return page != null && page.hits((int) (pc >>> 2) & SLOTS - 1) >= THRESHOLD / 100;
  }

  /** The entry that a direct call keeps, or null if the target is no place for code. */
  Entry link(long pc) {
    return (pc & 3) == 0 && pc >= ArmMemory.IMAGE_START && pc < ArmMemory.IMAGE_END && mem.fixedCode(pc) ? create(pc) : null;
  }

  /** An address has been branched to often enough. Its thread goes on interpreting until ArmHot has compiled code for it. */
  void translate(long pc) {
    if (THRESHOLD < 100) { // a test that translates everything
      ArmEmitter t = new ArmEmitter(mem, this, pc);
      synchronized (this) {
        if (create(pc).code == null && !refused.contains(pc)) publish(pc, t, t.translate());
      }
    } else translator.add(pc);
  }

  /** Places in methods that the JVM has yet to compile. The interpreter still passes them, and none needs another. */
  final Set<Long> coming = new HashSet<>();

  synchronized boolean wanted(long pc) {
    Page page = known(pc);
    Entry e = page == null ? null : page.entry((int) (pc >>> 2) & SLOTS - 1);
    return page != null && (e == null || e.code == null) && !refused.contains(pc) && !coming.contains(pc);
  }

  /** Counts the mappings that went away. Code emitted across such a moment may be of a library that is gone. */
  volatile int discards;

  /** Its count starts again, so it is translated from what is there by then. */
  synchronized void again(long pc) { if (known(pc) != null) count(pc, 0); }

  synchronized void publish(long pc, ArmEmitter t, Code code) {
    if (code == null) {
      refused.add(pc);
      count(pc, REFUSED);
      return;
    }
    regions++;
    // From now on control stays inside the method. Frames that are in the middle of it do not count.
    for (long place : t.places()) {
      Page page = known(place);
      if (page == null) continue;
      int slot = (int) (place >>> 2) & SLOTS - 1;
      Entry e = page.entry(slot);
      if (e == null || e.code == null) page.count(slot, 0);
    }
    long[] entries = t.entries();
    for (int i = 0; i < entries.length; i++) {
      Entry e = create(entries[i]);
      if (e.code != null) continue; // an earlier region that starts here has the better fit
      e.index = i;
      e.code = code;
      count(entries[i], CODE);
    }
  }

  /** Forget code whose mapping goes away. */
  synchronized void discard(long start, long end) {
    discards++;
    for (long pc = start & -(1L << SHIFT); pc < end; pc += 1L << SHIFT) {
      Page page = known(pc);
      if (page == null) continue;
      page.ops = null;
      for (int i = 0; i < SLOTS; i++) {
        if (pc + 4L * i < start || pc + 4L * i >= end) continue;
        page.count(i, 0);
        Entry e = page.entry(i);
        if (e == null) continue;
        e.code = null; // for the calls that lead there
        page.entries[i / Page.ROW][i % Page.ROW] = null;
      }
    }
    refused.removeIf(pc -> pc >= start && pc < end);
  }
}
