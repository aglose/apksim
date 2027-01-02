package dev.apksim;

import android.content.Intent;
import android.os.BatteryManager;
import java.util.Map;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowBatteryManager;
import org.robolectric.util.ReflectionHelpers;

/**
 * BatteryManager's properties from the battery the sticky ACTION_BATTERY_CHANGED tells of (SystemBroadcasts: full, not
 * charging, until the `battery` command), so the two agree; Robolectric answers MIN_VALUE for a property no test set, which an app showed as a
 * percentage or took for an empty battery. A value a test set wins, whichever of the two getters reads it (a device
 * has one value behind both), and setIsCharging(true) counts as charging here too.
 */
@Implements(BatteryManager.class)
public class ShadowSimBatteryManager extends ShadowBatteryManager {
  private static final long FULL_MICRO_AMP_HOURS = 4_000_000;
  private static final long MICRO_AMPERES = 300_000;

  /** On a charger, as the broadcast says (`battery ac`), or once a test set it true. */
  @Implementation
  @Override
  protected boolean isCharging() {
    if (super.isCharging()) return true;
    Intent battery = SystemBroadcasts.lastSticky(Intent.ACTION_BATTERY_CHANGED);
    return battery != null && battery.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) != 0;
  }

  @Implementation
  @Override
  protected int getIntProperty(int id) {
    Long v = value(id);
    return v == null ? super.getIntProperty(id) : v.intValue();
  }

  @Implementation
  @Override
  protected long getLongProperty(int id) {
    Long v = value(id);
    return v == null ? super.getLongProperty(id) : v;
  }

  /** Null for a property the battery does not report (the energy counter, as on the emulator): Robolectric's MIN_VALUE. */
  private Long value(int id) {
    for (String set : new String[] {"longProperties", "intProperties"}) {
      Map<Integer, ? extends Number> values = ReflectionHelpers.getStaticField(ShadowBatteryManager.class, set);
      if (values.containsKey(id)) return values.get(id).longValue();
    }
    Intent battery = SystemBroadcasts.lastSticky(Intent.ACTION_BATTERY_CHANGED);
    int level = battery == null ? 100 : battery.getIntExtra(BatteryManager.EXTRA_LEVEL, 100);
    int scale = battery == null ? 100 : battery.getIntExtra(BatteryManager.EXTRA_SCALE, 100);
    int status = super.isCharging() ? BatteryManager.BATTERY_STATUS_CHARGING
        : battery == null ? BatteryManager.BATTERY_STATUS_DISCHARGING
        : battery.getIntExtra(BatteryManager.EXTRA_STATUS, BatteryManager.BATTERY_STATUS_UNKNOWN);
    long percent = scale > 0 ? 100L * level / scale : level;
    if (id == BatteryManager.BATTERY_PROPERTY_CAPACITY) return percent;
    if (id == BatteryManager.BATTERY_PROPERTY_STATUS) return (long) status;
    if (id == BatteryManager.BATTERY_PROPERTY_CHARGE_COUNTER) return FULL_MICRO_AMP_HOURS * percent / 100;
    if (id == BatteryManager.BATTERY_PROPERTY_CURRENT_NOW || id == BatteryManager.BATTERY_PROPERTY_CURRENT_AVERAGE) {
      // Into the battery is positive, out of it negative; nothing flows when it is full or held on power.
      return status == BatteryManager.BATTERY_STATUS_CHARGING ? MICRO_AMPERES
          : status == BatteryManager.BATTERY_STATUS_DISCHARGING ? -MICRO_AMPERES : 0L;
    }
    return null;
  }
}
