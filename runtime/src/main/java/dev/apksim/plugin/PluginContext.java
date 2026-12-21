package dev.apksim.plugin;

import android.app.Application;
import android.content.ComponentName;
import android.content.ContentProvider;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.content.pm.ResolveInfo;
import android.location.Location;
import android.os.IBinder;
import java.nio.file.Path;
import java.util.List;
import java.util.Map;
import java.util.function.Consumer;
import java.util.function.Function;
import java.util.function.Predicate;
import java.util.function.Supplier;

/**
 * Platform and IPC registration hooks exposed to an {@link ApksimPlugin}.
 */
public interface PluginContext {
  /** Registers a lazy system Binder service (resolved on demand via {@code ServiceManager.getService(name)}). */
  void addSystemService(String name, Supplier<IBinder> supplier);

  /**
   * Registers a lazy external {@code bindService} handler.
   *
   * <p>Use {@link #addPackage} or {@link #addBoundService(ComponentName, Predicate, BoundServiceHandler)}
   * if client SDKs also probe {@code PackageManager.resolveService} / {@code queryIntentServices}.
   */
  void addBoundService(Predicate<Intent> matcher, BoundServiceHandler handler);

  /**
   * Registers a lazy external {@code bindService} handler and makes {@code component} visible to
   * {@code PackageManager.resolveService} and {@code queryIntentServices} for matching intents.
   */
  default void addBoundService(ComponentName component, Predicate<Intent> matcher, BoundServiceHandler handler) {
    addBoundService(matcher, handler);
  }

  /** Registers a handler for external {@code startService} / {@code startForegroundService} intents. */
  void addStartServiceHandler(Function<Intent, ComponentName> handler);

  /** Registers a broadcast interceptor; returning {@code true} consumes the broadcast. */
  void addBroadcastInterceptor(Predicate<Intent> interceptor);

  /** Registers an external {@link ContentProvider} under {@code authority}. */
  void addContentProvider(String authority, ContentProvider provider);

  /** Registers a handler for external {@code startActivityForResult} / {@code PendingIntent} flows. */
  void addActivityResultHandler(ActivityResultHandler handler);

  /** Registers synthetic package, activity, and service visibility in {@code PackageManager}. */
  void addPackage(PackageInfo info, List<ResolveInfo> activities, List<ResolveInfo> services);

  /** Registers a text control command dispatched over the {@code --control} channel. */
  void addCommand(String name, CommandHandler handler);

  /** Registers a system feature flag on {@code PackageManager} (e.g. automotive, XR, NFC HCE, Thread). */
  default void addSystemFeature(String feature, int version) {}

  /** Posts {@code action} onto Android's main looper thread. */
  default void postOnMain(Runnable action) {
    if (action != null) {
      new android.os.Handler(android.os.Looper.getMainLooper()).post(action);
    }
  }

  /** Registers an observer receiving simulated fixes from core {@code LocationSim}. */
  void addLocationObserver(Consumer<Location> observer);

  /** Device role for this instance (e.g. {@code "phone"}, {@code "watch"}, or configured scene role). */
  String deviceRole();

  /** Path or endpoint of the multi-role scene peer socket if configured, or {@code null}. */
  String scenePeerSocket();

  /** The running Android {@link Application}. */
  Application application();

  /** Persistent state directory scoped to this plugin. */
  Path stateDir();

  /** Options passed for this plugin via {@code --plugin-opt <id>.<key>=<value>}. */
  Map<String, String> options();

  /** Current simulated wall-clock time in milliseconds. */
  long currentTimeMillis();
}
