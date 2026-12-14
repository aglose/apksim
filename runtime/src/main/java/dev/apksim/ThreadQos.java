package dev.apksim;

/**
 * The priority of the threads a person is waiting for (macOS; native/threadqos.c). An instance's threads otherwise
 * all run at the default priority, as a build's compilers do, and on a Mac whose cores are taken a launch gets a
 * third of a core: a warm first frame of the test app went from 0.3 s to 1.2-1.7 s beside 24 busy processes, and
 * back to 0.35-0.45 s with this (launch.md "Launches on a busy machine").
 *
 * <p>Raised: the Android main thread and the threads that draw its frames ({@link #ui}), from the start of a launch,
 * with a window or without; and the JVM's VM thread ({@link #jvm}), which runs every collection and safepoint while
 * the main thread waits for it. Not raised, measured and found to change nothing: the launch's worker threads
 * (class loading and translation ahead, the APK's index) and the JIT's compiler threads.
 *
 * <p>Off for a test run ({@code --instrument}: a suite's shards are batch work, and a fleet of them would take the
 * Mac from the person at it), in a standby until it takes a launch, on Linux, and with {@code -Dapksim.noBoost=true}.
 */
public final class ThreadQos {
  /** Above the default priority (31): 47, a foreground Mac app's UI thread's. */
  private static final int UI_IMPORTANCE = 16;
  private static Boolean loaded;

  private ThreadQos() {}

  private static synchronized boolean on() {
    if (!HostOs.MAC) return false;
    // Loaded at the first call, on or not: in a standby that is its warm-up, so a launch does not wait for it.
    if (loaded == null) {
      try {
        System.load(HostOs.runtimeLib("libthreadqos").toString());
        loaded = true;
      } catch (Throwable e) {
        loaded = false;  // a runtime folder built before this: launches as they were
      }
    }
    // Read at each call: a standby takes its launch's options at the hand-off.
    return loaded && !Boolean.getBoolean("apksim.noBoost") && System.getProperty("apksim.instrument") == null
        && !Standby.requested();
  }

  /** Call on a thread the person's eyes wait for: the Android main thread, and those that draw and present frames. */
  public static void ui() {
    try {
      if (on()) nativeUi(UI_IMPORTANCE);
    } catch (UnsatisfiedLinkError e) {
      off();
    }
  }

  /** Once per instance, as its launch starts: the VM thread runs at the main thread's priority. */
  static void jvm() {
    try {
      if (on()) nativeRaise("Java: VM Thread", UI_IMPORTANCE);
    } catch (UnsatisfiedLinkError e) {
      off();
    }
  }

  /** Call on a booting standby's thread so its warm-up stays out of a foreground launch's way. */
  static void background() {
    if (!HostOs.MAC || Boolean.getBoolean("apksim.noBoost")) return;
    synchronized (ThreadQos.class) {
      if (loaded == null) {
        try {
          System.load(HostOs.runtimeLib("libthreadqos").toString());
          loaded = true;
        } catch (Throwable e) {
          loaded = false;
        }
      }
      if (!loaded) return;
    }
    try {
      nativeBackground();
    } catch (UnsatisfiedLinkError e) {
      off();
    }
  }

  /** Restores the thread after standby adoption: UI priority unless boosting is off, else default QoS. */
  static void adopted() {
    if (!HostOs.MAC) return;
    if (on()) {
      ui();
    } else if (Boolean.TRUE.equals(loaded)) {
      try {
        nativeDefault();
      } catch (UnsatisfiedLinkError e) {
        off();
      }
    }
  }

  /** A runtime folder whose library is older than the jar: launches as they were. */
  private static synchronized void off() {
    loaded = false;
  }

  private static native int nativeUi(int importance);

  private static native void nativeBackground();

  private static native void nativeDefault();

  private static native int nativeRaise(String name, int importance);
}
