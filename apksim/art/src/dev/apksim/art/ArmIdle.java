package dev.apksim.art;

import java.util.Arrays;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.locks.LockSupport;
import java.util.concurrent.locks.ReentrantReadWriteLock;
import java.util.zip.DataFormatException;
import java.util.zip.Deflater;
import java.util.zip.Inflater;

/**
 * Keep a large native heap's cold pages compressed between uses. The guest has
 * lock-free access to byte arrays throughout a native call. Take a snapshot only
 * when all callers are out or parked, then compress it without stopping them.
 */
final class ArmIdle {
  private final ArmMemory mem;
  private final ReentrantReadWriteLock calls = new ReentrantReadWriteLock();
  private volatile boolean running;
  ArmIdle(ArmMemory mem) { this.mem = mem; }

  void enter() { calls.readLock().lock(); }
  void leave() { calls.readLock().unlock(); }

  // Only at waits which do not hold a guest page, even in a nested native call.
  int pause() {
    int n = calls.getReadHoldCount();
    for (int i = 0; i < n; i++) leave();
    return n;
  }
  void resume(int n) { while (n-- > 0) enter(); }

  // Called by trim with the memory monitor held.
  void start() {
    if (running || mem.closed) return;
    running = true;
    Thread thread = new Thread(() -> {
      try {
        if (compress(TimeUnit.SECONDS.toNanos(30)) >= 16 << 20 && !mem.closed) System.gc();
      } finally { running = false; }
    }, "apksim-arm-idle");
    thread.setDaemon(true);
    thread.start();
  }

  private boolean visit(ArmMemory.Page p, byte[] copy, byte[] packed) {
    synchronized (mem) {
      if (!calls.writeLock().tryLock()) return false;
      try { return mem.pack(p, copy, packed); }
      finally { calls.writeLock().unlock(); }
    }
  }

  int compress(long patience) {
    long until = System.nanoTime() + patience;
    int saved = 0;
    byte[] copy = new byte[ArmMemory.PAGE], buf = new byte[ArmMemory.PAGE];
    Deflater zip = new Deflater(Deflater.BEST_SPEED);
    try {
      for (ArmMemory.Page p : mem.candidates()) {
        // Never queue a writer in front of native callers. A long-running call
        // can keep us out altogether, in which case leave the heap as it was.
        while (!mem.closed && calls.getReadLockCount() > 0) {
          if (System.nanoTime() - until >= 0) return saved;
          LockSupport.parkNanos(TimeUnit.MILLISECONDS.toNanos(10));
        }
        if (mem.closed) break;
        if (!visit(p, copy, null)) continue;
        zip.reset();
        zip.setInput(copy, 0, p.size);
        zip.finish();
        int n = zip.deflate(buf);
        if (zip.finished() && n < p.size * 3 / 4 && visit(p, copy, Arrays.copyOf(buf, n)))
          saved += p.size - n;
      }
      return saved;
    } finally { zip.end(); }
  }

  static byte[] restore(byte[] bytes, int size) {
    byte[] data = new byte[size];
    Inflater unzip = new Inflater();
    try {
      unzip.setInput(bytes);
      if (unzip.inflate(data) != data.length || !unzip.finished()) throw new AssertionError("incomplete ARM64 page");
      return data;
    } catch (DataFormatException e) { throw new AssertionError(e); }
    finally { unzip.end(); }
  }
}
