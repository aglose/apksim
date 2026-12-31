package org.chromium.support_lib_glue;

import android.app.ActivityThread;
import android.content.SharedPreferences;
import android.net.Uri;
import android.os.Handler;
import android.util.AtomicFile;
import android.webkit.CookieManager;
import android.webkit.WebMessage;
import android.webkit.WebMessagePort;
import android.webkit.WebSettings;
import android.webkit.WebView;
import java.io.File;
import java.lang.reflect.InvocationHandler;
import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.UUID;
import java.util.concurrent.Callable;

/**
 * The WebView provider entry point that AndroidX loads by name. The APK supplies its own
 * boundary interfaces, so only invocation handlers cross that boundary. No host classes
 * are loaded. As in the default runtime, darkening is a per-view setting, not a page filter.
 */
public final class SupportLibReflectionUtil {
  private SupportLibReflectionUtil() {}

  public static InvocationHandler createWebViewProviderFactory() {
    return (self, method, args) -> switch (method.getName()) {
      case "getSupportedFeatures" -> supportedFeatures();
      case "getStatics" -> (InvocationHandler) (s, m, a) -> {
        if (m.getName().equals("isMultiProcessEnabled")) return profiles();
        throw missing(m.getName());
      };
      case "createWebView" -> view((WebView) args[0]);
      case "getProfileStore" -> store();
      case "getProxyController" -> proxyController();
      case "getWebkitToCompatConverter" -> converter();
      default -> throw missing(method.getName());
    };
  }

  private static String[] supportedFeatures() {
    if (!browser()) return new String[]{"ALGORITHMIC_DARKENING"};
    return profiles()
        ? new String[]{"ALGORITHMIC_DARKENING", "MULTI_PROCESS_QUERY", "MULTI_PROFILE", "WEB_MESSAGE_LISTENER",
            "PROXY_OVERRIDE", "PROXY_OVERRIDE_REVERSE_BYPASS"}
        : new String[]{"ALGORITHMIC_DARKENING", "PROXY_OVERRIDE", "PROXY_OVERRIDE_REVERSE_BYPASS"};
  }

  private static native boolean browser();
  private static native boolean profiles();
  private static native Object[] managers(String key);
  private static native InvocationHandler profile(WebView view, String name);
  private static native void addWebMessageListener(WebView view, String name, String[] rules, InvocationHandler listener);
  private static native void removeWebMessageListener(WebView view, String name);
  private static native void replyWebMessage(WebView view, int gen, String name, String data);
  private static native void setProxyOverride(CookieManager cookies, String[][] proxyRules, String[] bypassRules, boolean reverseBypass);
  private static native void clearProxyOverride(CookieManager cookies);

  private static InvocationHandler proxyController() {
    return (self, method, args) -> switch (method.getName()) {
      case "setProxyOverride" -> {
        String[][] proxyRules = (String[][]) args[0];
        String[] bypassRules = (String[]) args[1];
        Runnable listener = (Runnable) args[2];
        java.util.concurrent.Executor executor = (java.util.concurrent.Executor) args[3];
        boolean reverseBypass = args.length > 4 && Boolean.TRUE.equals(args[4]);
        if (executor == null) throw new IllegalArgumentException("Executor must not be null");
        setProxyOverride(null, proxyRules, bypassRules, reverseBypass);
        if (listener != null) executor.execute(listener);
        yield null;
      }
      case "clearProxyOverride" -> {
        Runnable listener = (Runnable) args[0];
        java.util.concurrent.Executor executor = (java.util.concurrent.Executor) args[1];
        if (executor == null) throw new IllegalArgumentException("Executor must not be null");
        clearProxyOverride(null);
        if (listener != null) executor.execute(listener);
        yield null;
      }
      default -> throw missing(method.getName());
    };
  }

  private static InvocationHandler view(WebView web) {
    if (!profiles()) throw missing("createWebView");
    return (self, method, args) -> switch (method.getName()) {
      case "getProfile" -> profile(web, null);
      case "setProfile" -> {
        profile(web, (String) java.util.Objects.requireNonNull(args[0]));
        yield null;
      }
      case "addWebMessageListener" -> {
        addWebMessageListener(web, (String) args[0], (String[]) args[1], (InvocationHandler) args[2]);
        yield null;
      }
      case "removeWebMessageListener" -> {
        removeWebMessageListener(web, (String) args[0]);
        yield null;
      }
      default -> throw missing(method.getName());
    };
  }

  /** Invoked by host WebMessages when a JS page posts to an addWebMessageListener object. */
  static void deliverWebMessage(WebView view, InvocationHandler listener, String data, WebMessagePort[] ports,
      Uri sourceOrigin, boolean isMainFrame, String name, int gen) {
    if (listener == null) return;
    InvocationHandler msgHandler = webMessageHandler(data, ports);
    InvocationHandler replyHandler = replyProxyHandler(view, gen, name);
    try {
      // Invoke the AndroidX boundary adapter's onPostMessage(WebView, InvocationHandler, Uri, boolean, InvocationHandler).
      listener.invoke(null, WebMessageListenerMethods.ON_POST_MESSAGE,
          new Object[]{view, msgHandler, sourceOrigin, isMainFrame, replyHandler});
    } catch (RuntimeException e) {
      throw e;
    } catch (Throwable t) {
      throw new RuntimeException(t);
    }
  }

  private interface WebMessageListenerStub {
    void onPostMessage(WebView view, InvocationHandler message, Uri sourceOrigin, boolean isMainFrame, InvocationHandler replyProxy);
  }

  private interface WebMessageCallbackStub {
    void onMessage(InvocationHandler port, InvocationHandler message);
  }

  private interface WebMessageStub {
    String getData();
    InvocationHandler[] getPorts();
  }

  private interface ReplyProxyStub {
    void postMessage(String message);
  }

  private static final class WebMessageListenerMethods {
    static final Method ON_POST_MESSAGE;
    static final Method ON_MESSAGE;
    static final Method GET_DATA;
    static final Method GET_PORTS;
    static {
      try {
        ON_POST_MESSAGE = WebMessageListenerStub.class.getMethod("onPostMessage",
            WebView.class, InvocationHandler.class, Uri.class, boolean.class, InvocationHandler.class);
        ON_MESSAGE = WebMessageCallbackStub.class.getMethod("onMessage",
            InvocationHandler.class, InvocationHandler.class);
        GET_DATA = WebMessageStub.class.getMethod("getData");
        GET_PORTS = WebMessageStub.class.getMethod("getPorts");
      } catch (NoSuchMethodException e) {
        throw new AssertionError(e);
      }
    }
  }

  private static InvocationHandler webMessageHandler(String data, WebMessagePort[] ports) {
    InvocationHandler[] portHandlers = null;
    if (ports != null && ports.length > 0) {
      portHandlers = new InvocationHandler[ports.length];
      for (int i = 0; i < ports.length; i++) portHandlers[i] = portHandler(ports[i]);
    }
    final InvocationHandler[] wrappedPorts = portHandlers;
    return (self, method, args) -> switch (method.getName()) {
      case "getData" -> data;
      case "getPorts" -> wrappedPorts;
      case "getSupportedFeatures" -> new String[0];
      default -> throw missing(method.getName());
    };
  }

  private static InvocationHandler portHandler(WebMessagePort port) {
    final InvocationHandler[] holder = new InvocationHandler[1];
    holder[0] = (self, method, args) -> switch (method.getName()) {
      case "postMessage" -> {
        InvocationHandler mh = (InvocationHandler) args[0];
        String d = (String) mh.invoke(null, WebMessageListenerMethods.GET_DATA, null);
        port.postMessage(new WebMessage(d));
        yield null;
      }
      case "close" -> {
        port.close();
        yield null;
      }
      case "setWebMessageCallback" -> {
        InvocationHandler cb = (InvocationHandler) args[0];
        Handler h = args.length > 1 ? (Handler) args[1] : null;
        if (cb == null) {
          port.setWebMessageCallback(null, h);
        } else {
          port.setWebMessageCallback(new WebMessagePort.WebMessageCallback() {
            @Override public void onMessage(WebMessagePort p, WebMessage msg) {
              try {
                cb.invoke(null, WebMessageListenerMethods.ON_MESSAGE,
                    new Object[]{holder[0], webMessageHandler(msg.getData(), msg.getPorts())});
              } catch (RuntimeException e) {
                throw e;
              } catch (Throwable t) {
                throw new RuntimeException(t);
              }
            }
          }, h);
        }
        yield null;
      }
      default -> throw missing(method.getName());
    };
    return holder[0];
  }

  private static InvocationHandler replyProxyHandler(WebView view, int gen, String name) {
    final Object[] peer = new Object[1];
    return (self, method, args) -> switch (method.getName()) {
      case "getOrCreatePeer" -> {
        if (peer[0] == null && args[0] instanceof Callable<?>) {
          peer[0] = ((Callable<?>) args[0]).call();
        }
        yield peer[0];
      }
      case "postMessage" -> {
        replyWebMessage(view, gen, name, (String) args[0]);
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
    android.webkit.ServiceWorkerController workers() { return (android.webkit.ServiceWorkerController) services[1]; }
    android.webkit.WebStorage storage() { return (android.webkit.WebStorage) services[2]; }
    @Override public Object invoke(Object self, Method method, Object[] args) {
      return switch (method.getName()) {
        case "getName" -> name;
        case "getCookieManager" -> cookies();
        case "getServiceWorkerController" -> services[1];
        case "getWebStorage" -> services[2];
        case "getGeoLocationPermissions" -> services[3];
        case "setProxyOverride" -> {
          String[][] proxyRules = (String[][]) args[0];
          String[] bypassRules = (String[]) args[1];
          Runnable listener = (Runnable) args[2];
          java.util.concurrent.Executor executor = (java.util.concurrent.Executor) args[3];
          boolean reverseBypass = args.length > 4 && Boolean.TRUE.equals(args[4]);
          if (executor == null) throw new IllegalArgumentException("Executor must not be null");
          setProxyOverride(cookies(), proxyRules, bypassRules, reverseBypass);
          if (listener != null) executor.execute(listener);
          yield null;
        }
        case "clearProxyOverride" -> {
          Runnable listener = (Runnable) args[0];
          java.util.concurrent.Executor executor = (java.util.concurrent.Executor) args[1];
          if (executor == null) throw new IllegalArgumentException("Executor must not be null");
          clearProxyOverride(cookies());
          if (listener != null) executor.execute(listener);
          yield null;
        }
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
