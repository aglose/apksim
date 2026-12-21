package dev.apksim.plugin;

/**
 * A plugin class whose static initializer always fails. DexLoadingTest loads it from the plugin APK so the class
 * stays off the parent class path. The initializer increments {@link FailInitAttempts} and throws
 * {@link IllegalStateException}, which the VM wraps in {@link ExceptionInInitializerError}.
 */
public final class FailInit {
  static {
    FailInitAttempts.increment();
    // javac refuses a static initializer that cannot complete; the count is never negative.
    if (FailInitAttempts.get() >= 0) {
      throw new IllegalStateException("FailInit");
    }
  }

  private FailInit() {}
}
