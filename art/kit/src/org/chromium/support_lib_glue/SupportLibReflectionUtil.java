package org.chromium.support_lib_glue;

import android.app.ActivityThread;
import android.content.SharedPreferences;
import android.util.AtomicFile;
import android.webkit.CookieManager;
import android.webkit.WebSettings;
import android.webkit.WebView;
import java.io.File;
import java.lang.reflect.InvocationHandler;
import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.UUID;

/**
 * The WebView provider entry point that AndroidX loads by name. The APK supplies its own
 * boundary interfaces, so only invocation handlers cross that boundary. No host classes
 * are loaded. As in the default runtime, darkening is a per-view setting, not a page filter.
 */
public final class SupportLibReflectionUtil {
  private SupportLibReflectionUtil() {}

  public static InvocationHandler createWebViewProviderFactory() {
    return (self, method, args) -> switch (method.getName()) {
      case "getSupportedFeatures" -> WebView.getCurrentWebViewPackage() == null
          ? new String[0] : profiles() ? new String[]{"ALGORITHMIC_DARKENING", "MULTI_PROCESS_QUERY", "MULTI_PROFILE"}
          : new String[]{"ALGORITHMIC_DARKENING"};
      case "getStatics" -> (InvocationHandler) (s, m, a) -> {
        if (m.getName().equals("isMultiProcessEnabled")) return profiles();
        throw missing(m.getName());
      };
      case "createWebView" -> view((WebView) args[0]);
      case "getProfileStore" -> store();
      case "getWebkitToCompatConverter" -> converter();
      default -> throw missing(method.getName());
    };
  }

  private static native boolean profiles();
  private static native Object[] managers(String key);
  private static native InvocationHandler profile(WebView view, String name);

  private static InvocationHandler view(WebView web) {
    if (!profiles()) throw missing("createWebView");
    return (self, method, args) -> switch (method.getName()) {
      case "getProfile" -> profile(web, null);
      case "setProfile" -> {
        profile(web, (String) java.util.Objects.requireNonNull(args[0]));
        yield null;
      }
      default -> throw missing(method.getName());
    };
  }

  // Static fields belong to the guest VM. A profile name never becomes a path or native store id.
  private static final String DEFAULT = "Default";
  private static final HashMap<String, Profile> loaded = new HashMap<>();
  private static SharedPreferences names() {
    return ActivityThread.currentApplication().getSharedPreferences("apksim-web-profiles", 0);
  }

  private static synchronized Profile get(String name, boolean create) {
    Profile profile = loaded.get(name);
    if (profile != null) return profile;
    String key = null;
    if (!DEFAULT.equals(name)) {
      SharedPreferences prefs = names();
      key = prefs.getString(name, null);
      if (key == null) {
        if (!create) return null;
        key = UUID.randomUUID().toString();
        prefs.edit().putString(name, key).apply();
      }
    }
    profile = new Profile(name, key);
    loaded.put(name, profile);
    return profile;
  }

  private static synchronized boolean delete(String name) {
    if (DEFAULT.equals(name)) throw new IllegalArgumentException("Cannot delete the default profile");
    if (loaded.containsKey(name)) throw new IllegalStateException("Profile is already loaded");
    SharedPreferences prefs = names();
    String key = prefs.getString(name, null);
    if (key == null) return false;
    UUID id = UUID.fromString(key);
    prefs.edit().remove(name).apply();
    File dir = ActivityThread.currentApplication().getDataDir();
    new AtomicFile(new File(dir, "apksim-cookies-" + id + ".tsv")).delete();
    return true;
  }

  private static InvocationHandler store() {
    if (!profiles()) throw missing("getProfileStore");
    return (self, method, args) -> switch (method.getName()) {
      case "getOrCreateProfile" -> get((String) args[0], true);
      case "getProfile" -> get((String) args[0], false);
      case "deleteProfile" -> delete((String) args[0]);
      case "getAllProfileNames" -> {
        ArrayList<String> all = new ArrayList<>();
        all.add(DEFAULT);
        all.addAll(names().getAll().keySet());
        yield all;
      }
      default -> throw missing(method.getName());
    };
  }

  private static final class Profile implements InvocationHandler {
    private final String name;
    private final Object[] services;
    Profile(String name, String key) {
      this.name = name;
      services = managers(key);
    }
    CookieManager cookies() { return (CookieManager) services[0]; }
    @Override public Object invoke(Object self, Method method, Object[] args) {
      return switch (method.getName()) {
        case "getName" -> name;
        case "getCookieManager" -> cookies();
        case "getServiceWorkerController" -> services[1];
        case "getWebStorage" -> services[2];
        case "getGeoLocationPermissions" -> services[3];
        default -> throw missing(method.getName());
      };
    }
  }

  private static InvocationHandler converter() {
    return (self, method, args) -> {
      if (method.getName().equals("convertSettings")) return settings((WebSettings) args[0]);
      throw missing(method.getName());
    };
  }

  private static InvocationHandler settings(WebSettings settings) {
    return (self, method, args) -> switch (method.getName()) {
      case "setAlgorithmicDarkeningAllowed" -> {
        settings.setAlgorithmicDarkeningAllowed((Boolean) args[0]);
        yield null;
      }
      case "isAlgorithmicDarkeningAllowed" -> settings.isAlgorithmicDarkeningAllowed();
      default -> throw missing(method.getName());
    };
  }

  private static UnsupportedOperationException missing(String method) {
    return new UnsupportedOperationException("WebView does not support " + method + " for androidx.webkit");
  }
}
