package dev.apksim;

import android.app.Application;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.webkit.WebView;
import android.webkit.WebViewDelegate;
import android.webkit.WebViewFactory;
import android.webkit.WebViewFactoryProvider;
import dalvik.system.DexClassLoader;
import java.io.File;
import java.nio.file.Path;
import java.util.Objects;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowViewGroup;

/** Parent process of the offline Android WebView experiment. The normal runtime never registers this shadow. */
@Implements(WebView.class)
public class ProviderWebView extends ShadowViewGroup {
  private static WebViewFactoryProvider factory;
  private static IllegalStateException failure;

  // Answer version queries before startup without initializing Chromium or starting a renderer.
  @Implementation
  protected static PackageInfo getCurrentWebViewPackage() {
    Application app = RuntimeEnvironment.getApplication();
    String path = System.getProperty("apksim.experimental.androidWebView.path");
    if (app == null || path == null) return null;
    PackageInfo info = app.getPackageManager().getPackageArchiveInfo(path,
        PackageManager.GET_META_DATA | PackageManager.GET_SERVICES);
    if (info == null || info.applicationInfo == null) return null;
    info.applicationInfo.sourceDir = info.applicationInfo.publicSourceDir = path;
    info.applicationInfo.nativeLibraryDir = System.getProperty("apksim.experimental.androidWebView.lib");
    info.applicationInfo.primaryCpuAbi = HostOs.apkAbi();
    return info;
  }

  @Implementation
  protected static synchronized WebViewFactoryProvider getFactory() {
    if (factory != null) return factory;
    // Native initialization and shared asset registration cannot be replayed safely in this process.
    if (failure != null) throw failure;
    try {
      factory = load();
      return factory;
    } catch (Exception | LinkageError e) {
      failure = new IllegalStateException("Android WebView provider initialization failed", e);
      throw failure;
    }
  }

  private static WebViewFactoryProvider load() throws ReflectiveOperationException {
    PackageInfo info = Objects.requireNonNull(getCurrentWebViewPackage(), "Missing WebView package");
    Application app = RuntimeEnvironment.getApplication();
    Path apk = Path.of(info.applicationInfo.sourceDir);
    Path lib = Path.of(info.applicationInfo.nativeLibraryDir);
    String helper = Objects.requireNonNull(
        System.getProperty("apksim.experimental.androidWebView.helper"), "Missing WebView helper");
    // A null parent keeps an app's own Chromium classes out of the provider's namespace.
    ClassLoader loader = new DexClassLoader(apk + File.pathSeparator + helper,
        app.getCacheDir().getPath(), lib.toString(), null);
    Class<?> type = Class.forName("com.android.webview.chromium.WebViewChromiumFactoryProviderForT", false, loader);
    Class<?> entry = Class.forName("dev.apksim.webviewhelper.NativeLoad", false, loader);
    if (type.getClassLoader() != loader || entry.getClassLoader() != loader)
      throw new IllegalStateException("WebView classes escaped the provider loader");
    entry.getMethod("load", String.class).invoke(null, lib.resolve("libwebviewchromium.so").toString());

    // The delegate queries the loaded package during create(). Use a second path for shared
    // resources since the archive query already cached the first path as ordinary ApkAssets.
    var pkg = WebViewFactory.class.getDeclaredField("sPackageInfo");
    pkg.setAccessible(true);
    Object previous = pkg.get(null);
    pkg.set(null, info);
    try {
      if (app.getAssets().addAssetPathAsSharedLibrary(apk.resolveSibling("resources.apk").toString()) == 0)
        throw new IllegalStateException("Cannot register shared WebView resources");
      var delegate = new WebViewDelegate();
      delegate.getPackageId(app.getResources(), info.packageName);
      var create = type.getMethod("create", WebViewDelegate.class);
      create.setAccessible(true);
      var provider = Objects.requireNonNull((WebViewFactoryProvider) create.invoke(null, delegate));
      var active = WebViewFactory.class.getDeclaredField("sProviderInstance");
      active.setAccessible(true);
      active.set(null, provider);
      System.err.println("[apksim] Android WebView provider ready " + info.versionName);
      return provider;
    } catch (ReflectiveOperationException | RuntimeException | LinkageError e) {
      pkg.set(null, previous);
      throw e;
    }
  }
}
