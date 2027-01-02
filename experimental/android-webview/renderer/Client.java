package dev.apksim.webviewrenderer;

import android.app.Activity;
import android.app.Application;
import android.app.Service;
import android.content.ComponentName;
import android.content.Context;
import android.content.pm.ServiceInfo;
import android.os.Binder;
import android.os.Bundle;
import android.os.IBinder;
import dalvik.system.DexClassLoader;
import java.io.File;

/** Hosts one service for a trusted offline page. A separate JVM does not confer Android UID isolation. */
public final class Client extends Activity {
  private Service renderer;

  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    try {
      publish();
    } catch (ReflectiveOperationException | android.content.pm.PackageManager.NameNotFoundException e) {
      throw new IllegalStateException("Cannot start Android WebView renderer", e);
    }
  }

  private void publish() throws ReflectiveOperationException, android.content.pm.PackageManager.NameNotFoundException {
    String path = System.getProperty("apksim.experimental.androidWebView.path");
    var info = getPackageManager().getPackageArchiveInfo(path, 0);
    if (info == null) throw new IllegalStateException("Missing provider archive");
    String name = "org.chromium.content.app.SandboxedProcessService1";
    ServiceInfo service = getPackageManager().getServiceInfo(new ComponentName(info.packageName, name), 0);
    if ((service.flags & ServiceInfo.FLAG_ISOLATED_PROCESS) == 0)
      throw new IllegalStateException("Expected an isolated renderer declaration");

    var loader = new DexClassLoader(
        path + File.pathSeparator + System.getProperty("apksim.experimental.androidWebView.helper"),
        getCacheDir().getPath(),
        System.getProperty("apksim.experimental.androidWebView.lib"),
        getClassLoader());
    var type = Class.forName(name, false, loader).asSubclass(Service.class);
    if (type.getClassLoader() != loader) throw new IllegalStateException("Foreign renderer class");
    renderer = type.getConstructor().newInstance();
    Class<?> thread = Class.forName("android.app.ActivityThread");
    Service.class.getMethod("attach", Context.class, thread, String.class, IBinder.class, Application.class, Object.class)
        .invoke(renderer, getApplication(), thread.getMethod("currentActivityThread").invoke(null),
            name, new Binder(), getApplication(), null);
    renderer.onCreate();
    Class.forName("dev.apksim.Bridge", true, Service.class.getClassLoader())
        .getMethod("publish", Service.class).invoke(null, renderer);
  }
}
