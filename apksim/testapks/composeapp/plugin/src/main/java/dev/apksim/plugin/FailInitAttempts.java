package dev.apksim.plugin;

import java.util.concurrent.atomic.AtomicInteger;

/**
 * Counts {@link FailInit}'s static initializer. The test APK has a class of this name too: a parent-first loader
 * ({@code DexClassLoader}, {@code PathClassLoader}, {@code InMemoryDexClassLoader}) therefore shares one counter
 * across independent plugin loaders, so a second loader's initializer shows up as the next attempt.
 */
public final class FailInitAttempts {
  private static final AtomicInteger COUNT = new AtomicInteger();

  private FailInitAttempts() {}

  public static int increment() {
    return COUNT.incrementAndGet();
  }

  public static int get() {
    return COUNT.get();
  }

  public static void reset() {
    COUNT.set(0);
  }
}
