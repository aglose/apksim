package android.hardware;

/** A single sample, timestamped in nanoseconds of elapsed real time. */
public class SensorEvent {
  public final float[] values;
  public Sensor sensor;
  public long timestamp;
  public int accuracy;
  public boolean firstEventAfterDiscontinuity;

  SensorEvent(int size) { values = new float[size]; }
}
