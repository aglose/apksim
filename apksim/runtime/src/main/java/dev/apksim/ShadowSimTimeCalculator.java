package dev.apksim;

import com.android.i18n.timezone.ZoneInfoData;
import com.ibm.icu.util.BasicTimeZone;
import com.ibm.icu.util.TimeZone;
import java.util.ArrayList;
import java.util.concurrent.ConcurrentHashMap;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;

/** android.text.format.Time uses Android's WallTime, but the device's mapped tzdata is absent. */
@Implements(className = "android.text.format.Time$TimeCalculator", isInAndroidSdk = false)
public class ShadowSimTimeCalculator {
  private static final ConcurrentHashMap<String, ZoneInfoData> zones = new ConcurrentHashMap<>();

  @Implementation
  protected static ZoneInfoData lookupZoneInfoData(String id) {
    String key = TimeZone.getCanonicalID(id) == null ? "GMT" : id;
    return zones.computeIfAbsent(key, ShadowSimTimeCalculator::build);
  }

  private record Offset(int seconds, boolean dst) {}

  private static ZoneInfoData build(String id) {
    BasicTimeZone zone = (BasicTimeZone) TimeZone.getTimeZone(id, TimeZone.TIMEZONE_ICU);
    // WallTime uses signed 32-bit epoch seconds. Include the offset already in force at the lower
    // bound, and ask getNextTransition for recurring DST rules beyond the last historical transition.
    var times = new ArrayList<Long>();
    var types = new ArrayList<Byte>();
    var offsets = new ArrayList<Offset>();
    long at = Integer.MIN_VALUE * 1000L;
    int[] parts = new int[2];
    while (true) {
      zone.getOffset(at, false, parts);
      Offset offset = new Offset((parts[0] + parts[1]) / 1000, parts[1] != 0);
      int index = offsets.indexOf(offset);
      if (index < 0) {
        index = offsets.size();
        offsets.add(offset);
      }
      times.add(at / 1000);
      types.add((byte) index);
      var next = zone.getNextTransition(at, false);
      if (next == null || next.getTime() > Integer.MAX_VALUE * 1000L) break;
      at = next.getTime();
    }
    long[] transitions = new long[times.size()];
    byte[] indices = new byte[types.size()];
    for (int i = 0; i < times.size(); i++) {
      transitions[i] = times.get(i);
      indices[i] = types.get(i);
    }
    int[] seconds = new int[offsets.size()];
    boolean[] dst = new boolean[offsets.size()];
    for (int i = 0; i < offsets.size(); i++) {
      seconds[i] = offsets.get(i).seconds();
      dst[i] = offsets.get(i).dst();
    }
    return ZoneInfoData.createInstance(id, transitions, indices, seconds, dst);
  }
}
