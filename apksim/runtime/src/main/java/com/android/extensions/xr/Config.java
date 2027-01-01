package com.android.extensions.xr;

import android.app.ActivityThread;
import dev.apksim.xr.XrScene;

/** What the headset measures panels with. */
public final class Config {
  /** Panels are sized for being read at an arm's length or two: 1000 dp are a metre, whatever the density. */
  public float defaultPixelsPerMeter(float density) {
    // Not `density`, DisplayMetrics' own idea of the device's, which here is 1 whatever the display's is.
    return XrScene.pixelsPerMetre(ActivityThread.currentApplication());
  }
}
