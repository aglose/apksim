package dev.apksim;

import java.io.IOException;
import java.nio.file.FileSystemException;
import java.util.HashMap;
import java.util.Map;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowFileObserver;
import org.robolectric.util.ReflectionHelpers;

/** Android skips a failed inotify_add_watch and continues registering the other paths. */
@Implements(android.os.FileObserver.class)
public class ShadowSimFileObserver extends ShadowFileObserver {
  // WatcherRunnable reads the same HashMap. Restore skipped entries only after stop, or if no
  // watcher started. A later start can then retry a directory that has appeared in the meantime.
  private Map<String, Object> skipped;

  @Override
  @Implementation
  protected synchronized void startWatching() throws IOException {
    if (skipped != null) return;
    boolean started = false;
    try {
      while (true) {
        try {
          super.startWatching();
          started = true;
          return;
        } catch (FileSystemException failure) {
          Map<String, Object> dirs = ReflectionHelpers.getField(this, "watchedDirectories");
          String path = failure.getFile();
          Object entry = dirs.remove(path);
          if (entry == null) throw failure;
          if (skipped == null) skipped = new HashMap<>();
          skipped.put(path, entry);
          if (dirs.isEmpty()) return;
        }
      }
    } finally {
      if (!started) restoreDirectories();
    }
  }

  @Override
  @Implementation
  protected synchronized void stopWatching() {
    super.stopWatching();
    restoreDirectories();
  }

  private void restoreDirectories() {
    if (skipped == null) return;
    Map<String, Object> dirs = ReflectionHelpers.getField(this, "watchedDirectories");
    dirs.putAll(skipped);
    skipped = null;
  }
}
