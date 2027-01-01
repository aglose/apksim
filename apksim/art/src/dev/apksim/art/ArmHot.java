package dev.apksim.art;

import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Iterator;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.locks.LockSupport;

/**
 * Translates hot ARM64 code on a thread of its own, and hands it out once the JVM has compiled it. The JVM interprets a
 * new method until then, 50 times slower than compiled and slower than ArmLoop. On a busy machine its
 * compiler gets to a method some tenths of a second late, and an app that keeps reaching new code spent most of its start
 * in the JVM's interpreter. The guest's thread never waits here.
 */
final class ArmHot {
  /** Calls that return at once. The JVM compiles a method that was called some hundred times (Tier3InvocationThreshold). */
  private static final int CALLS = 1200, BATCH = 128;
  private static final long PATIENCE = TimeUnit.MILLISECONDS.toNanos(500), IDLE = TimeUnit.SECONDS.toNanos(5);
  private final ArmMemory mem;
  private final ArmBlocks blocks;
  private final ArrayDeque<Long> asked = new ArrayDeque<>();
  private Thread thread;
  private volatile Throwable failure;

  /** A method that the JVM still has to compile. */
  private static final class Waiting {
    final long pc, since = System.nanoTime();
    final ArmEmitter emitter;
    final ArmBlocks.Code code;
    final int discards;
    long slow = Long.MAX_VALUE; // a batch of calls while the JVM interprets it
    Waiting(long pc, ArmEmitter emitter, ArmBlocks.Code code, int discards) {
      this.pc = pc;
      this.emitter = emitter;
      this.code = code;
      this.discards = discards;
    }
  }

  ArmHot(ArmMemory mem, ArmBlocks blocks) {
    this.mem = mem;
    this.blocks = blocks;
  }

  void add(long pc) {
    Throwable failed = failure;
    if (failed != null) throw new IllegalStateException("ARM64 translation failed", failed);
    synchronized (asked) {
      asked.add(pc);
      if (thread == null) {
        thread = new Thread(this::work, "apksim-arm-translator");
        thread.setDaemon(true);
        thread.start();
      } else if (asked.size() == 1) asked.notify();
    }
  }

  private static long calls(ArmBlocks.Code code, int n) {
    long start = System.nanoTime();
    for (int i = 0; i < n; i++) code.run(null, -1);
    return System.nanoTime() - start;
  }

  private void work() {
    ArrayList<Waiting> waiting = new ArrayList<>();
    try {
      while (!mem.closed) {
        Long pc;
        synchronized (asked) {
          pc = asked.poll();
          if (pc == null && waiting.isEmpty()) {
            asked.wait(TimeUnit.NANOSECONDS.toMillis(IDLE));
            pc = asked.poll();
            if (pc == null) {
              thread = null;
              return;
            }
          }
        }
        if (pc != null) {
          int discards = blocks.discards;
          if (blocks.wanted(pc)) emit(pc, discards, waiting);
        }
        boolean any = false;
        for (Iterator<Waiting> all = waiting.iterator(); all.hasNext();) {
          Waiting w = all.next();
          long took = calls(w.code, BATCH);
          boolean compiled = took < w.slow / 4;
          if (!compiled && System.nanoTime() - w.since < PATIENCE) continue;
          all.remove();
          any = true;
          publish(w);
        }
        if (pc == null && !any) LockSupport.parkNanos(TimeUnit.MICROSECONDS.toNanos(300));
      }
    } catch (InterruptedException end) {
      Thread.currentThread().interrupt();
    } catch (Throwable e) {
      failure = e; // the guest's thread reports it when it next asks
    }
  }

  private void emit(long pc, int discards, ArrayList<Waiting> waiting) {
    ArmEmitter emitter = new ArmEmitter(mem, blocks, pc);
    ArmBlocks.Code code;
    try { code = emitter.translate(); }
    catch (ArmMemory.Fault gone) { // unmapped while it was read
      if (blocks.discards == discards) throw gone;
      blocks.again(pc);
      return;
    }
    Waiting w = new Waiting(pc, emitter, code, discards);
    if (code == null) {
      publish(w);
      return;
    }
    for (int left = CALLS; left > 0; left -= BATCH) w.slow = Math.min(w.slow, calls(code, BATCH));
    synchronized (blocks) { for (long place : emitter.places()) blocks.coming.add(place); }
    waiting.add(w);
  }

  private void publish(Waiting w) {
    synchronized (blocks) {
      if (w.code != null) for (long place : w.emitter.places()) blocks.coming.remove(place);
      if (blocks.discards == w.discards) blocks.publish(w.pc, w.emitter, w.code);
      else blocks.again(w.pc);
    }
  }
}
