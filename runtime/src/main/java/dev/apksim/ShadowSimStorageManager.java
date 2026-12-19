package dev.apksim;

import android.os.Environment;
import android.os.Process;
import android.os.storage.StorageManager;
import android.os.storage.StorageVolume;
import java.io.File;
import java.util.List;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowStorageManager;

/**
 * StorageManager's one volume, the emulated primary one that Environment describes (getStorageVolumes,
 * MediaStore.getExternalVolumeNames). Robolectric has none until a test adds it; those a test adds replace this one.
 */
@Implements(StorageManager.class)
public class ShadowSimStorageManager extends ShadowStorageManager {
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
}
