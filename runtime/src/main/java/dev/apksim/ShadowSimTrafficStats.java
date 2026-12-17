package dev.apksim;

import android.net.TrafficStats;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowTrafficStats;

/** Use the same thread-local as Robolectric's get, set and clear. Android's own swap uses a separate one. */
@Implements(TrafficStats.class)
public class ShadowSimTrafficStats extends ShadowTrafficStats {
  @Implementation
  protected static int getAndSetThreadStatsTag(int tag) {
    int old = getThreadStatsTag();
    setThreadStatsTag(tag);
    return old;
  }
}
