package dev.apksim;

import android.os.Environment;
import java.io.File;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowEnvironment;

/**
 * Environment's storage state of a folder: the one a test registered for it, else, on shared storage, the state of the
 * whole (Robolectric answers null).
 */
@Implements(Environment.class)
public class ShadowSimEnvironment extends ShadowEnvironment {
  @Implementation
  protected static String getExternalStorageState(File path) {
    String registered = ShadowEnvironment.getExternalStorageState(path);
    if (registered != null || !path.toPath().startsWith(Environment.getExternalStorageDirectory().toPath())) return registered;
    return Environment.getExternalStorageState();
  }

  /** Context.getExternalCacheDir(s): a device's .../Android/data/PKG/cache. Robolectric's is PKG-cache at the root. */
  @Implementation
  protected static File[] buildExternalStorageAppCacheDirs(String packageName) {
    File dir = appDir(packageName, "cache");
    dir.mkdirs();  // the framework has StorageManager make it (for its quota), whose service here does nothing
    return new File[] {dir};
  }

  /** The app's own folder [name] on shared storage, where an app's FileProvider paths (external-cache-path) look. */
  static File appDir(String packageName, String name) {
    return new File(Environment.getExternalStorageDirectory(), "Android/data/" + packageName + "/" + name);
  }

  @Implementation
  protected static String getStorageState(File path) {
    return getExternalStorageState(path);
  }
}
