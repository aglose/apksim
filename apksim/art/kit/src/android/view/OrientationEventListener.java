package android.view;

import android.content.Context;
import android.hardware.Sensor;
import android.hardware.SensorEvent;
import android.hardware.SensorEventListener;
import android.hardware.SensorManager;

/** Tells how far the phone is turned, in degrees, from its accelerometer. Without that sensor it cannot detect anything. */
public abstract class OrientationEventListener {
  public static final int ORIENTATION_UNKNOWN = -1;
  private final SensorManager manager;
  private final int rate;
  private final Sensor sensor;
  private SensorEventListener listener;
  private int last = ORIENTATION_UNKNOWN;

  public OrientationEventListener(Context context) { this(context, SensorManager.SENSOR_DELAY_NORMAL); }
  public OrientationEventListener(Context context, int rate) {
    this.rate = rate;
    manager = (SensorManager) context.getSystemService(Context.SENSOR_SERVICE);
    sensor = manager.getDefaultSensor(Sensor.TYPE_ACCELEROMETER);
  }

  public boolean canDetectOrientation() { return sensor != null; }

  public void enable() {
    if (sensor == null || listener != null) return;
    listener = new SensorEventListener() {
      @Override public void onAccuracyChanged(Sensor s, int accuracy) {}
      @Override public void onSensorChanged(SensorEvent event) { turned(event.values); }
    };
    manager.registerListener(listener, sensor, rate);
  }

  public void disable() {
    if (listener == null) return;
    manager.unregisterListener(listener);
    listener = null;
  }

  private void turned(float[] v) {
    int now = ORIENTATION_UNKNOWN;
    // Lying flat, gravity does not say which way is up.
    if ((v[0] * v[0] + v[1] * v[1]) * 4 >= v[2] * v[2]) {
      now = 90 - Math.round((float) Math.toDegrees(Math.atan2(v[1], -v[0])));
      now = (now % 360 + 360) % 360;
    }
    if (now != last) onOrientationChanged(last = now);
  }

  public abstract void onOrientationChanged(int orientation);
}
