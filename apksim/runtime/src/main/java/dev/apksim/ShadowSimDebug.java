package dev.apksim;

import android.os.Debug;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowDebug;

/**
 * Native-heap size counters on {@link Debug}. Robolectric's {@link ShadowDebug} shadows
 * {@link Debug#getNativeHeapAllocatedSize()} with the JVM's used heap ({@code totalMemory() - freeMemory()}), leaving
 * {@link Debug#getNativeHeapSize()} and {@link Debug#getNativeHeapFreeSize()} as unshadowed natives returning 0 (so
 * callers computing utilization divide by zero or observe allocated &gt; size). Answer all three from {@link Runtime}
 * so they stay coherent, non-negative, and zero-cost on both macOS and Linux.
 */
@Implements(Debug.class)
public class ShadowSimDebug extends ShadowDebug {
  @Implementation
  protected static long getNativeHeapSize() {
    return Runtime.getRuntime().totalMemory();
  }

  @Implementation
  protected static long getNativeHeapAllocatedSize() {
    Runtime runtime = Runtime.getRuntime();
    return Math.max(0L, runtime.totalMemory() - runtime.freeMemory());
  }

  @Implementation
  protected static long getNativeHeapFreeSize() {
    return Runtime.getRuntime().freeMemory();
  }
}
