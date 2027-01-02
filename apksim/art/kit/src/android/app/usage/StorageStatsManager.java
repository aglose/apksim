package android.app.usage;

import android.content.pm.PackageManager;
import android.os.Environment;
import android.os.Process;
import android.os.StatFs;
import android.os.UserHandle;
import java.io.File;
import java.io.IOException;
import java.util.UUID;

/** The device's one volume, and what this app keeps on it: the only app that it may ask about without a special access. */
public class StorageStatsManager {
  StorageStatsManager() {}

  private static StatFs data() { return new StatFs(Environment.getDataDirectory().getPath()); }

  private static void check(UUID volume) throws IOException {
    if (volume == null) throw new NullPointerException("storageUuid");
    if (!volume.equals(android.os.storage.StorageManager.UUID_DEFAULT)) throw new IOException("Failed to find storage device for UUID " + volume);
  }

  public long getTotalBytes(UUID storageUuid) throws IOException { check(storageUuid); return data().getTotalBytes(); }
  public long getFreeBytes(UUID storageUuid) throws IOException { check(storageUuid); return data().getAvailableBytes(); }

  public StorageStats queryStatsForPackage(UUID storageUuid, String packageName, UserHandle user) throws PackageManager.NameNotFoundException, IOException {
    check(storageUuid);
    android.app.Application app = android.app.ActivityThread.currentApplication();
    if (app == null || !app.getPackageName().equals(packageName)) {
      if (app != null) app.getPackageManager().getApplicationInfo(packageName, 0);
      throw new SecurityException("Neither user " + Process.myUid() + " nor current process has android.permission.PACKAGE_USAGE_STATS.");
    }
    return own(app);
  }

  public StorageStats queryStatsForUid(UUID storageUuid, int uid) throws IOException {
    check(storageUuid);
    if (uid != Process.myUid()) throw new SecurityException("Neither user " + Process.myUid() + " nor current process has android.permission.PACKAGE_USAGE_STATS.");
    return own(android.app.ActivityThread.currentApplication());
  }

  public StorageStats queryStatsForUser(UUID storageUuid, UserHandle user) throws IOException {
    check(storageUuid);
    throw new SecurityException("Neither user " + Process.myUid() + " nor current process has android.permission.PACKAGE_USAGE_STATS.");
  }

  private static StorageStats own(android.app.Application app) {
    StorageStats stats = new StorageStats();
    if (app == null) return stats;
    stats.code = new File(app.getApplicationInfo().sourceDir).length();
    stats.cache = size(app.getCacheDir()) + size(app.getCodeCacheDir()) + size(app.getExternalCacheDir());
    stats.externalCache = size(app.getExternalCacheDir());
    // The cache folders are inside the data folders, and count in both, as on a device.
    File outside = app.getExternalFilesDir(null);
    stats.data = size(app.getDataDir()) + size(outside == null ? null : outside.getParentFile());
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
