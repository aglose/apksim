package dev.apksim;

import android.app.Application;
import android.os.StatFs;
import android.system.ErrnoException;
import android.system.OsConstants;
import java.io.File;
import java.util.regex.Pattern;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowStatFs;
import org.robolectric.util.ReflectionHelpers;

/**
 * The space of the disk a path is on, in 4096-byte blocks. Robolectric answers 0 bytes in total and free for a path no
 * test registered, so an app that looks before a download or a recording said there was no room, and one showing a
 * percentage divided by zero. Read from the host with the JDK's own calls, which libdevicepaths maps for external
 * storage. A path of a device that the host does not have (/data, /system...) has the figures of the app's
 * data folder; another that does not exist throws, as on a device. What a test registered (ShadowStatFs.registerStats)
 * wins. A beamed app (an APK a web site sent) sees a 128 GB device with half of it
 * free, whatever the visitor's disk: a figure that followed it would help identify the machine. Os.statvfs says the same (OsFiles);
 * java.io.File's getTotalSpace and getFreeSpace, and native statvfs, still give a beamed app the host's.
 */
@Implements(StatFs.class)
public class ShadowSimStatFs extends ShadowStatFs {
  private static final Pattern DEVICE = Pattern.compile(
      "/(data|cache|system|vendor|product|system_ext|odm|sdcard)(/.*)?|/storage(/(emulated|self)(/.*)?)?|/mnt(/sdcard(/.*)?)?");
  static final long BEAM_TOTAL = (128L << 30) / BLOCK_SIZE;

  private boolean registered;
  private long total;
  private long free;
  private long available;

  @Implementation
  @Override
  protected void restat(String path) {
    super.restat(path);
    registered = ReflectionHelpers.getField(this, "stat") != ReflectionHelpers.getStaticField(ShadowStatFs.class, "DEFAULT_STATS");
    if (registered) return;
    File f = new File(path);
    if (!f.exists()) {
      Application app = DEVICE.matcher(path.replace(File.separatorChar, '/')).matches() ? RuntimeEnvironment.getApplication() : null;
      if (app == null) {
        throw new IllegalArgumentException("Invalid path: " + path, new ErrnoException("statvfs", OsConstants.ENOENT));
      }
      f = new File(app.getApplicationInfo().dataDir);
    }
    total = f.getTotalSpace() / BLOCK_SIZE;
    free = f.getFreeSpace() / BLOCK_SIZE;
    available = f.getUsableSpace() / BLOCK_SIZE;
    if (BeamSandbox.ON) {
      total = BEAM_TOTAL;
      free = available = BEAM_TOTAL / 2;
    }
  }

  private static int clamp(long blocks) {
    return (int) Math.min(Integer.MAX_VALUE, blocks);
  }

  @Implementation
  @Override
  protected int getBlockCount() {
    return registered ? super.getBlockCount() : clamp(total);
  }

  @Implementation
  @Override
  protected long getBlockCountLong() {
    return registered ? super.getBlockCountLong() : total;
  }

  @Implementation
  @Override
  protected int getFreeBlocks() {
    return registered ? super.getFreeBlocks() : clamp(free);
  }

  @Implementation
  @Override
  protected long getFreeBlocksLong() {
    return registered ? super.getFreeBlocksLong() : free;
  }

  @Implementation
  @Override
  protected int getAvailableBlocks() {
    return registered ? super.getAvailableBlocks() : clamp(available);
  }

  @Implementation
  @Override
  protected long getAvailableBlocksLong() {
    return registered ? super.getAvailableBlocksLong() : available;
  }
}
