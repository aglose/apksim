package dev.apksim;

import android.app.Application;
import android.os.IBinder;
import java.nio.file.Path;
import java.util.function.Supplier;
import org.robolectric.shadows.ShadowServiceManager;

/**
 * Lazy helpers for Robolectric's {@link ShadowServiceManager} (patched in {@code relocate-libs.java}):
 * <ul>
 *   <li>Defers loading ~110 AIDL {@code I*Manager} interfaces until the service is actually requested via
 *       {@code ServiceManager.getService(name)}.</li>
 *   <li>Defers Health Connect ({@code dev.apksim.health.Health}, 46 {@code android.health.connect.*} classes) until
 *       {@code --health} is passed, the {@code health} command runs, or an app asks for {@code "healthconnect"}.</li>
 *   <li>Makes the services Robolectric has no binder for ({@link SimServices}) on their first lookup.</li>
 * </ul>
 */
public final class LazyBinderServices {
  private LazyBinderServices() {}

  private static volatile Application healthApp;
  private static volatile Path healthDir;
  private static volatile Supplier<String> healthTmpTag;
  private static volatile boolean healthInit;
  private static final ThreadLocal<Boolean> IN_MISS = new ThreadLocal<>();

  /** Records the context for lazy {@code Health.reset} when {@code --health} was not passed at launch. */
  public static void setHealthContext(Application app, Path deviceDir, Supplier<String> tmpTag) {
    healthApp = app;
    healthDir = deviceDir;
    healthTmpTag = tmpTag;
  }

  /** Whether {@code dev.apksim.health.Health} has been initialized in this process. */
  public static boolean healthInitialized() {
    return healthInit;
  }

  /** Marks {@code dev.apksim.health.Health} as initialized (for flush and between-test reset). */
  public static void markHealthInitialized() {
    healthInit = true;
  }

  /** Initializes Health Connect lazily if a context was recorded and it has not been initialized yet. */
  public static synchronized void ensureHealth() {
    if (healthInit) return;
    Application app = healthApp;
    if (app == null) return;
    healthInit = true;
    dev.apksim.health.Health.reset(app, healthDir, healthTmpTag != null ? healthTmpTag : () -> String.valueOf(ProcessHandle.current().pid()));
  }

  /** Resolves a lazy {@code BinderService} interface class on first {@code getBinder()} call, or null if absent. */
  public static Class<?> resolve(Class<?> clazz, String className) {
    if (clazz != null) return clazz;
    if (className == null) return null;
    try {
      return Class.forName(className, false, ClassLoader.getSystemClassLoader());
    } catch (ClassNotFoundException e) {
      return null;
    }
  }

  /** The services {@link SimServices} has, named here so that a miss on any other name does not load it. */
  private static IBinder simService(String name) {
    return switch (name) {
      case "game", "domain_verification", "midi", "people", "lights", "hardware_properties", "security_state", "serial",
          "blob_store", "sdk_sandbox", "device_lock", "pcc_sandbox", "file", "uri_grants", "content",
          "profiling_service" ->
          SimServices.binder(name);
      default -> null;
    };
  }

  /** Called by patched {@code ShadowServiceManager.getBinderForService} when a service name is not yet registered. */
  public static IBinder onMiss(String name) {
    if (Main.HAS_PLUGINS) {
      IBinder plugins = ServicePlugins.systemService(name);
      if (plugins != null) return plugins;
    }
    if ("netstats".equals(name)) return NetworkStatsService.BINDER;
    if (!"healthconnect".equals(name)) return simService(name);
    if (Boolean.TRUE.equals(IN_MISS.get())) return null;
    IN_MISS.set(Boolean.TRUE);
    try {
      ensureHealth();
      return android.os.ServiceManager.getService(name);
    } finally {
      IN_MISS.remove();
    }
  }
}
