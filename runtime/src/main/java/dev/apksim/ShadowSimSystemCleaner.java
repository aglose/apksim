package dev.apksim;

import android.system.SystemCleaner;
import java.lang.ref.Cleaner;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;

/**
 * android.system.SystemCleaner.cleaner() (API 33): the framework's body returns the JDK's
 * jdk.internal.ref.CleanerFactory.cleaner(), a package java.base does not export to the app's classes, so the first
 * call threw IllegalAccessError. Kotlin bindings that uniffi generates use it on API 33+ to free their Rust objects, so
 * every such library failed on first use. Here it is one shared java.lang.ref.Cleaner, made on the first call: the
 * same public type, one instance for the process and a daemon thread running the actions, as on a device. Its thread
 * is apksim's (named so Crashes does not take it for the app's); a Cleaner swallows what an action throws, on a device
 * too. docs/internals/robolectric-overrides.md "Stand-ins for the JDK classes the framework calls"
 * lists the other such calls.
 */
@Implements(value = SystemCleaner.class, minSdk = 33)
public class ShadowSimSystemCleaner {
  private static final class Shared {
    static final Cleaner CLEANER = Cleaner.create(Shared::thread);

    /**
     * Set up as the JDK's common cleaner thread is, whichever thread asks first: its priority, no context class loader
     * and no inheritable thread-locals of the caller (a low-priority worker asking first would otherwise slow every
     * later action and keep its locals for the life of the process). Cleaner makes it a daemon.
     */
    private static Thread thread(Runnable r) {
      Thread t = new Thread(null, r, "apksim-system-cleaner", 0, false);
      t.setPriority(Thread.MAX_PRIORITY - 2);
      t.setContextClassLoader(null);
      return t;
    }
  }

  @Implementation
  protected static Cleaner cleaner() {
    return Shared.CLEANER;
  }
}
