package dev.apksim.wear;

import android.os.SystemClock;
import java.util.function.Consumer;

/** Health Services' data types and data points as messages (DataProto). */
final class HealthData {
  private HealthData() {}

  private static final int SAMPLE = 2;
  private static final int DOUBLE = 1;

  // Availability.DataTypeAvailability
  static final int AVAILABLE = 1, ACQUIRING = 2;

  // DataPointAccuracy.HrAccuracy.SensorStatus
  private static final int ACCURACY_HIGH = 5;

  /** A data type: the client knows one by its name, and reads its values by the format and time type. */
  record Type(String name, int timeType, int format) {
    void write(Proto.Writer w) {
      w.string(1, name).varint(2, timeType).varint(3, format);
    }
  }

  static final Type HEART_RATE = new Type("HeartRate", SAMPLE, DOUBLE);

  /** The name in a DataType message. */
  static String typeName(byte[] message) {
    Proto.Reader r = new Proto.Reader(message);
    while (r.next()) if (r.field == 1) return r.string();
    return "";
  }

  /** A heart rate measured now. */
  static Consumer<Proto.Writer> heartRate(double bpm) {
    long now = SystemClock.elapsedRealtime();
    return w -> w.message(1, HEART_RATE::write)
        .message(2, v -> v.fixed64(3, bpm))
        .varint(3, now)
        .varint(4, now)
        .message(6, a -> a.message(1, hr -> hr.varint(1, ACCURACY_HIGH)));
  }

  static Consumer<Proto.Writer> availability(Type type, int availability) {
    return w -> w.message(1, type::write).message(2, a -> a.varint(1, availability));
  }
}
