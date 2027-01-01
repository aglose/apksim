package check;

import android.app.Application;
import android.app.Service;
import android.content.ComponentName;
import android.content.Context;
import android.content.ContextWrapper;
import android.content.Intent;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.os.IBinder;
import dalvik.system.PathClassLoader;
import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.PluginContext;
import java.util.List;
import java.util.function.Predicate;

/**
 * A runtime for the Watch Face Format as a watch has one, a package of its own, for scripts/format-runtime-plugin-check.sh. Its classes are the
 * fixture's FormatFace and androidx's, from the APK that -Dcheck.runtime names. A plugin that brings its runtime in its JAR creates it the same way.
 */
public final class Runtime implements ApksimPlugin {
  private Service face, control;

  @Override public void onInstall(PluginContext context) throws Exception {
    Application app = context.application();
    String file = System.getProperty("check.runtime");
    PackageInfo info = app.getPackageManager().getPackageArchiveInfo(file, 0);
    info.applicationInfo.sourceDir = info.applicationInfo.publicSourceDir = file;
    context.addPackage(info, List.of());
    // Its parent is the plugin's own loader, which has Android and nothing of the app.
    ClassLoader classes = new PathClassLoader(file, Runtime.class.getClassLoader());
    Context own = new ContextWrapper(app) {
      @Override public String getPackageName() { return info.packageName; }
      @Override public ApplicationInfo getApplicationInfo() { return info.applicationInfo; }
      @Override public ClassLoader getClassLoader() { return classes; }
    };
    // As Android does for an intent with a package. One without may find it too.
    add(context, info.packageName, "dev.apksim.watchface.FormatFace",
        i -> i.hasCategory("com.google.android.wearable.watchface.category.RUNTIME_WATCH_FACE_SERVICE")
            && (i.getPackage() == null || i.getPackage().equals(info.packageName)),
        i -> (face = face != null ? face : create(own, app, "dev.apksim.watchface.FormatFace")).onBind(i));
    add(context, info.packageName, "androidx.wear.watchface.control.WatchFaceControlService",
        i -> "com.google.android.wearable.action.WATCH_FACE_CONTROL".equals(i.getAction()) && info.packageName.equals(i.getPackage()),
        i -> (control = control != null ? control : create(own, app, "androidx.wear.watchface.control.WatchFaceControlService")).onBind(i));
  }

  private interface Binding {
    IBinder bind(Intent intent) throws Exception;
  }

  private static void add(PluginContext context, String pkg, String type, Predicate<Intent> matcher, Binding binding) {
    ComponentName name = new ComponentName(pkg, type);
    context.addBoundService(name, i -> name.equals(i.getComponent()) || matcher.test(i), i -> {
      try {
        return binding.bind(i);
      } catch (Exception e) {
        throw new IllegalStateException(e);
      }
    });
  }

  private static Service create(Context own, Application app, String type) throws Exception {
    Service s = (Service) own.getClassLoader().loadClass(type).getConstructor().newInstance();
    Class<?> thread = Class.forName("android.app.ActivityThread", false, Service.class.getClassLoader());
    Service.class.getMethod("attach", Context.class, thread, String.class, IBinder.class, Application.class, Object.class)
        .invoke(s, own, thread.getMethod("currentActivityThread").invoke(null), type, null, app, null);
    s.onCreate();
    return s;
  }

  @Override public void close() {
    if (face != null) face.onDestroy();
    if (control != null) control.onDestroy();
  }
}
