package android.hardware;

import android.os.Handler;
import android.os.MemoryFile;
import java.util.ArrayList;
import android.os.Looper;
import android.os.SystemClock;
import java.util.Collections;
import java.util.IdentityHashMap;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.CopyOnWriteArrayList;

/** The default runtime's sensor catalog and pose model, scheduled on the guest's own loopers. */
public abstract class SensorManager {
  public static final int AXIS_MINUS_X = 129, AXIS_MINUS_Y = 130, AXIS_MINUS_Z = 131, AXIS_X = 1, AXIS_Y = 2,
      AXIS_Z = 3, DATA_X = 0, DATA_Y = 1, DATA_Z = 2, RAW_DATA_INDEX = 3, RAW_DATA_X = 3, RAW_DATA_Y = 4,
      RAW_DATA_Z = 5, SENSOR_ACCELEROMETER = 2, SENSOR_ALL = 127, SENSOR_DELAY_FASTEST = 0, SENSOR_DELAY_GAME = 1,
      SENSOR_DELAY_NORMAL = 3, SENSOR_DELAY_UI = 2, SENSOR_LIGHT = 16, SENSOR_MAGNETIC_FIELD = 8, SENSOR_MAX = 64,
      SENSOR_MIN = 1, SENSOR_ORIENTATION = 1, SENSOR_ORIENTATION_RAW = 128, SENSOR_PROXIMITY = 32,
      SENSOR_STATUS_ACCURACY_HIGH = 3, SENSOR_STATUS_ACCURACY_LOW = 1, SENSOR_STATUS_ACCURACY_MEDIUM = 2,
      SENSOR_STATUS_NO_CONTACT = -1, SENSOR_STATUS_UNRELIABLE = 0, SENSOR_TEMPERATURE = 4, SENSOR_TRICORDER = 64;
  public static final float GRAVITY_DEATH_STAR_I = 3.5303614E-7f, GRAVITY_EARTH = 9.80665f, GRAVITY_JUPITER = 23.12f,
      GRAVITY_MARS = 3.71f, GRAVITY_MERCURY = 3.7f, GRAVITY_MOON = 1.6f, GRAVITY_NEPTUNE = 11.0f, GRAVITY_PLUTO = 0.6f,
      GRAVITY_SATURN = 8.96f, GRAVITY_SUN = 275.0f, GRAVITY_THE_ISLAND = 4.815162f, GRAVITY_URANUS = 8.69f,
      GRAVITY_VENUS = 8.87f, LIGHT_CLOUDY = 100.0f, LIGHT_FULLMOON = 0.25f, LIGHT_NO_MOON = 0.001f,
      LIGHT_OVERCAST = 10000.0f, LIGHT_SHADE = 20000.0f, LIGHT_SUNLIGHT = 110000.0f, LIGHT_SUNLIGHT_MAX = 120000.0f,
      LIGHT_SUNRISE = 400.0f, MAGNETIC_FIELD_EARTH_MAX = 60.0f, MAGNETIC_FIELD_EARTH_MIN = 30.0f,
      PRESSURE_STANDARD_ATMOSPHERE = 1013.25f, STANDARD_GRAVITY = 9.80665f;

  private static final float G = 9.80665f;
  private static final int CONTINUOUS = 0, ON_CHANGE = 1;
  private static final String AOSP = "The Android Open Source Project";

  private static Sensor hw(String key, String name, int type, String st, float range, float res, float power, int mode,
      boolean wake, String feature) {
    boolean c = mode == CONTINUOUS;
    return new Sensor(key, name, AOSP, 1, type, st, range, res, power, c ? 10_000 : 0, c ? 500_000 : 0, mode, wake, null, feature);
  }

  private static Sensor soft(String key, String name, int version, int type, String st, float range, float res, float power) {
    return new Sensor(key, name, "AOSP", version, type, st, range, res, power, 10_000, 0, CONTINUOUS, false, null, null);
  }

  private static final Sensor ACCEL = hw("accelerometer", "Goldfish 3-axis Accelerometer", Sensor.TYPE_ACCELEROMETER, Sensor.STRING_TYPE_ACCELEROMETER, 39.300102f, 2.480159E-4f, 0.001f, CONTINUOUS, false, "android.hardware.sensor.accelerometer");
  private static final Sensor GYRO = hw("gyroscope", "Goldfish 3-axis Gyroscope", Sensor.TYPE_GYROSCOPE, Sensor.STRING_TYPE_GYROSCOPE, 16.46f, 0.001f, 0.001f, CONTINUOUS, false, "android.hardware.sensor.gyroscope");
  private static final Sensor MAG = hw("magnetometer", "Goldfish 3-axis Magnetic field sensor", Sensor.TYPE_MAGNETIC_FIELD, Sensor.STRING_TYPE_MAGNETIC_FIELD, 2000f, 0.5f, 0.001f, CONTINUOUS, false, "android.hardware.sensor.compass");
  private static final Sensor ORIENT_HW = hw("orientation", "Goldfish Orientation sensor", Sensor.TYPE_ORIENTATION, Sensor.STRING_TYPE_ORIENTATION, 360f, 1f, 0.001f, CONTINUOUS, false, null);
  private static final Sensor TEMP = hw("temperature", "Goldfish Ambient Temperature sensor", Sensor.TYPE_AMBIENT_TEMPERATURE, Sensor.STRING_TYPE_AMBIENT_TEMPERATURE, 80f, 1f, 0.001f, ON_CHANGE, false, "android.hardware.sensor.ambient_temperature");
  private static final Sensor PROX = hw("proximity", "Goldfish Proximity sensor", Sensor.TYPE_PROXIMITY, Sensor.STRING_TYPE_PROXIMITY, 1f, 1f, 0.001f, ON_CHANGE, true, "android.hardware.sensor.proximity");
  private static final Sensor LIGHT = hw("light", "Goldfish Light sensor", Sensor.TYPE_LIGHT, Sensor.STRING_TYPE_LIGHT, 40000f, 1f, 0.001f, ON_CHANGE, false, "android.hardware.sensor.light");
  private static final Sensor PRESSURE = hw("pressure", "Goldfish Pressure sensor", Sensor.TYPE_PRESSURE, Sensor.STRING_TYPE_PRESSURE, 800f, 1f, 0.001f, CONTINUOUS, false, "android.hardware.sensor.barometer");
  private static final Sensor HUMIDITY = hw("humidity", "Goldfish Humidity sensor", Sensor.TYPE_RELATIVE_HUMIDITY, Sensor.STRING_TYPE_RELATIVE_HUMIDITY, 100f, 1f, 0.001f, ON_CHANGE, false, "android.hardware.sensor.relative_humidity");
  private static final Sensor MAG_U = hw("magnetometer-uncalibrated", "Goldfish 3-axis Magnetic field sensor (uncalibrated)", Sensor.TYPE_MAGNETIC_FIELD_UNCALIBRATED, Sensor.STRING_TYPE_MAGNETIC_FIELD_UNCALIBRATED, 2000f, 0.5f, 0.001f, CONTINUOUS, false, null);
  private static final Sensor GYRO_U = hw("gyroscope-uncalibrated", "Goldfish 3-axis Gyroscope (uncalibrated)", Sensor.TYPE_GYROSCOPE_UNCALIBRATED, Sensor.STRING_TYPE_GYROSCOPE_UNCALIBRATED, 16.46f, 0.001f, 0.001f, CONTINUOUS, false, null);
  private static final Sensor ACCEL_U = hw("accelerometer-uncalibrated", "Goldfish 3-axis Accelerometer Uncalibrated", Sensor.TYPE_ACCELEROMETER_UNCALIBRATED, Sensor.STRING_TYPE_ACCELEROMETER_UNCALIBRATED, 39.300102f, 2.480159E-4f, 0.001f, CONTINUOUS, false, null);
  private static final Sensor GAME_ROT = soft("game-rotation", "Game Rotation Vector Sensor", 3, Sensor.TYPE_GAME_ROTATION_VECTOR, Sensor.STRING_TYPE_GAME_ROTATION_VECTOR, 1f, 5.9604645E-8f, 0.001f);
  private static final Sensor GEO_ROT = soft("geomagnetic-rotation", "GeoMag Rotation Vector Sensor", 3, Sensor.TYPE_GEOMAGNETIC_ROTATION_VECTOR, Sensor.STRING_TYPE_GEOMAGNETIC_ROTATION_VECTOR, 1f, 5.9604645E-8f, 0.001f);
  private static final Sensor GRAVITY = soft("gravity", "Gravity Sensor", 3, Sensor.TYPE_GRAVITY, Sensor.STRING_TYPE_GRAVITY, 19.6133f, 2.480159E-4f, 0.001f);
  private static final Sensor LINEAR = soft("linear-acceleration", "Linear Acceleration Sensor", 3, Sensor.TYPE_LINEAR_ACCELERATION, Sensor.STRING_TYPE_LINEAR_ACCELERATION, 19.6133f, 2.480159E-4f, 0.001f);
  private static final Sensor ROT = soft("rotation", "Rotation Vector Sensor", 3, Sensor.TYPE_ROTATION_VECTOR, Sensor.STRING_TYPE_ROTATION_VECTOR, 1f, 5.9604645E-8f, 0.001f);
  private static final Sensor ORIENT = soft("orientation-software", "Orientation Sensor", 1, Sensor.TYPE_ORIENTATION, Sensor.STRING_TYPE_ORIENTATION, 360f, 0.00390625f, 0.001f);
  // Not on an emulator (a phone has them): the step sensors and, on a watch, the heart rate.
  private static final Sensor STEPS = new Sensor("steps", "Step Counter", "apksim", 1, Sensor.TYPE_STEP_COUNTER, Sensor.STRING_TYPE_STEP_COUNTER, 2.14748365E9f, 1f, 0.001f, 0, 0, ON_CHANGE, false, "android.permission.ACTIVITY_RECOGNITION", "android.hardware.sensor.stepcounter");
  private static final Sensor STEP_DET = new Sensor("step-detector", "Step Detector", "apksim", 1, Sensor.TYPE_STEP_DETECTOR, Sensor.STRING_TYPE_STEP_DETECTOR, 1f, 1f, 0.001f, 0, 0, 3 /* special */, false, "android.permission.ACTIVITY_RECOGNITION", "android.hardware.sensor.stepdetector");
  private static final Sensor HEART = new Sensor("heart-rate", "Heart Rate", "apksim", 1, Sensor.TYPE_HEART_RATE, Sensor.STRING_TYPE_HEART_RATE, 300f, 1f, 0.001f, 0, 0, ON_CHANGE, false, "android.permission.BODY_SENSORS", "android.hardware.sensor.heartrate");

  // Whether the watch is on a wrist: 1 on, 0 off, on change. The framework's default sensor of this type is the wake-up one.
  private static final Sensor OFF_BODY = new Sensor("off-body", "Low Latency Off-Body Detect", "apksim", 1, Sensor.TYPE_LOW_LATENCY_OFFBODY_DETECT, Sensor.STRING_TYPE_LOW_LATENCY_OFFBODY_DETECT, 1f, 1f, 0.001f, 0, 0, ON_CHANGE, true, null, null);

  // A folding device's hinge (Fold): degrees between the two halves, 0 closed and 180 flat, on change, as a Pixel fold's.
  private static final Sensor HINGE = new Sensor("hinge-angle", "Hinge Angle", "apksim", 1, Sensor.TYPE_HINGE_ANGLE, Sensor.STRING_TYPE_HINGE_ANGLE, 360f, 1f, 0.001f, 0, 0, ON_CHANGE, true, null, "android.hardware.sensor.hinge_angle");
  private static final Sensor[] ALL_SPECS = {ACCEL, GYRO, MAG, ORIENT_HW, TEMP, PROX, LIGHT, PRESSURE, HUMIDITY, MAG_U, GYRO_U, ACCEL_U,
      GAME_ROT, GEO_ROT, GRAVITY, LINEAR, ROT, ORIENT, STEPS, STEP_DET, HEART, HINGE, OFF_BODY};

  /** The sensors a device of this kind has (before any `sensor NAME off`). */
  private static List<Sensor> kindSpecs(String kind) {
    List<Sensor> l = new ArrayList<>();
    if (kind.equals("tv")) return l;  // an Android TV emulator definition has no sensors
    boolean watch = kind.equals("watch");
    boolean desktop = kind.equals("desktop");
    l.add(ACCEL);
    l.add(GYRO);
    l.add(MAG);
    l.add(ORIENT_HW);
    if (!watch && !desktop) {
      l.add(TEMP);
      l.add(PROX);
    }
    l.add(LIGHT);
    if (!desktop) l.add(PRESSURE);
    if (!watch && !desktop) l.add(HUMIDITY);
    l.add(MAG_U);
    l.add(GYRO_U);
    l.add(ACCEL_U);
    l.add(GAME_ROT);
    l.add(GEO_ROT);
    l.add(GRAVITY);
    l.add(LINEAR);
    l.add(ROT);
    l.add(ORIENT);
    if (!desktop) {
      l.add(STEPS);
      l.add(STEP_DET);
    }
    if (watch) {
      l.add(HEART);
      l.add(OFF_BODY);
    }
    if (hasHinge()) l.add(HINGE);
    return l;
  }

  private static final Object LOCK = new Object();
  private static final CopyOnWriteArrayList<Reg> REGS = new CopyOnWriteArrayList<>();
  // Each listener shares a looper across its registrations, even if a subsequent
  // registration supplies a different Handler. A sensor still has its own timer.
  private static final Map<SensorEventListener, Looper> LOOPERS = new IdentityHashMap<>();
  private static final Set<String> REMOVED = new LinkedHashSet<>();
  private static native String kind();
  private static native int rotation();
  private static native int targetSdk();
  private static native boolean hasPermission(String permission);
  private static native void catalogChanged();
  private static native boolean hasHinge();
  private static native float hingeAngle();

  static {
    for (int i = 0; i < ALL_SPECS.length; i++) ALL_SPECS[i].handle = i + 1;
  }

  static List<Sensor> specs() {
    List<Sensor> list = kindSpecs(kind());
    synchronized (LOCK) {
      for (int i = list.size() - 1; i >= 0; i--) if (REMOVED.contains(list.get(i).key)) list.remove(i);
    }
    return list;
  }

  private static List<String> features() {
    List<String> out = new ArrayList<>();
    for (Sensor sensor : specs()) if (sensor.feature != null) out.add(sensor.feature);
    return out;
  }

  private static void syncRegs() {
    synchronized (LOCK) {
      catalogChanged();
      List<Sensor> have = specs();
      for (Reg r : REGS) {
        if (have.contains(r.sensor)) r.resume(); else r.suspend();
      }
    }
  }

  static boolean permitted(Sensor sensor) {
    if (sensor.permission == null) return true;
    if (sensor.permission.equals("android.permission.ACTIVITY_RECOGNITION") && targetSdk() < 29) return true;
    if (sensor == HEART && targetSdk() >= 36 && hasPermission("android.permission.health.READ_HEART_RATE")) return true;
    return hasPermission(sensor.permission);
  }

  protected abstract List<Sensor> getFullSensorList();

  public List<Sensor> getSensorList(int type) {
    List<Sensor> out = new ArrayList<>();
    for (Sensor s : getFullSensorList()) if (type == Sensor.TYPE_ALL || type == s.type) out.add(s);
    return Collections.unmodifiableList(out);
  }

  public Sensor getDefaultSensor(int type) {
    for (Sensor s : getFullSensorList()) if (type == s.type) return s;
    return null;
  }

  public Sensor getDefaultSensor(int type, boolean wakeUp) {
    for (Sensor s : getFullSensorList()) if (type == s.type && wakeUp == s.wakeUp) return s;
    return null;
  }

  public boolean registerListener(SensorEventListener l, Sensor sensor, int rate) { return register(l, sensor, rate, null); }
  public boolean registerListener(SensorEventListener l, Sensor sensor, int rate, int latency) { return latency >= 0 && register(l, sensor, rate, null); }
  public boolean registerListener(SensorEventListener l, Sensor sensor, int rate, Handler handler) { return register(l, sensor, rate, handler); }
  public boolean registerListener(SensorEventListener l, Sensor sensor, int rate, int latency, Handler handler) { return latency >= 0 && register(l, sensor, rate, handler); }
  public void unregisterListener(SensorEventListener listener) { unregister(listener, null); }
  public void unregisterListener(SensorEventListener listener, Sensor sensor) { unregister(listener, sensor); }

  public boolean flush(SensorEventListener listener) {
    if (listener == null) throw new IllegalArgumentException("listener cannot be null");
    boolean any = false;
    for (Reg r : REGS) {
      if (r.listener == listener && r.active) {
        any = true;
        if (listener instanceof SensorEventListener2 l) r.handler.post(() -> {
          if (r.active) l.onFlushCompleted(r.sensor);
        });
      }
    }
    return any;
  }

  public List<Sensor> getDynamicSensorList(int type) { return new ArrayList<>(); }
  /** The original bit mask covers only motion, magnetic field and the two orientation modes. */
  @Deprecated public int getSensors() {
    int mask = 0;
    for (Sensor s : specs()) {
      if (s.type == Sensor.TYPE_ACCELEROMETER) mask |= SENSOR_ACCELEROMETER;
      if (s.type == Sensor.TYPE_MAGNETIC_FIELD) mask |= SENSOR_MAGNETIC_FIELD;
      if (s.type == Sensor.TYPE_ORIENTATION) mask |= SENSOR_ORIENTATION | SENSOR_ORIENTATION_RAW;
    }
    return mask;
  }
  public boolean isDynamicSensorDiscoverySupported() { return false; }
  public boolean registerListener(SensorListener listener, int sensors) { return false; }
  public boolean registerListener(SensorListener listener, int sensors, int rate) { return false; }
  public void unregisterListener(SensorListener listener) {}
  public void unregisterListener(SensorListener listener, int sensors) {}
  public void registerDynamicSensorCallback(DynamicSensorCallback callback) {}
  public void registerDynamicSensorCallback(DynamicSensorCallback callback, Handler handler) {}
  public void unregisterDynamicSensorCallback(DynamicSensorCallback callback) {}
  public boolean requestTriggerSensor(TriggerEventListener listener, Sensor sensor) { return absent(sensor); }
  public boolean cancelTriggerSensor(TriggerEventListener listener, Sensor sensor) { return absent(sensor); }
  private static boolean absent(Sensor sensor) {
    if (sensor == null) throw new IllegalArgumentException("sensor cannot be null");
    return false;
  }
  public SensorDirectChannel createDirectChannel(MemoryFile file) { throw new UnsupportedOperationException("sensor direct channel"); }
  public SensorDirectChannel createDirectChannel(HardwareBuffer buffer) { throw new UnsupportedOperationException("sensor direct channel"); }

  public abstract static class DynamicSensorCallback {
    public void onDynamicSensorConnected(Sensor sensor) {}
    public void onDynamicSensorDisconnected(Sensor sensor) {}
  }

  private static volatile float[] gravity;  // null: at rest, from the display rotation
  private static volatile float[] gyro = new float[3];
  private static volatile long shakeStartNs = -1, shakeNs;
  private static volatile float light, proximity, pressure, humidity, temperature, steps;
  private static volatile float heartRate = Float.NaN;  // NaN: no reading (`heart-rate off`)
  private static volatile boolean worn = true;  // a watch on a wrist

  private static void defaults() {
    gravity = null;
    gyro = new float[3];
    shakeStartNs = -1;
    // What the emulator's sensors report until told otherwise (its temperature sensor reports -1e28: 20 C here).
    light = 0f;
    proximity = 1f;
    pressure = 1013.25f;
    humidity = 0f;
    temperature = 20f;
    steps = 0f;
    heartRate = Float.NaN;
    worn = true;
  }

  static {
    defaults();
  }

  /** At rest: gravity on the axis the display rotation gives (a phone upright in portrait: +y). */
  private static float[] restGravity() {
    int rot = rotation();
    return switch (rot) {
      case 1 -> new float[] {G, 0, 0};
      case 2 -> new float[] {0, -G, 0};
      case 3 -> new float[] {-G, 0, 0};
      default -> new float[] {0, G, 0};
    };
  }

  private static float[] gravityNow() {
    float[] g = gravity;
    return g != null ? g : restGravity();
  }

  /** What a shake adds to the acceleration at time ns: a decaying 8 Hz oscillation, mostly in x and y. */
  private static float[] shakeAt(long ns) {
    long start = shakeStartNs;
    if (start < 0 || shakeNs <= 0 || ns < start || ns - start > shakeNs) return new float[3];
    double t = (ns - start) / 1e9;
    double env = 1.0 - (ns - start) / (double) shakeNs;
    float s = (float) (20.0 * env * Math.sin(2 * Math.PI * 8 * t));
    return new float[] {s, 0.6f * s, 0.3f * s};
  }

  /** The earth's field in the device's frame: 47.75 uT horizontal and 9.88 vertical, as the emulator's, from gravity. */
  private static float[] field(float[] g) {
    double gn = Math.sqrt(g[0] * g[0] + g[1] * g[1] + g[2] * g[2]);
    if (gn < 1e-3) return new float[] {0, 0, 0};
    double ux = g[0] / gn, uy = g[1] / gn, uz = g[2] / gn;  // up
    // north: -z projected onto the horizontal plane (+y when the device lies flat)
    double nx = 0 - (-uz) * ux, ny = 0 - (-uz) * uy, nz = -1 - (-uz) * uz;
    double nn = Math.sqrt(nx * nx + ny * ny + nz * nz);
    if (nn < 1e-3) {
      nx = 0;
      ny = 1;
      nz = 0;
    } else {
      nx /= nn;
      ny /= nn;
      nz /= nn;
    }
    return new float[] {(float) (47.75 * nx + 9.88 * ux), (float) (47.75 * ny + 9.88 * uy), (float) (47.75 * nz + 9.88 * uz)};
  }

  private static float[] rotationMatrix(float[] g, float[] m) {
    float[] r = new float[9];
    if (!SensorManager.getRotationMatrix(r, null, g, m)) return new float[] {1, 0, 0, 0, 1, 0, 0, 0, 1};
    return r;
  }

  private static float[] quaternion(float[] r) {
    double t = r[0] + r[4] + r[8];
    double x, y, z, w;
    if (t > 0) {
      double s = Math.sqrt(t + 1) * 2;
      w = 0.25 * s;
      x = (r[7] - r[5]) / s;
      y = (r[2] - r[6]) / s;
      z = (r[3] - r[1]) / s;
    } else if (r[0] > r[4] && r[0] > r[8]) {
      double s = Math.sqrt(1 + r[0] - r[4] - r[8]) * 2;
      w = (r[7] - r[5]) / s;
      x = 0.25 * s;
      y = (r[1] + r[3]) / s;
      z = (r[2] + r[6]) / s;
    } else if (r[4] > r[8]) {
      double s = Math.sqrt(1 + r[4] - r[0] - r[8]) * 2;
      w = (r[2] - r[6]) / s;
      x = (r[1] + r[3]) / s;
      y = 0.25 * s;
      z = (r[5] + r[7]) / s;
    } else {
      double s = Math.sqrt(1 + r[8] - r[0] - r[4]) * 2;
      w = (r[3] - r[1]) / s;
      x = (r[2] + r[6]) / s;
      y = (r[5] + r[7]) / s;
      z = 0.25 * s;
    }
    if (w < 0) {  // the vector part carries the sign
      x = -x;
      y = -y;
      z = -z;
      w = -w;
    }
    return new float[] {(float) x, (float) y, (float) z, (float) w};
  }

  /** What the heart rate reads while nobody wears the watch: the event says so in its accuracy. */
  private static final float[] NO_CONTACT = {0};

  /** The values a sensor reports at time ns, or null when it has none (a heart rate with no reading). */
  private static float[] read(Sensor s, long ns) {
    float[] g = gravityNow();
    float[] sh = shakeAt(ns);
    float[] a = {g[0] + sh[0], g[1] + sh[1], g[2] + sh[2]};
    switch (s.type) {
      case 1: /* ACCELEROMETER */
        return a;
      case 35: /* ACCELEROMETER_UNCALIBRATED */
        return new float[] {a[0], a[1], a[2], 0, 0, 0};
      case 9: /* GRAVITY */
        return g.clone();
      case 10: /* LINEAR_ACCELERATION */
        return sh;
      case 4: /* GYROSCOPE */
        return gyro.clone();
      case 16: /* GYROSCOPE_UNCALIBRATED */ {
        float[] y = gyro;
        return new float[] {y[0], y[1], y[2], 0, 0, 0};
      }
      case 2: /* MAGNETIC_FIELD */
        return field(g);
      case 14: /* MAGNETIC_FIELD_UNCALIBRATED */ {
        float[] m = field(g);
        return new float[] {m[0], m[1], m[2], 0, 0, 0};
      }
      case 3: /* ORIENTATION */ {
        float[] o = new float[3];
        SensorManager.getOrientation(rotationMatrix(g, field(g)), o);
        // degrees; azimuth 0..360 as the deprecated sensor reports it
        float az = (float) Math.toDegrees(o[0]);
        return new float[] {az < 0 ? az + 360 : az, (float) Math.toDegrees(o[1]), (float) Math.toDegrees(o[2])};
      }
      case 11: /* ROTATION_VECTOR */
      case 20: /* GEOMAGNETIC_ROTATION_VECTOR */
      case 15: /* GAME_ROTATION_VECTOR */ {
        float[] q = quaternion(rotationMatrix(g, field(g)));
        return s.type == Sensor.TYPE_GAME_ROTATION_VECTOR ? q : new float[] {q[0], q[1], q[2], q[3], 0};
      }
      case 5: /* LIGHT */
        return new float[] {light};
      case 8: /* PROXIMITY */
        return new float[] {proximity};
      case 6: /* PRESSURE */
        return new float[] {pressure};
      case 12: /* RELATIVE_HUMIDITY */
        return new float[] {humidity};
      case 13: /* AMBIENT_TEMPERATURE */
        return new float[] {temperature};
      case 19: /* STEP_COUNTER */
        return new float[] {steps};
      case 18: /* STEP_DETECTOR */
        return new float[] {1};
      case 36: /* HINGE_ANGLE */
        return new float[] {hingeAngle()};
      case 21: /* HEART_RATE */
        if (!worn) return NO_CONTACT;
        return Float.isNaN(heartRate) ? null : new float[] {heartRate};
      case 34: /* LOW_LATENCY_OFFBODY_DETECT */
        return new float[] {worn ? 1 : 0};
      default:
        return null;
    }
  }

  /** One (listener, sensor) registration: a delayed message on a Handler of its own on the app's looper. */
  static final class Reg implements Runnable {
    final SensorEventListener listener;
    final Sensor sensor;
    /** Not the app's Handler: an app that clears its handler's messages (a timer reset in onSensorChanged) must not end the stream. */
    final Handler handler;
    final long periodNs;
    volatile boolean active;
    volatile boolean away;  // its sensor is not on the device now
    volatile long nextNs;
    private boolean told;  // onAccuracyChanged goes once, before the first event
    private long lastTs;

    Reg(SensorEventListener l, Sensor sensor, Looper looper, long periodNs) {
      this.listener = l;
      this.sensor = sensor;
      this.handler = new Handler(looper);
      this.periodNs = periodNs;
    }

    void stop() {
      active = false;
      handler.removeCallbacksAndMessages(null);
    }

    void suspend() {
      away = true;
      stop();
    }

    void resume() {
      if (!away) return;
      away = false;
      start();
    }

    void start() {
      active = true;
      if (sensor.mode == 3) return;  // detector fires only for actual steps
      // Capture the initial on-change value now. A command can change it before the
      // looper gets its first turn, in which case both samples must be delivered.
      if (sensor.mode == ON_CHANGE) { post(); return; }
      nextNs = SystemClock.elapsedRealtimeNanos();
      handler.postDelayed(this, this, 0);
    }

    @Override public void run() {
      if (!active) return;
      long now = SystemClock.elapsedRealtimeNanos();
      if (sensor.continuous()) {
        nextNs = Math.max(nextNs + periodNs, now);
        handler.postDelayed(this, this, Math.max(1, (nextNs - now) / 1_000_000L));
      }
      deliver(this, now);
    }

    void post() {
      // Snapshot on-change samples at the command, before another command can overwrite them.
      long now = SystemClock.elapsedRealtimeNanos();
      float[] value = read(sensor, now);
      if (value != null) handler.post(() -> deliver(this, now, value));
    }
  }

  private static void deliver(Reg r, long ns) { deliver(r, ns, read(r.sensor, ns)); }

  private static void deliver(Reg r, long ns, float[] v) {
    if (!r.active || v == null || !permitted(r.sensor)) return;
    ns = Math.max(ns, r.lastTs + 1);
    r.lastTs = ns;
    SensorEvent e = new SensorEvent(v.length);
    System.arraycopy(v, 0, e.values, 0, v.length);
    e.sensor = r.sensor;
    boolean contact = v != NO_CONTACT;
    e.accuracy = contact ? SensorManager.SENSOR_STATUS_ACCURACY_HIGH : SensorManager.SENSOR_STATUS_NO_CONTACT;
    e.timestamp = ns;
    synchronized (LOCK) { r.sensor.sent++; }
    // SensorEventQueue.dispatchSensorEvent: the accuracy differs from its stored 0. A negative one is only in the event.
    if (contact && !r.told) {
      r.told = true;
      r.listener.onAccuracyChanged(r.sensor, SensorManager.SENSOR_STATUS_ACCURACY_HIGH);
    }
    r.listener.onSensorChanged(e);
  }

  /** The hinge moved (`fold`): its listeners hear the new angle. */
  private static void hingeChanged() {
    changed(HINGE);
  }

  /** The sensors with this value changed (on-change ones tell their listeners now). */
  private static void changed(Sensor spec) {
    for (Reg r : REGS) if (r.sensor == spec && r.active && spec.mode != CONTINUOUS) r.post();
  }

  private static Sensor byType(int type) {
    for (Sensor s : specs()) if (s.type == type) return s;
    return null;
  }

  private static boolean register(SensorEventListener l, Sensor sensor, int rate, Handler handler) {
    synchronized (LOCK) {
      if (l == null || sensor == null || !specs().contains(sensor) || !permitted(sensor)) return false;
      // SENSOR_DELAY_FASTEST 0, GAME 1 (20 ms), UI 2 (66.7 ms), NORMAL 3 (200 ms), else microseconds.
      long us = switch (rate) {
        case 0 -> 0;
        case 1 -> 20_000;
        case 2 -> 66_667;
        case 3 -> 200_000;
        default -> rate;
      };
      if (rate < 0) return false;  // not a rate: refused, as on the emulator
      // An app targeting 31+ needs HIGH_SAMPLING_RATE_SENSORS for more than 200 Hz (FASTEST is 0 us): the emulator throws.
      if (sensor.continuous() && us < 5000 && targetSdk() >= 31
          && !hasPermission("android.permission.HIGH_SAMPLING_RATE_SENSORS")) {
        throw new SecurityException("To use the sampling rate of " + us + " microseconds, app needs to declare the normal permission HIGH_SAMPLING_RATE_SENSORS.");
      }
      int min = sensor.minDelayUs > 0 ? sensor.minDelayUs : 10_000;
      long period = Math.max(min, us);
      if (sensor.maxDelayUs > 0) period = Math.min(period, sensor.maxDelayUs);
      Looper looper = LOOPERS.get(l);
      if (looper == null) {
        if (LOOPERS.size() >= 128) throw new IllegalStateException("Too many sensor listeners (128)");
        looper = handler != null ? handler.getLooper() : Looper.getMainLooper();
      }
      // As SensorEventQueue.addSensor: a listener already registered for the sensor is refused, and keeps its first rate.
      for (Reg r : REGS) if (r.listener == l && r.sensor == sensor) return false;
      Reg r = new Reg(l, sensor, looper, period * 1000L);
      LOOPERS.put(l, looper);
      REGS.add(r);
      r.start();
      return true;
    }
  }

  private static void unregister(SensorEventListener l, Sensor sensor) {
    synchronized (LOCK) {
      boolean remaining = false;
      for (Reg r : REGS) {
        if (r.listener != l) continue;
        if (sensor != null && r.sensor != sensor) { remaining = true; continue; }
        r.stop();
        REGS.remove(r);
      }
      if (!remaining) LOOPERS.remove(l);
    }
  }

  private static final Map<String, String> ALIASES = new LinkedHashMap<>();

  static {
    String[][] al = {
        {"accel", "accelerometer"}, {"accelerometer", "accelerometer"}, {"gyro", "gyroscope"}, {"gyroscope", "gyroscope"},
        {"mag", "magnetometer"}, {"magnetometer", "magnetometer"}, {"compass", "magnetometer"}, {"light", "light"},
        {"proximity", "proximity"}, {"pressure", "pressure"}, {"barometer", "pressure"}, {"humidity", "humidity"},
        {"temperature", "temperature"}, {"temp", "temperature"}, {"steps", "steps"}, {"step-counter", "steps"},
        {"step-detector", "step-detector"}, {"heart-rate", "heart-rate"}, {"heartrate", "heart-rate"}, {"gravity", "gravity"},
        {"linear-accel", "linear-acceleration"}, {"linear-acceleration", "linear-acceleration"}, {"rotation", "rotation"},
        {"rotation-vector", "rotation"}, {"game-rotation", "game-rotation"}, {"orientation", "orientation"},
        {"hinge", "hinge-angle"}, {"hinge-angle", "hinge-angle"}, {"off-body", "off-body"},
    };
    for (String[] p : al) ALIASES.put(p[0], p[1]);
  }

  private static final String USAGE = "error: usage: sensor [list | accel X Y Z | gyro X Y Z | tilt PITCH ROLL | shake [MS] | light LUX | proximity near|far|CM"
      + " | pressure HPA | humidity PCT | temperature C | steps N|+N | heart-rate BPM|off | worn yes|no | reset | NAME on|off]";

  private static float num(String s) {
    float value = Float.parseFloat(s);
    if (!Float.isFinite(value)) throw new NumberFormatException(s);
    return value;
  }

  private static String command(String arg) {
    String[] a = ("sensor " + arg.trim()).split("\\s+");
    if (a.length == 1 || a.length == 2 && a[1].equals("list")) return describe();
    return set(a);
  }

  private static String set(String[] a) {
    String cmd = a[1].toLowerCase(Locale.ROOT);
    String key = ALIASES.get(cmd);
    if (key == null) for (Sensor s : ALL_SPECS) if (s.key.equals(cmd)) key = cmd;
    // A value for a sensor this kind of device never has reaches no app: say so. One taken away with `off` keeps the
    // value set meanwhile, for when it is back.
    String wanted = cmd.equals("tilt") || cmd.equals("shake") ? "accelerometer" : key;
    if ((a.length > 2 || cmd.equals("shake")) && wanted != null && !kindHas(wanted)) return "error: this device has no " + wanted + " sensor";
    if (key != null && a.length == 3 && (a[2].equals("on") || a[2].equals("off") && !key.equals("heart-rate"))) {
      synchronized (LOCK) {
        if (a[2].equals("off")) REMOVED.add(key); else REMOVED.remove(key);
      }
      // A sensor taken away stops its listeners' events; they stay registered and hear it again once it is back.
      syncRegs();
      return key + " " + a[2];
    }
    try {
      switch (cmd) {
        case "accel", "accelerometer" -> {
          if (a.length == 5) {
            gravity = new float[] {num(a[2]), num(a[3]), num(a[4])};
            return "accel " + fmt(gravity);
          }
        }
        case "gyro", "gyroscope" -> {
          if (a.length == 5) {
            gyro = new float[] {num(a[2]), num(a[3]), num(a[4])};
            return "gyro " + fmt(gyro);
          }
        }
        case "tilt" -> {
          if (a.length == 4) {
            double p = Math.toRadians(num(a[2])), r = Math.toRadians(num(a[3]));
            gravity = new float[] {(float) (-G * Math.sin(r) * Math.cos(p)), (float) (-G * Math.sin(p)), (float) (G * Math.cos(r) * Math.cos(p))};
            return "tilt " + fmt(gravity);
          }
        }
        case "shake" -> {
          long ms = a.length > 2 ? (long) num(a[2]) : 700;
          if (a.length > 3 || ms <= 0 || ms > Long.MAX_VALUE / 1_000_000L) return USAGE;
          shakeNs = ms * 1_000_000L;
          shakeStartNs = SystemClock.elapsedRealtimeNanos();
          return "shake " + ms + " ms";
        }
        case "light" -> {
          if (a.length == 3) return set(LIGHT, v -> light = v, num(a[2]));
        }
        case "pressure" -> {
          if (a.length == 3) return set(PRESSURE, v -> pressure = v, num(a[2]));
        }
        case "humidity" -> {
          if (a.length == 3) return set(HUMIDITY, v -> humidity = v, num(a[2]));
        }
        case "temperature", "temp" -> {
          if (a.length == 3) return set(TEMP, v -> temperature = v, num(a[2]));
        }
        case "proximity" -> {
          if (a.length == 3) {
            Sensor s = byType(Sensor.TYPE_PROXIMITY);
            float max = s == null ? 1f : s.range;
            float v = a[2].equals("near") ? 0f : a[2].equals("far") ? max : num(a[2]);
            return set(PROX, x -> proximity = x, v);
          }
        }
        case "steps" -> {
          if (a.length == 3) {
            float old = steps;
            boolean rel = a[2].startsWith("+");
            float n = num(rel ? a[2].substring(1) : a[2]);
            float now = rel ? old + n : n;
            if (!Float.isFinite(now) || n < 0 || n != Math.floor(n) || now > Integer.MAX_VALUE) return USAGE;
            steps = now;
            if (now != old) changed(STEPS);
            Sensor det = byType(Sensor.TYPE_STEP_DETECTOR);
            if (det != null && now > old) stepEvents(det, (int) Math.min(100, now - old));
            return "steps " + (long) now;
          }
        }
        case "heart-rate", "heartrate" -> {
          if (a.length == 3) {
            float before = heartRate;
            heartRate = a[2].equals("off") ? Float.NaN : num(a[2]);
            if (worn && !Float.isNaN(heartRate) && heartRate != before) changed(HEART);
            if (Float.isNaN(heartRate)) return "heart-rate off";
            return "heart-rate " + fmt(new float[] {heartRate}) + (worn ? "" : " (read once the watch is worn)");
          }
        }
        case "worn" -> {
          if (a.length == 3 && (a[2].equals("yes") || a[2].equals("no"))) {
            if (!kind().equals("watch")) return "error: only a watch is worn (--device watch)";
            boolean before = worn;
            worn = a[2].equals("yes");
            if (worn != before) {
              changed(OFF_BODY);
              changed(HEART);  // its reading goes, and is back once the watch is
            }
            return "worn " + a[2];
          }
        }
        case "reset" -> {
          if (a.length != 2) return USAGE;
          defaults();
          synchronized (LOCK) { REMOVED.clear(); }
          for (Sensor sensor : specs()) if (sensor.mode == ON_CHANGE) changed(sensor);
          syncRegs();
          return "sensors reset";
        }
        default -> {
        }
      }
    } catch (NumberFormatException e) {
      return USAGE;
    }
    return USAGE;
  }

  private interface FloatSetter {
    void set(float v);
  }

  private static boolean kindHas(String key) {
    for (Sensor s : kindSpecs(kind())) if (s.key.equals(key)) return true;
    return false;
  }

  private static String set(Sensor spec, FloatSetter setter, float v) {
    Sensor present = null;
    for (Sensor s : specs()) if (s.key.equals(spec.key)) present = s;
    float[] before = present == null ? null : read(present, 0);
    setter.set(v);
    if (present != null && (before == null || before[0] != v)) changed(present);
    return spec.key + " " + fmt(new float[] {v}) + (present == null ? " (the sensor is off)" : "");
  }

  /** The step detector fires once per step: n events to its listeners. */
  private static void stepEvents(Sensor det, int n) {
    for (Reg r : REGS) {
      if (r.sensor == det && r.active) {
        for (int i = 0; i < n; i++) r.post();
      }
    }
  }

  private static String fmt(float[] v) {
    StringBuilder b = new StringBuilder();
    for (int i = 0; i < v.length; i++) b.append(i > 0 ? " " : "").append(String.format(Locale.ROOT, "%.2f", v[i] == 0 ? 0f : v[i]));
    return b.toString();
  }

  private static String describe() {
    StringBuilder b = new StringBuilder();
    List<Sensor> specs = specs();
    long sentAll = 0;
    for (Sensor s : ALL_SPECS) sentAll += s.sent;
    int listeners = 0;
    for (Reg r : REGS) if (!r.away) listeners++;
    b.append("sensors: ").append(specs.size()).append(", listeners: ").append(listeners).append(", events: ").append(sentAll);
    long now = SystemClock.elapsedRealtimeNanos();
    for (Sensor s : specs) {
      float[] v = read(s, now);
      int n = 0;
      long periodNs = 0;
      for (Reg r : REGS) {
        if (r.sensor == s && r.active) {
          n++;
          periodNs = periodNs == 0 ? r.periodNs : Math.min(periodNs, r.periodNs);
        }
      }
      b.append('\n').append(s.key).append(": ").append(v == null ? "no reading" : s == HEART && !worn ? "no contact" : fmt(v)).append("  [").append(s.name).append(", type ")
          .append(s.type).append(", ").append(s.continuous() ? "continuous" : s.mode == ON_CHANGE ? "on-change" : "special")
          .append(", ").append(n).append(" listener").append(n == 1 ? "" : "s");
      if (n > 0 && s.continuous()) b.append(" at ").append(String.format(Locale.ROOT, "%.1f", periodNs / 1e6)).append(" ms");
      b.append(", ").append(s.sent).append(" events]");
    }
    if (!REMOVED.isEmpty()) b.append("\nremoved: ").append(String.join(", ", REMOVED));
    return b.toString();
  }

  /** The rotation from the device's axes to east, north and up, from gravity and the magnetic field. */
  public static boolean getRotationMatrix(float[] r, float[] i, float[] gravity, float[] field) {
    float ax = gravity[0], ay = gravity[1], az = gravity[2];
    float pull = ax * ax + ay * ay + az * az;
    if (pull < 0.01f * STANDARD_GRAVITY * STANDARD_GRAVITY) return false; // free fall
    float ex = field[0], ey = field[1], ez = field[2];
    float hx = ey * az - ez * ay, hy = ez * ax - ex * az, hz = ex * ay - ey * ax;
    float h = (float) Math.sqrt(hx * hx + hy * hy + hz * hz);
    if (h < 0.1f) return false; // the field points the way gravity does
    hx /= h; hy /= h; hz /= h;
    float a = 1 / (float) Math.sqrt(pull);
    ax *= a; ay *= a; az *= a;
    float mx = ay * hz - az * hy, my = az * hx - ax * hz, mz = ax * hy - ay * hx;
    if (r != null) {
      if (r.length == 9) set(r, hx, hy, hz, mx, my, mz, ax, ay, az);
      else if (r.length == 16) wide(r, hx, hy, hz, mx, my, mz, ax, ay, az);
    }
    if (i != null) {
      float e = 1 / (float) Math.sqrt(ex * ex + ey * ey + ez * ez);
      float c = (ex * mx + ey * my + ez * mz) * e, s = (ex * ax + ey * ay + ez * az) * e;
      if (i.length == 9) set(i, 1, 0, 0, 0, c, s, 0, -s, c);
      else if (i.length == 16) wide(i, 1, 0, 0, 0, c, s, 0, -s, c);
    }
    return true;
  }
  private static void set(float[] to, float... values) { System.arraycopy(values, 0, to, 0, 9); }
  private static void wide(float[] to, float... v) {
    for (int row = 0; row < 3; row++) {
      System.arraycopy(v, row * 3, to, row * 4, 3);
      to[row * 4 + 3] = to[12 + row] = 0;
    }
    to[15] = 1;
  }

  public static float getInclination(float[] i) { return (float) (i.length == 9 ? Math.atan2(i[5], i[4]) : Math.atan2(i[6], i[5])); }

  public static boolean remapCoordinateSystem(float[] in, int x, int y, float[] out) {
    if (in != out) return remap(in, x, y, out);
    float[] made = new float[16];
    if (!remap(in, x, y, made)) return false;
    System.arraycopy(made, 0, out, 0, out.length);
    return true;
  }
  private static boolean remap(float[] in, int x, int y, float[] out) {
    int length = out.length;
    if (in.length != length || (x & 0x7c) != 0 || (y & 0x7c) != 0 || (x & 3) == 0 || (y & 3) == 0 || (x & 3) == (y & 3)) return false;
    int z = x ^ y, ix = (x & 3) - 1, iy = (y & 3) - 1, iz = (z & 3) - 1;
    if ((ix ^ (iz + 1) % 3 | iy ^ (iz + 2) % 3) != 0) z ^= 0x80; // the third axis of a right-handed system
    boolean sx = x >= 0x80, sy = y >= 0x80, sz = z >= 0x80;
    int stride = length == 16 ? 4 : 3;
    for (int row = 0; row < 3; row++) {
      int at = row * stride;
      for (int i = 0; i < 3; i++) {
        if (ix == i) out[at + i] = sx ? -in[at] : in[at];
        if (iy == i) out[at + i] = sy ? -in[at + 1] : in[at + 1];
        if (iz == i) out[at + i] = sz ? -in[at + 2] : in[at + 2];
      }
    }
    if (length == 16) {
      out[3] = out[7] = out[11] = out[12] = out[13] = out[14] = 0;
      out[15] = 1;
    }
    return true;
  }

  /** Azimuth, pitch and roll. */
  public static float[] getOrientation(float[] r, float[] values) {
    int s = r.length == 9 ? 3 : 4;
    values[0] = (float) Math.atan2(r[1], r[s + 1]);
    values[1] = (float) Math.asin(-r[2 * s + 1]);
    values[2] = (float) Math.atan2(-r[2 * s], r[2 * s + 2]);
    return values;
  }

  public static float getAltitude(float sea, float pressure) { return 44330 * (1 - (float) Math.pow(pressure / sea, 1 / 5.255f)); }

  public static void getAngleChange(float[] change, float[] r, float[] before) {
    int n = r.length == 9 ? 3 : 4, m = before.length == 9 ? 3 : 4;
    float[][] d = new float[3][3]; // only the elements the three angles need are summed
    for (int i = 0; i < 3; i++)
      for (int j = 0; j < 3; j++) d[i][j] = before[i] * r[j] + before[m + i] * r[n + j] + before[2 * m + i] * r[2 * n + j];
    change[0] = (float) Math.atan2(d[0][1], d[1][1]);
    change[1] = (float) Math.asin(-d[2][1]);
    change[2] = (float) Math.atan2(-d[2][0], d[2][2]);
  }

  private static float scalar(float[] v) {
    if (v.length >= 4) return v[3];
    float left = 1 - v[0] * v[0] - v[1] * v[1] - v[2] * v[2];
    return left > 0 ? (float) Math.sqrt(left) : 0;
  }
  public static void getRotationMatrixFromVector(float[] r, float[] v) {
    float w = scalar(v), x = v[0], y = v[1], z = v[2];
    float xx = 2 * x * x, yy = 2 * y * y, zz = 2 * z * z, xy = 2 * x * y, zw = 2 * z * w, xz = 2 * x * z, yw = 2 * y * w, yz = 2 * y * z, xw = 2 * x * w;
    if (r.length == 9) set(r, 1 - yy - zz, xy - zw, xz + yw, xy + zw, 1 - xx - zz, yz - xw, xz - yw, yz + xw, 1 - xx - yy);
    else if (r.length == 16) wide(r, 1 - yy - zz, xy - zw, xz + yw, xy + zw, 1 - xx - zz, yz - xw, xz - yw, yz + xw, 1 - xx - yy);
  }
  public static void getQuaternionFromVector(float[] q, float[] v) {
    q[0] = scalar(v);
    q[1] = v[0];
    q[2] = v[1];
    q[3] = v[2];
  }
}
