package dev.apksim;

import android.os.SystemClock;
import java.lang.foreign.FunctionDescriptor;
import java.lang.foreign.Linker;
import java.lang.foreign.ValueLayout;
import java.lang.invoke.MethodHandle;
import java.time.Duration;
import org.robolectric.shadows.ShadowSystemClock;

/** Keep Android uptime close to the native time base used to age input events. */
final class NativeUptime {
  private NativeUptime() {}

  private static MethodHandle read;

  static void seed() {
    // bionic.c maps Android CLOCK_MONOTONIC to Darwin CLOCK_MONOTONIC (6). System.nanoTime
    // has a JVM-specific origin and can differ from this clock even on the same Mac.
    Linker linker = Linker.nativeLinker();
    read = linker.downcallHandle(linker.defaultLookup().find("clock_gettime_nsec_np").orElseThrow(),
        FunctionDescriptor.of(ValueLayout.JAVA_LONG, ValueLayout.JAVA_INT));
    catchUp(0);
  }

  static boolean enabled() {
    return read != null;
  }

  static long lagMs() {
    long nanos;
    try {
      nanos = (long) read.invokeExact(6);
    } catch (Throwable failure) {
      throw new IllegalStateException("Cannot read the native monotonic clock", failure);
    }
    return nanos / 1_000_000L - SystemClock.uptimeMillis();
  }

  // Run on the main thread. Leave ordinary steps, including time in idleWait, to Host.
  static boolean catchUp(long allowanceMs) {
    long delta = lagMs();
    if (delta <= allowanceMs) return false;
    ShadowSystemClock.advanceBy(Duration.ofMillis(delta - allowanceMs));
    return true;
  }
}
