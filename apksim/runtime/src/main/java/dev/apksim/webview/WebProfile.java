package dev.apksim.webview;

import android.app.ActivityThread;
import android.content.SharedPreferences;
import android.webkit.CookieManager;
import android.webkit.GeolocationPermissions;
import android.webkit.ServiceWorkerController;
import android.webkit.ValueCallback;
import android.webkit.WebStorage;
import dev.apksim.ShadowSimCookieManager;
import java.lang.reflect.InvocationHandler;
import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Map;
import java.util.Set;
import java.util.UUID;

/** AndroidX's ProfileStore and Profile boundaries. A name is never a file name or a native store identifier. */
final class WebProfile implements InvocationHandler {
  static final String DEFAULT = "Default";
  private static Map<String, WebProfile> loaded;
  private static long nextId;

  final long id;
  boolean prepared;
  final CookieManager cookies;
  private final String name;
  private final WebStorage storage;
  private final GeolocationPermissions locations;
  private final ServiceWorkerController workers;

  private WebProfile(String name, UUID file) {
    this.name = name;
    id = file == null ? 0 : ++nextId;
    cookies = file == null ? CookieManager.getInstance() : ShadowSimCookieManager.named(file);
    storage = file == null ? WebStorage.getInstance() : new WebStorage();
    locations = file == null ? GeolocationPermissions.getInstance() : new Locations();
    workers = file == null ? ServiceWorkerController.getInstance() : new SimServiceWorkers();
  }

  private static SharedPreferences names() {
    return ActivityThread.currentApplication().getSharedPreferences("apksim-web-profiles", 0);
  }

  static synchronized WebProfile get(String name, boolean create) {
    if (loaded == null) loaded = new HashMap<>();
    WebProfile profile = loaded.get(name);
    if (profile != null) return profile;
    UUID file = null;
    if (!DEFAULT.equals(name)) {
      SharedPreferences prefs = names();
      String key = prefs.getString(name, null);
      if (key == null) {
        if (!create) return null;
        file = UUID.randomUUID();
        prefs.edit().putString(name, file.toString()).apply();
      } else file = UUID.fromString(key);
    }
    profile = new WebProfile(name, file);
    loaded.put(name, profile);
    return profile;
  }

  private static synchronized boolean delete(String name) {
    if (DEFAULT.equals(name)) throw new IllegalArgumentException("Cannot delete the default profile");
    // AndroidX forbids deleting even a profile retrieved from the store with no WebView attached.
    if (loaded != null && loaded.containsKey(name)) throw new IllegalStateException("Profile is already loaded");
    SharedPreferences prefs = names();
    String key = prefs.getString(name, null);
    if (key == null) return false;
    prefs.edit().remove(name).apply();
    ShadowSimCookieManager.deleteNamed(UUID.fromString(key));
    return true;
  }

  static synchronized void reset() {
    loaded = null;
  }

  /** AndroidX may keep this handler across test resets. Resolve the current app at each call. */
  static InvocationHandler store() {
    return (self, method, args) -> switch (method.getName()) {
      case "getOrCreateProfile" -> get((String) args[0], true);
      case "getProfile" -> get((String) args[0], false);
      case "getAllProfileNames" -> {
        var names = new ArrayList<String>();
        names.add(DEFAULT);
        names.addAll(names().getAll().keySet());
        yield names;
      }
      case "deleteProfile" -> delete((String) args[0]);
      default -> throw SupportLibGlue.missing(method.getName());
    };
  }

  @Override public Object invoke(Object self, Method method, Object[] args) {
    return switch (method.getName()) {
      case "getName" -> name;
      case "getCookieManager" -> cookies;
      case "getWebStorage" -> storage;
      case "getGeoLocationPermissions" -> locations;
      case "getServiceWorkerController" -> workers;
      default -> throw SupportLibGlue.missing(method.getName());
    };
  }

  /** Grants belong to one profile. Pages themselves have no geolocation provider yet. */
  static final class Locations extends GeolocationPermissions {
    private final Set<String> allowed = new HashSet<>();
    @Override public void allow(String origin) { allowed.add(origin); }
    @Override public void clear(String origin) { allowed.remove(origin); }
    @Override public void clearAll() { allowed.clear(); }
    @Override public void getAllowed(String origin, ValueCallback<Boolean> callback) { callback.onReceiveValue(allowed.contains(origin)); }
    @Override public void getOrigins(ValueCallback<Set<String>> callback) { callback.onReceiveValue(new HashSet<>(allowed)); }
    public Object $$robo$getData() { return RoboData.of(this); }
  }
}
