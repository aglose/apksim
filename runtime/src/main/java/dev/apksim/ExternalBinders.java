package dev.apksim;

import android.app.Application;
import android.content.ComponentName;
import android.content.Intent;
import android.content.ServiceConnection;
import android.content.pm.ResolveInfo;
import android.content.pm.ServiceInfo;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import dev.apksim.plugin.BoundServiceHandler;
import java.util.ArrayList;
import java.util.Collections;
import java.util.IdentityHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.Executor;
import java.util.function.Predicate;

/**
 * Shared lazy external-service Binder table for both core platform services (e.g. Wear Health
 * Services, Wear Weather) and opt-in plugins ({@link Plugins}).
 *
 * <p>Fast-pathed on {@link #hasEntries} so ordinary launches with no external services pay a
 * single volatile read and load nothing.
 */
public final class ExternalBinders {
  private record Entry(
      ComponentName component,
      Predicate<Intent> matcher,
      BoundServiceHandler handler,
      boolean pluginOwned) {}

  private record ActiveBinding(Entry entry, Intent intent, ComponentName name) {}

  /** Fast-path guard: {@code false} until a core service or plugin registers an external binder. */
  public static volatile boolean hasEntries;

  private static final List<Entry> ENTRIES = new CopyOnWriteArrayList<>();
  private static final Map<ServiceConnection, List<ActiveBinding>> ACTIVE =
      Collections.synchronizedMap(new IdentityHashMap<>());

  private ExternalBinders() {}

  /**
   * Registers a lazy external {@code bindService} handler.
   *
   * @param component optional component name exposed to {@code PackageManager.resolveService} /
   *     {@code queryIntentServices} and reported to {@code onServiceConnected}
   * @param matcher predicate matching incoming bind intents
   * @param handler lazy binder provider
   * @param pluginOwned true when registered by an opt-in plugin (cleared on {@link #resetPlugins})
   */
  public static void register(
      ComponentName component,
      Predicate<Intent> matcher,
      BoundServiceHandler handler,
      boolean pluginOwned) {
    if (matcher == null || handler == null) {
      throw new IllegalArgumentException("matcher and handler must be non-null");
    }
    ENTRIES.add(new Entry(component, matcher, handler, pluginOwned));
    hasEntries = true;
  }

  /** Attempts to bind an external service; returns {@code true} if an entry matched. */
  static boolean bind(
      Application app,
      Intent intent,
      int flags,
      Executor executor,
      ServiceConnection connection) {
    if (!hasEntries || intent == null || connection == null) return false;
    Entry matched = findMatch(intent);
    if (matched == null) return false;
    Intent copy = new Intent(intent);
    ComponentName cn = matched.handler.componentName(copy);
    if (cn == null) cn = matched.component;
    if (cn == null) cn = copy.getComponent();
    if (cn == null) {
      String pkg = copy.getPackage() != null ? copy.getPackage() : "android";
      String cls = copy.getAction() != null ? copy.getAction() : "ExternalService";
      cn = new ComponentName(pkg, cls);
    }
    ComponentName finalName = cn;
    synchronized (ACTIVE) {
      ACTIVE.computeIfAbsent(connection, k -> new ArrayList<>())
          .add(new ActiveBinding(matched, copy, finalName));
    }
    Runnable deliver = () -> {
      synchronized (ACTIVE) {
        if (!ACTIVE.containsKey(connection)) return;
      }
      IBinder binder = matched.handler.onBind(copy);
      if (binder != null) {
        connection.onServiceConnected(finalName, binder);
      } else {
        connection.onNullBinding(finalName);
      }
    };
    if (executor != null) {
      executor.execute(deliver);
    } else {
      new Handler(Looper.getMainLooper()).post(deliver);
    }
    return true;
  }

  /** Unbinds any external bindings held by {@code connection}; returns {@code true} if any existed. */
  static boolean unbind(ServiceConnection connection) {
    if (!hasEntries || connection == null) return false;
    List<ActiveBinding> bindings;
    synchronized (ACTIVE) {
      bindings = ACTIVE.remove(connection);
    }
    if (bindings == null || bindings.isEmpty()) return false;
    Handler main = new Handler(Looper.getMainLooper());
    main.post(() -> {
      for (ActiveBinding b : bindings) {
        try {
          b.entry.handler.onUnbind(b.intent);
        } catch (RuntimeException e) {
          System.err.println("[apksim] external service onUnbind failed for " + b.name + ": " + e);
        }
      }
    });
    return true;
  }

  /**
   * Returns synthetic {@link ResolveInfo} entries for registered external services matching
   * {@code intent}, so {@code PackageManager.resolveService} and {@code queryIntentServices}
   * report them to client SDKs before binding.
   */
  public static List<ResolveInfo> resolveServices(Intent intent) {
    if (!hasEntries || intent == null) return List.of();
    List<ResolveInfo> out = null;
    for (Entry e : ENTRIES) {
      if (e.component == null) continue;
      if (!safeMatch(e.matcher, intent)) continue;
      ResolveInfo ri = new ResolveInfo();
      ServiceInfo si = new ServiceInfo();
      si.packageName = e.component.getPackageName();
      si.name = e.component.getClassName();
      si.exported = true;
      si.enabled = true;
      ri.serviceInfo = si;
      if (out == null) out = new ArrayList<>(2);
      out.add(ri);
    }
    return out == null ? List.of() : out;
  }

  /** Clears plugin-owned entries and active connections (between {@code --instrument} tests). */
  static void resetPlugins() {
    ACTIVE.clear();
    ENTRIES.removeIf(e -> e.pluginOwned);
    hasEntries = !ENTRIES.isEmpty();
  }

  /** Clears all entries and active connections. */
  static void resetAll() {
    ACTIVE.clear();
    ENTRIES.clear();
    hasEntries = false;
  }

  private static Entry findMatch(Intent intent) {
    for (Entry e : ENTRIES) {
      if (safeMatch(e.matcher, intent)) return e;
    }
    return null;
  }

  private static boolean safeMatch(Predicate<Intent> matcher, Intent intent) {
    try {
      return matcher.test(intent);
    } catch (RuntimeException e) {
      return false;
    }
  }
}
