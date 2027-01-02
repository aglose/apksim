package dev.apksim.plugin;

import java.util.concurrent.atomic.AtomicInteger;

/**
 * The host's copy of the plugin's attempt counter (testapks/composeapp/plugin). Parent-first loaders of the plugin
 * find this class, so two independent loaders share one process-wide count of {@code FailInit}'s initializer.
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
