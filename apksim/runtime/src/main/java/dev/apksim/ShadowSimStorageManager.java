package dev.apksim;

import android.content.Context;
import android.os.Environment;
import android.os.Process;
import android.os.StatFs;
import android.os.storage.StorageManager;
import android.os.storage.StorageVolume;
import java.io.File;
import java.io.FileNotFoundException;
import java.io.IOException;
import java.nio.file.FileVisitResult;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.SimpleFileVisitor;
import java.nio.file.attribute.BasicFileAttributes;
import java.util.List;
import java.util.UUID;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadows.ShadowStorageManager;
import org.robolectric.util.ReflectionHelpers;

/**
 * StorageManager's one volume, the emulated primary one that Environment describes (getStorageVolumes,
 * MediaStore.getExternalVolumeNames). Robolectric has none until a test adds it; those a test adds replace this one.
 * The app's data is on the same storage (getUuidForPath), with the quota a device gives an app's caches.
 */
@Implements(StorageManager.class)
public class ShadowSimStorageManager extends ShadowStorageManager {
  /** StorageManagerService's quota for an app it has not worked one out for yet. */
  private static final long CACHE_QUOTA = 64L << 20;

  @RealObject private StorageManager real;

  private static StorageVolume primary() {
    File path = Environment.getExternalStorageDirectory();
    return new StorageVolume("emulated;0", path, path, "Internal shared storage", true, false, true, false, false, 0,
        Process.myUserHandle(), StorageManager.UUID_DEFAULT, null, Environment.getExternalStorageState());
  }

  @Implementation
  protected static StorageVolume[] getVolumeList(int userId, int flags) {
    StorageVolume[] added = ShadowStorageManager.getVolumeList(userId, flags);
    return added.length > 0 ? added : new StorageVolume[] {primary()};
  }

  @Implementation
  @Override
  public StorageVolume[] getVolumeList() {
    return getVolumeList(0, 0);
  }

  @Implementation
  @Override
  protected List<StorageVolume> getStorageVolumes() {
    return List.of(getVolumeList(0, 0));
  }

  @Implementation
  @Override
  public StorageVolume getStorageVolume(File file) {
    for (StorageVolume v : getVolumeList(0, 0)) {
      if (file.toPath().toAbsolutePath().startsWith(v.getPathFile().toPath().toAbsolutePath())) return v;
    }
    return null;
  }

  /** The framework asks the mount service for its volumes here, which answers null. */
  @Implementation
  protected UUID getUuidForPath(File path) throws IOException {
    Context context = context();
    Path p = path.getCanonicalFile().toPath();
    for (File f : new File[] {Environment.getDataDirectory(), context.getDataDir(), context.getCacheDir(),
        Environment.getExternalStorageDirectory()}) {
      if (f != null && p.startsWith(f.getCanonicalFile().toPath())) return StorageManager.UUID_DEFAULT;
    }
    throw new FileNotFoundException("Failed to find a storage device for " + path);
  }

  @Implementation
  protected long getCacheQuotaBytes(UUID storage) {
    return CACHE_QUOTA;
  }

  /** What StatFs says is available, less what the system keeps for itself (StorageManager.getStorageLowBytes: 5%, at most 500 MB). */
  @Implementation
  protected long getAllocatableBytes(UUID storage, int flags) throws IOException {
    StatFs stat = new StatFs(context().getDataDir().getPath());
    return Math.max(0, stat.getAvailableBytes() - Math.min(stat.getTotalBytes() / 20, 500L << 20));
  }

  /** What the app's cache folders hold now. */
  @Implementation
  protected long getCacheSizeBytes(UUID storage) throws IOException {
    Context context = context();
    long[] size = {0};
    for (File f : new File[] {context.getCacheDir(), context.getCodeCacheDir(), context.getExternalCacheDir()}) {
      if (f == null || !f.isDirectory()) continue;
      Files.walkFileTree(f.toPath(), new SimpleFileVisitor<>() {
        @Override public FileVisitResult visitFile(Path file, BasicFileAttributes a) {
          size[0] += a.size();
          return FileVisitResult.CONTINUE;
        }
        @Override public FileVisitResult visitFileFailed(Path file, IOException e) {
          return FileVisitResult.CONTINUE;  // deleted meanwhile
        }
      });
    }
    return size[0];
  }

  private Context context() {
    Context c = ReflectionHelpers.getField(real, "mContext");
    return c != null ? c : RuntimeEnvironment.getApplication();
  }
}
