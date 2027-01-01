package android.os.storage;

import android.app.ActivityThread;
import android.app.usage.StorageStatsManager;
import android.net.Uri;
import android.os.Process;
import android.os.Environment;
import android.system.ErrnoException;
import android.system.Os;
import java.io.File;
import java.io.FileDescriptor;
import java.io.FileNotFoundException;
import java.io.IOException;
import java.util.ArrayList;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.Executor;

/** The storage volumes. There is one, which never changes and holds no opaque files (OBB). */
public class StorageManager {
  public static final String ACTION_CLEAR_APP_CACHE = "android.os.storage.action.CLEAR_APP_CACHE",
      ACTION_MANAGE_STORAGE = "android.os.storage.action.MANAGE_STORAGE",
      EXTRA_REQUESTED_BYTES = "android.os.storage.extra.REQUESTED_BYTES", EXTRA_UUID = "android.os.storage.extra.UUID";
  public static final UUID UUID_DEFAULT = UUID.fromString("41217664-9172-527a-b3d5-edabb50a7d69");
  private static final StorageVolume VOLUME = new StorageVolume();

  public List<StorageVolume> getStorageVolumes() {
    List<StorageVolume> all = new ArrayList<>();
    all.add(VOLUME);
    return all;
  }
  public List<StorageVolume> getStorageVolumesIncludingSharedProfiles() {
    throw new SecurityException("Caller does not hold android.permission.INTERACT_ACROSS_USERS or android.permission.MANAGE_USERS");
  }
  public List<StorageVolume> getRecentStorageVolumes() { return getStorageVolumes(); }
  public StorageVolume getPrimaryStorageVolume() { return VOLUME; }
  public StorageVolume getStorageVolume(File file) { return inside(file, VOLUME.getDirectory()) ? VOLUME : null; }
  public StorageVolume getStorageVolume(Uri uri) {
    List<String> path = uri.getPathSegments();
    String name = path.isEmpty() ? "" : path.get(0);
    if (name.equals("external") || name.equals("external_primary")) return VOLUME;
    throw new IllegalStateException("Unknown volume for " + uri);
  }
  private static boolean inside(File file, File folder) {
    String path = file.getAbsolutePath(), top = folder.getAbsolutePath();
    return path.equals(top) || path.startsWith(top + "/");
  }
  public UUID getUuidForPath(File path) throws IOException {
    File resolved = path.getCanonicalFile();
    if (inside(resolved, Environment.getDataDirectory()) || inside(resolved, VOLUME.getDirectory())) return UUID_DEFAULT;
    throw new FileNotFoundException("Failed to find a storage device for " + path);
  }
  public void registerStorageVolumeCallback(Executor executor, StorageVolumeCallback callback) {}
  public void unregisterStorageVolumeCallback(StorageVolumeCallback callback) {}
  public static class StorageVolumeCallback { public void onStateChanged(StorageVolume volume) {} }

  // Encryption is a property of real flash memory, and rollback checkpoints of its updates.
  public boolean isEncrypted(File file) { return false; }
  public boolean isCheckpointSupported() { return true; }
  public boolean isAllocationSupported(FileDescriptor fd) { return true; }
  public long getAllocatableBytes(UUID volume) throws IOException { return Environment.getDataDirectory().getUsableSpace(); }
  public void allocateBytes(UUID volume, long bytes) throws IOException {
    if (bytes > getAllocatableBytes(volume)) throw new IOException("Failed to allocate " + bytes);
  }
  public void allocateBytes(FileDescriptor fd, long bytes) throws IOException {
    try { Os.posix_fallocate(fd, 0, bytes); }
    catch (ErrnoException e) { throw new IOException(e.getMessage(), e); }
  }
  public long getCacheQuotaBytes(UUID volume) throws IOException { return 64L << 20; }
  public long getCacheSizeBytes(UUID volume) throws IOException {
    StorageStatsManager stats = ActivityThread.currentApplication().getSystemService(StorageStatsManager.class);
    return stats.queryStatsForUid(volume, Process.myUid()).getCacheBytes();
  }

  public boolean isObbMounted(String path) { return false; }
  public String getMountedObbPath(String path) { return null; }
}
