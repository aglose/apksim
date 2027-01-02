package dalvik.system;

import android.app.Service;
import android.content.Intent;
import android.os.Binder;
import android.os.IBinder;
import android.os.Looper;
import dev.apksim.art.PluginWallpaper;
import java.io.IOException;

/** Service factories use loadClass/newInstance/attach. Keep the DEX class name passed to
 * attach and construct it in its own interpreter once the resource package is selected. */
public final class PathClassLoader extends ClassLoader {
  private final PluginWallpaper.Runtime runtime;

  public PathClassLoader(String path, ClassLoader parent) {
    super(parent);
    try { runtime = Looper.wallpaperRuntime(path); }
    catch (IOException e) { throw new IllegalArgumentException("cannot load watch face runtime", e); }
  }

  @Override protected Class<?> findClass(String name) throws ClassNotFoundException {
    if (runtime.supports(name)) return RuntimeService.class;
    throw new ClassNotFoundException(name);
  }

  public static final class RuntimeService extends Service {
    @Override public IBinder onBind(Intent intent) {
      return new Binding(((PathClassLoader) getClassLoader()).runtime, serviceName);
    }
  }

  public static final class Binding extends Binder {
    public final PluginWallpaper.Runtime runtime;
    public final String name;
    private Binding(PluginWallpaper.Runtime runtime, String name) { this.runtime = runtime; this.name = name; }
  }
}
