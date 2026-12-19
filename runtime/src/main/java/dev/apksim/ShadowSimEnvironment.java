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

  @Implementation
  protected static String getStorageState(File path) {
    return getExternalStorageState(path);
  }
}
