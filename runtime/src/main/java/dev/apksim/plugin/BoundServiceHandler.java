package dev.apksim.plugin;

import android.content.ComponentName;
import android.content.Intent;
import android.os.IBinder;

/**
 * Lazy external {@code bindService} handler shared by core platform services and opt-in plugins.
 */
@FunctionalInterface
public interface BoundServiceHandler {
  /** Returns the {@link IBinder} to deliver to {@code ServiceConnection.onServiceConnected}, or null for null binding. */
  IBinder onBind(Intent intent);

  /** Called when the last connection bound to this handler unbinds. */
  default void onUnbind(Intent intent) {}

  /** Component name reported to {@code ServiceConnection.onServiceConnected}. */
  default ComponentName componentName(Intent intent) {
    return intent.getComponent();
  }
}
