package android.hardware;

/** An immutable entry in SensorManager's per-device catalog. */
public final class Sensor {
  public static final int REPORTING_MODE_CONTINUOUS = 0;
  public static final int REPORTING_MODE_ONE_SHOT = 2;
  public static final int REPORTING_MODE_ON_CHANGE = 1;
  public static final int REPORTING_MODE_SPECIAL_TRIGGER = 3;
  public static final String STRING_TYPE_ACCELEROMETER = "android.sensor.accelerometer";
  public static final String STRING_TYPE_ACCELEROMETER_LIMITED_AXES = "android.sensor.accelerometer_limited_axes";
  public static final String STRING_TYPE_ACCELEROMETER_LIMITED_AXES_UNCALIBRATED = "android.sensor.accelerometer_limited_axes_uncalibrated";
  public static final String STRING_TYPE_ACCELEROMETER_UNCALIBRATED = "android.sensor.accelerometer_uncalibrated";
  public static final String STRING_TYPE_AMBIENT_TEMPERATURE = "android.sensor.ambient_temperature";
  public static final String STRING_TYPE_GAME_ROTATION_VECTOR = "android.sensor.game_rotation_vector";
  public static final String STRING_TYPE_GEOMAGNETIC_ROTATION_VECTOR = "android.sensor.geomagnetic_rotation_vector";
  public static final String STRING_TYPE_GRAVITY = "android.sensor.gravity";
  public static final String STRING_TYPE_GYROSCOPE = "android.sensor.gyroscope";
  public static final String STRING_TYPE_GYROSCOPE_LIMITED_AXES = "android.sensor.gyroscope_limited_axes";
  public static final String STRING_TYPE_GYROSCOPE_LIMITED_AXES_UNCALIBRATED = "android.sensor.gyroscope_limited_axes_uncalibrated";
  public static final String STRING_TYPE_GYROSCOPE_UNCALIBRATED = "android.sensor.gyroscope_uncalibrated";
  public static final String STRING_TYPE_HEADING = "android.sensor.heading";
  public static final String STRING_TYPE_HEAD_TRACKER = "android.sensor.head_tracker";
  public static final String STRING_TYPE_HEART_BEAT = "android.sensor.heart_beat";
  public static final String STRING_TYPE_HEART_RATE = "android.sensor.heart_rate";
  public static final String STRING_TYPE_HINGE_ANGLE = "android.sensor.hinge_angle";
  public static final String STRING_TYPE_LIGHT = "android.sensor.light";
  public static final String STRING_TYPE_LINEAR_ACCELERATION = "android.sensor.linear_acceleration";
  public static final String STRING_TYPE_LOW_LATENCY_OFFBODY_DETECT = "android.sensor.low_latency_offbody_detect";
  public static final String STRING_TYPE_MAGNETIC_FIELD = "android.sensor.magnetic_field";
  public static final String STRING_TYPE_MAGNETIC_FIELD_UNCALIBRATED = "android.sensor.magnetic_field_uncalibrated";
  public static final String STRING_TYPE_MOTION_DETECT = "android.sensor.motion_detect";
  public static final String STRING_TYPE_ORIENTATION = "android.sensor.orientation";
  public static final String STRING_TYPE_POSE_6DOF = "android.sensor.pose_6dof";
  public static final String STRING_TYPE_PRESSURE = "android.sensor.pressure";
  public static final String STRING_TYPE_PROXIMITY = "android.sensor.proximity";
  public static final String STRING_TYPE_RELATIVE_HUMIDITY = "android.sensor.relative_humidity";
  public static final String STRING_TYPE_ROTATION_VECTOR = "android.sensor.rotation_vector";
  public static final String STRING_TYPE_SIGNIFICANT_MOTION = "android.sensor.significant_motion";
  public static final String STRING_TYPE_STATIONARY_DETECT = "android.sensor.stationary_detect";
  public static final String STRING_TYPE_STEP_COUNTER = "android.sensor.step_counter";
  public static final String STRING_TYPE_STEP_DETECTOR = "android.sensor.step_detector";
  public static final String STRING_TYPE_TEMPERATURE = "android.sensor.temperature";
  public static final int TYPE_ACCELEROMETER = 1;
  public static final int TYPE_ACCELEROMETER_LIMITED_AXES = 38;
  public static final int TYPE_ACCELEROMETER_LIMITED_AXES_UNCALIBRATED = 40;
  public static final int TYPE_ACCELEROMETER_UNCALIBRATED = 35;
  public static final int TYPE_ALL = -1;
  public static final int TYPE_AMBIENT_TEMPERATURE = 13;
  public static final int TYPE_DEVICE_PRIVATE_BASE = 65536;
  public static final int TYPE_GAME_ROTATION_VECTOR = 15;
  public static final int TYPE_GEOMAGNETIC_ROTATION_VECTOR = 20;
  public static final int TYPE_GRAVITY = 9;
  public static final int TYPE_GYROSCOPE = 4;
  public static final int TYPE_GYROSCOPE_LIMITED_AXES = 39;
  public static final int TYPE_GYROSCOPE_LIMITED_AXES_UNCALIBRATED = 41;
  public static final int TYPE_GYROSCOPE_UNCALIBRATED = 16;
  public static final int TYPE_HEADING = 42;
  public static final int TYPE_HEAD_TRACKER = 37;
  public static final int TYPE_HEART_BEAT = 31;
  public static final int TYPE_HEART_RATE = 21;
  public static final int TYPE_HINGE_ANGLE = 36;
  public static final int TYPE_LIGHT = 5;
  public static final int TYPE_LINEAR_ACCELERATION = 10;
  public static final int TYPE_LOW_LATENCY_OFFBODY_DETECT = 34;
  public static final int TYPE_MAGNETIC_FIELD = 2;
  public static final int TYPE_MAGNETIC_FIELD_UNCALIBRATED = 14;
  public static final int TYPE_MOTION_DETECT = 30;
  public static final int TYPE_ORIENTATION = 3;
  public static final int TYPE_POSE_6DOF = 28;
  public static final int TYPE_PRESSURE = 6;
  public static final int TYPE_PROXIMITY = 8;
  public static final int TYPE_RELATIVE_HUMIDITY = 12;
  public static final int TYPE_ROTATION_VECTOR = 11;
  public static final int TYPE_SIGNIFICANT_MOTION = 17;
  public static final int TYPE_STATIONARY_DETECT = 29;
  public static final int TYPE_STEP_COUNTER = 19;
  public static final int TYPE_STEP_DETECTOR = 18;
  public static final int TYPE_TEMPERATURE = 7;

  final String key, name, vendor, stringType, permission, feature;
  final int type, version, minDelayUs, maxDelayUs, mode;
  final float range, resolution, power;
  final boolean wakeUp;
  int handle;
  long sent;

  Sensor(String key, String name, String vendor, int version, int type, String stringType, float range,
      float resolution, float power, int minDelayUs, int maxDelayUs, int mode, boolean wakeUp, String permission,
      String feature) {
    this.key = key;
    this.name = name;
    this.vendor = vendor;
    this.version = version;
    this.type = type;
    this.stringType = stringType;
    this.range = range;
    this.resolution = resolution;
    this.power = power;
    this.minDelayUs = minDelayUs;
    this.maxDelayUs = maxDelayUs;
    this.mode = mode;
    this.wakeUp = wakeUp;
    this.permission = permission;
    this.feature = feature;
  }

  boolean continuous() { return mode == REPORTING_MODE_CONTINUOUS; }
  public String getName() { return name; }
  public String getVendor() { return vendor; }
  public String getStringType() { return stringType; }
  public int getType() { return type; }
  public int getVersion() { return version; }
  public int getId() { return 0; } // no persistent per-app ID; the handle only indexes the current catalog
  public int getHandle() { return handle; }
  public float getMaximumRange() { return range; }
  public float getResolution() { return resolution; }
  public float getPower() { return power; }
  public int getMinDelay() { return minDelayUs; }
  public int getMaxDelay() { return maxDelayUs; }
  public int getReportingMode() { return mode; }
  public boolean isWakeUpSensor() { return wakeUp; }
  public String getRequiredPermission() { return permission == null ? "" : permission; }
  public int getFifoMaxEventCount() { return 0; }
  public int getFifoReservedEventCount() { return 0; }
  public int getHighestDirectReportRateLevel() { return 0; }
  public boolean isDirectChannelTypeSupported(int type) { return false; }
  public boolean isDynamicSensor() { return false; }
  public boolean isAdditionalInfoSupported() {
    return type == TYPE_ACCELEROMETER || type == TYPE_GYROSCOPE;
  }

  @Override public String toString() {
    return "{Sensor name=\"" + name + "\", vendor=\"" + vendor + "\", version=" + version + ", type=" + type
        + ", maxRange=" + range + ", resolution=" + resolution + ", power=" + power + ", minDelay=" + minDelayUs + "}";
  }
}
