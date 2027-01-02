package dev.apksim.art;

import dev.apksim.ZoneData;
import java.io.ByteArrayOutputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.time.Instant;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.time.zone.ZoneRules;
import java.time.zone.ZoneRulesProvider;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.SortedSet;
import java.util.TreeMap;
import java.util.TreeSet;

/** Windows has no /usr/share/zoneinfo. Expand the JDK's rules for 1800 through 2100 UTC.
 * Outside that range readers can only use the first or last type, not extrapolate DST. */
final class JdkZones {
  private static final long START = Instant.parse("1800-01-01T00:00:00Z").getEpochSecond();
  private static final long END = Instant.parse("2101-01-01T00:00:00Z").getEpochSecond();

  static byte[] bytes() throws IOException {
    var files = new TreeMap<String, byte[]>();
    var made = new HashMap<ZoneRules, byte[]>();
    // Reuse the same instants for every zone instead of allocating millions on the first read.
    var probes = new ArrayList<Instant>();
    for (long t = START; t < END - 1; t += 5 * 86400) probes.add(Instant.ofEpochSecond(t));
    probes.add(Instant.ofEpochSecond(END - 1));
    for (String id : ZoneId.getAvailableZoneIds()) {
      if (id.length() >= 40) continue;
      ZoneRules rules = ZoneId.of(id).getRules();
      byte[] file = made.get(rules);
      if (file == null) made.put(rules, file = tzif(rules, probes));
      files.put(id, file); // Keep the aliases too.
    }
    return ZoneData.pack(ZoneRulesProvider.getVersions("UTC").lastKey(), files);
  }

  private static byte[] tzif(ZoneRules rules, List<Instant> probes) throws IOException {
    var times = new TreeSet<Long>();
    for (var t = rules.nextTransition(Instant.ofEpochSecond(START)); t != null && t.toEpochSecond() < END;
         t = rules.nextTransition(t.getInstant())) times.add(t.toEpochSecond());
    if (!rules.isFixedOffset()) standardChanges(rules, times, probes);

    var bytes = new ByteArrayOutputStream();
    var out = new DataOutputStream(bytes);
    // Foundation reads only the 32-bit block. Its initial type must already reflect earlier changes.
    block(out, rules, times.subSet((long) Integer.MIN_VALUE, (long) Integer.MAX_VALUE + 1), false);
    block(out, rules, times, true);
    out.writeBytes("\n\n"); // No POSIX rule beyond the explicit transitions.
    return bytes.toByteArray();
  }

  // nextTransition reports wall clock changes only. E.g. in Lisbon in September 1992 DST ended
  // without the clock moving. Probe less than a week apart (Cambridge Bay changed twice in
  // seven days in 2000). Two standard changes within five days could escape this check.
  private static void standardChanges(ZoneRules rules, SortedSet<Long> times, List<Instant> probes) {
    ZoneOffset before = rules.getStandardOffset(probes.get(0));
    for (int i = 1; i < probes.size(); i++) {
      ZoneOffset after = rules.getStandardOffset(probes.get(i));
      if (!before.equals(after)) {
        long lo = probes.get(i - 1).getEpochSecond(), hi = probes.get(i).getEpochSecond();
        while (hi - lo > 1) {
          long mid = lo + (hi - lo) / 2;
          if (rules.getStandardOffset(Instant.ofEpochSecond(mid)).equals(before)) lo = mid;
          else hi = mid;
        }
        times.add(hi);
        before = after;
      }
    }
  }

  private record Type(ZoneOffset offset, boolean dst) {
    static Type at(ZoneRules rules, long time) {
      Instant at = Instant.ofEpochSecond(time);
      return new Type(rules.getOffset(at), rules.isDaylightSavings(at));
    }

    // ZoneRules has no historical abbreviations. Use numeric designations, as zic does for many zones.
    String name() { return offset.equals(ZoneOffset.UTC) ? "UTC" : offset.getId().replace(":", ""); }
  }

  private static void block(DataOutputStream out, ZoneRules rules, SortedSet<Long> times, boolean wide) throws IOException {
    var types = new LinkedHashMap<Type, Integer>();
    types.put(Type.at(rules, wide ? START : Integer.MIN_VALUE), 0);
    var indices = new ByteArrayOutputStream();
    for (long time : times) {
      Type type = Type.at(rules, time);
      types.putIfAbsent(type, types.size());
      indices.write(types.get(type));
    }
    int chars = 0;
    for (Type type : types.keySet()) chars += type.name().length() + 1;
    if (types.size() > 256 || chars > 256) throw new IOException("TZif type table too large");
    out.writeBytes("TZif2");
    out.write(new byte[15 + 12]); // Reserved bytes, then zero UT, standard and leap counts.
    out.writeInt(times.size());
    out.writeInt(types.size());
    out.writeInt(chars);
    for (long time : times) {
      if (wide) out.writeLong(time);
      else out.writeInt((int) time);
    }
    indices.writeTo(out);
    StringBuilder names = new StringBuilder();
    for (Type type : types.keySet()) {
      out.writeInt(type.offset.getTotalSeconds());
      out.writeBoolean(type.dst);
      out.writeByte(names.length());
      names.append(type.name()).append('\0');
    }
    out.writeBytes(names.toString());
  }
}
