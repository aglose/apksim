package dev.apksim.plugin;

import android.content.Intent;
import android.os.IBinder;

@FunctionalInterface
public interface BoundServiceHandler {
  /** Return the service for this bind, or null to refuse the bind. */
  IBinder onBind(Intent intent);
}
