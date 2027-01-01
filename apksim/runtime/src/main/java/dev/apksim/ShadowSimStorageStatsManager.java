package dev.apksim;

import android.app.Application;
import android.app.usage.StorageStats;
import android.app.usage.StorageStatsManager;
import android.content.pm.PackageManager.NameNotFoundException;
import android.os.Process;
import android.os.StatFs;
import android.os.UserHandle;
import android.os.storage.StorageManager;
import java.io.File;
import java.io.IOException;
import java.util.UUID;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowStorageStatsManager;
import org.robolectric.util.ReflectionHelpers;

/**
 * The size of the device's one volume, the one StatFs gives for /data, and what this app keeps on it. Robolectric's knows only what a
 * test registered: a fixed 16 GB, and an exception for the app's own package. Another app's figures need a special access, as on a device.
 */
@Implements(StorageStatsManager.class)
public class ShadowSimStorageStatsManager extends ShadowStorageStatsManager {
  private static void check(UUID volume) throws IOException {
    if (!StorageManager.UUID_DEFAULT.equals(volume)) throw new IOException("Failed to find storage device for UUID " + volume);
  }

  private static SecurityException refused() {
    return new SecurityException("Neither user " + Process.myUid() + " nor current process has android.permission.PACKAGE_USAGE_STATS.");
  }

  @Implementation
  @Override
  protected long getTotalBytes(UUID volume) throws IOException {
    check(volume);
    return new StatFs("/data").getTotalBytes();
  }

  @Implementation
  @Override
  protected long getFreeBytes(UUID volume) throws IOException {
    check(volume);
    return new StatFs("/data").getAvailableBytes();
  }

  @Implementation
  @Override
  protected StorageStats queryStatsForPackage(UUID volume, String name, UserHandle user) throws NameNotFoundException, IOException {
    check(volume);
    Application app = RuntimeEnvironment.getApplication();
    if (!app.getPackageName().equals(name)) {
      app.getPackageManager().getApplicationInfo(name, 0);
      throw refused();
    }
    return own(app);
  }

  @Implementation
  protected StorageStats queryStatsForUid(UUID volume, int uid) throws IOException {
    check(volume);
    if (uid != Process.myUid()) throw refused();
    return own(RuntimeEnvironment.getApplication());
  }

  @Implementation
  @Override
  protected StorageStats queryStatsForUser(UUID volume, UserHandle user) throws IOException {
    check(volume);
    throw refused();
  }

  private static StorageStats own(Application app) {
    StorageStats stats = ReflectionHelpers.callConstructor(StorageStats.class);
    File outside = app.getExternalFilesDir(null);
    long external = size(app.getExternalCacheDir());
    ReflectionHelpers.setField(stats, "codeBytes", new File(app.getApplicationInfo().sourceDir).length());
    // The cache folders are inside the data folders and count in both, as on a device.
    ReflectionHelpers.setField(stats, "dataBytes", size(app.getDataDir()) + size(outside == null ? null : outside.getParentFile()));
    ReflectionHelpers.setField(stats, "cacheBytes", size(app.getCacheDir()) + size(app.getCodeCacheDir()) + external);
    ReflectionHelpers.setField(stats, "externalCacheBytes", external);
    return stats;
  }

  private static long size(File file) {
    if (file == null) return 0;
    File[] children = file.listFiles();
    if (children == null) return file.length();
    long sum = 0;
    for (File child : children) sum += size(child);
    return sum;
  }
}
