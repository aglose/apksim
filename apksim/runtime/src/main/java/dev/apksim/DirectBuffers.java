package dev.apksim;

import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.nio.ByteBuffer;

/**
 * Eagerly releases native memory owned by internal, non-escaped direct {@link ByteBuffer}s via
 * {@code sun.misc.Unsafe.invokeCleaner(ByteBuffer)} instead of waiting for a full GC to collect Tenured wrappers.
 * Never call on a buffer handed to app code, on a slice/duplicate, or while another thread may still access it.
 */
public final class DirectBuffers {
  private static final Object UNSAFE;
  private static final Method INVOKE_CLEANER;

  static {
    Object unsafe = null;
    Method invokeCleaner = null;
    try {
      Class<?> uc = Class.forName("sun.misc.Unsafe");
      Field f = uc.getDeclaredField("theUnsafe");
      f.setAccessible(true);
      unsafe = f.get(null);
      invokeCleaner = uc.getMethod("invokeCleaner", ByteBuffer.class);
      // Probe once so a broken handle is detected and logged at startup rather than silently on every free().
      ByteBuffer probe = ByteBuffer.allocateDirect(1);
      invokeCleaner.invoke(unsafe, probe);
    } catch (Throwable t) {
      unsafe = null;
      invokeCleaner = null;
      System.err.println("[apksim] DirectBuffers.free unavailable: " + t);
    }
    UNSAFE = unsafe;
    INVOKE_CLEANER = invokeCleaner;
  }

  private DirectBuffers() {}

  /** Releases {@code buf}'s native backing store immediately if it is an original (non-slice/duplicate) direct buffer. */
  public static void free(ByteBuffer buf) {
    if (buf == null || !buf.isDirect() || UNSAFE == null || INVOKE_CLEANER == null) return;
    try {
      INVOKE_CLEANER.invoke(UNSAFE, buf);
    } catch (Throwable ignored) {
      // Slices/duplicates throw IllegalArgumentException; leave those to GC.
    }
  }
}
