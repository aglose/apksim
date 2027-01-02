package android.hardware;

import java.util.List;

/** The guest device catalog. Existing managers see sensor toggles and permission changes. */
public final class SystemSensorManager extends SensorManager {
  @Override protected List<Sensor> getFullSensorList() {
    List<Sensor> sensors = specs();
    for (int i = sensors.size() - 1; i >= 0; i--) if (!permitted(sensors.get(i))) sensors.remove(i);
    return sensors;
  }

  public Sensor getSensorByHandle(int handle) {
    for (Sensor sensor : getFullSensorList()) if (sensor.getHandle() == handle) return sensor;
    return null;
  }
}
