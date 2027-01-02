package android.hardware;

/** The battery of a device that an app may ask about, such as a controller's. */
public abstract class BatteryState {
  public static final int STATUS_UNKNOWN = 1, STATUS_CHARGING = 2, STATUS_DISCHARGING = 3, STATUS_NOT_CHARGING = 4, STATUS_FULL = 5;
  public abstract boolean isPresent();
  public abstract int getStatus();
  public abstract float getCapacity();
}
