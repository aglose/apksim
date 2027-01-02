package dev.apksim;

import android.content.Context;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.function.Function;

/** The Wear SDK's managers that plugins have (PluginContext.addWearManager), for com.google.wear.Sdk. */
public final class WearManagers {
  private static final Map<String, Function<Context, ?>> all = new ConcurrentHashMap<>();

  private WearManagers() {}

  /** What a plugin's manager of TYPE is for CONTEXT, or null without one. */
  public static <T> T get(Context context, Class<T> type) {
    Function<Context, ?> manager = all.get(type.getName());
    return manager == null ? null : type.cast(manager.apply(context));
  }

  static boolean add(Class<?> type, Function<Context, ?> manager) {
    return all.putIfAbsent(type.getName(), manager) == null;
  }

  static void clear() {
    all.clear();
  }
}
