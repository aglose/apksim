package dev.apksim.art;

import static dev.apksim.art.HealthConnect.D;
import static dev.apksim.art.HealthConnect.H;
import static dev.apksim.art.HealthConnect.get;

import dev.apksim.art.HealthConnect.Metric;
import dev.apksim.art.Vm.Obj;
import java.time.DateTimeException;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.Period;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Collection;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

/** Health Connect's half-open aggregate windows. Read each record once, sharing the sample
 * statistics between metrics of the same type. No observations means no value, even for sums. */
final class HealthAggregates {
  private static final int MAX_GROUPS = 5000;
  private record Answer(Object value, Set<Obj> origins, ZoneOffset zone) {}
  private record Response(Object start, Object end, Map<Metric, Answer> answers) {}

  static Object response(Vm vm, Obj self, String method, Object[] args) {
    if (!(self.data instanceof Response r)) return Platform.MISSING;
    if (method.equals("getStartTime()Ljava/time/Instant;") || method.equals("getStartTime()Ljava/time/LocalDateTime;")) return r.start;
    if (method.equals("getEndTime()Ljava/time/Instant;") || method.equals("getEndTime()Ljava/time/LocalDateTime;")) return r.end;
    if (args.length != 1 || !(args[0] instanceof Obj type) || !(type.data instanceof Metric metric)) return Platform.MISSING;
    Answer answer = r.answers.get(metric);
    return switch (method) {
      case "get(" + D + "AggregationType;)Ljava/lang/Object;" -> answer == null ? null : answer.value;
      case "getDataOrigins(" + D + "AggregationType;)Ljava/util/Set;" -> answer == null ? Set.of() : answer.origins;
      case "getZoneOffset(" + D + "AggregationType;)Ljava/time/ZoneOffset;" -> answer == null ? null : answer.zone;
      default -> Platform.MISSING;
    };
  }

  private static final class Totals {
    final Map<String, Obj> origins = new LinkedHashMap<>();
    ZoneOffset zone;
    long count;
    double sum, min = Double.POSITIVE_INFINITY, max = Double.NEGATIVE_INFINITY;

    void add(double value, Obj origin, ZoneOffset offset) {
      if (zone == null) zone = offset;
      origins.putIfAbsent((String) get(origin, "packageName"), origin);
      count++;
      sum += value;
      min = Math.min(min, value);
      max = Math.max(max, value);
    }

    Answer answer(Vm vm, Metric metric) {
      Object value = switch (metric.name()) {
        case "HEART_MEASUREMENTS_COUNT" -> count;
        case "BPM_AVG" -> Math.round(sum / count);
        case "BPM_MAX" -> Math.round(max);
        case "BPM_MIN" -> Math.round(min);
        case "STEPS_COUNT_TOTAL", "SLEEP_DURATION_TOTAL", "EXERCISE_DURATION_TOTAL" -> Math.round(sum);
        case "WEIGHT_AVG", "WEIGHT_MIN", "WEIGHT_MAX" -> {
          double grams = switch (metric.name()) {
            case "WEIGHT_MIN" -> min;
            case "WEIGHT_MAX" -> max;
            default -> sum / count;
          };
          yield Beans.make(vm, D + "units/Mass;", "inGrams", Double.doubleToRawLongBits(grams));
        }
        default -> null;
      };
      return value == null ? null : new Answer(Interpreter.boxed(value), Set.copyOf(origins.values()), zone);
    }
  }

  private record Window(long start, long end, Map<String, Totals> values) {
    void add(String descriptor, double value, Obj origin, ZoneOffset offset) {
      values.computeIfAbsent(descriptor, key -> new Totals()).add(value, origin, offset);
    }

    Obj result(Vm vm, Set<Metric> metrics, Object group, boolean local) {
      Map<Metric, Answer> answers = new HashMap<>();
      ZoneOffset offset = null;
      for (Metric metric : metrics) {
        Totals totals = values.get(metric.descriptor());
        if (totals == null) continue;
        Answer answer = totals.answer(vm, metric);
        if (answer == null) continue;
        answers.put(metric, answer);
        if (offset == null) offset = answer.zone;
      }
      Object from = null, to = null;
      String type = H + "AggregateRecordsResponse;";
      if (group instanceof Period) {
        type = H + "AggregateRecordsGroupedByPeriodResponse;";
        from = localTime(start);
        to = localTime(end);
      } else if (group instanceof Duration) {
        type = H + "AggregateRecordsGroupedByDurationResponse;";
        long shift = local ? shift(offset) : 0;
        from = Instant.ofEpochMilli(start - shift);
        to = Instant.ofEpochMilli(end - shift);
      }
      Obj response = vm.allocate(type);
      response.data = new Response(from, to, answers);
      return response;
    }
  }

  // A local window uses epoch milliseconds on a wall clock. Each item moves by its own offset.
  private static long shift(ZoneOffset offset) { return offset == null ? 0 : offset.getTotalSeconds() * 1000L; }
  private static LocalDateTime localTime(long millis) { return LocalDateTime.ofInstant(Instant.ofEpochMilli(millis), ZoneOffset.UTC); }
  private static long millis(Object time) {
    return (time instanceof LocalDateTime t ? t.toInstant(ZoneOffset.UTC) : (Instant) time).toEpochMilli();
  }

  private static List<Window> windows(Vm vm, Obj filter, Object group, boolean local) {
    if (group instanceof Period p && (!local || p.isZero() || p.isNegative()))
      throw new IllegalArgumentException("A positive period requires a local time filter");
    if (group instanceof Duration d && d.toMillis() < 1)
      throw new IllegalArgumentException("Duration should be at least 1 millisecond");
    Object from = get(filter, "startTime"), to = get(filter, "endTime");
    long start = from != null ? millis(from) : local ? shift(ZoneOffset.MIN) : 0;
    long end = to != null ? millis(to) : vm.currentTimeMillis() + 86_400_000L + (local ? shift(ZoneOffset.MAX) : 0);
    if (start >= end) throw new IllegalArgumentException("Invalid time range");
    List<Window> windows = new ArrayList<>();
    while (start < end) {
      if (windows.size() == MAX_GROUPS)
        throw new IllegalArgumentException("Number of " + (group instanceof Period ? "groups" : "buckets") + " must not exceed " + MAX_GROUPS);
      long next = end;
      if (group instanceof Period p) next = Math.min(end, millis(localTime(start).plus(p)));
      if (group instanceof Duration d) next = Math.min(end, Math.addExact(start, d.toMillis()));
      windows.add(new Window(start, next, new HashMap<>()));
      start = next;
    }
    return windows;
  }

  /** First window ending after t. A sample on a boundary belongs to the following window. */
  private static int first(List<Window> windows, long t) {
    int lo = 0, hi = windows.size();
    while (lo < hi) {
      int mid = (lo + hi) >>> 1;
      if (windows.get(mid).end <= t) lo = mid + 1;
      else hi = mid;
    }
    return lo;
  }

  private static void point(List<Window> windows, String type, long time, double value, Obj origin, ZoneOffset zone) {
    int i = first(windows, time);
    if (i < windows.size() && windows.get(i).start <= time) windows.get(i).add(type, value, origin, zone);
  }

  private static Collection<?> items(Obj obj, String name) {
    Object value = get(obj, name);
    return value instanceof Collection<?> c ? c : List.of();
  }

  private static void collect(List<Window> windows, Obj record, Obj origin, boolean local) {
    boolean weight = record.type.equals(D + "WeightRecord;");
    ZoneOffset zone = (ZoneOffset) get(record, weight ? "zoneOffset" : "startZoneOffset");
    long offset = local ? shift(zone) : 0;
    if (weight) {
      long bits = (long) get((Obj) get(record, "weight"), "inGrams");
      point(windows, record.type, millis(get(record, "time")) + offset, Double.longBitsToDouble(bits), origin, zone);
      return;
    }
    if (record.type.equals(D + "HeartRateRecord;")) {
      for (Object value : items(record, "samples")) {
        Obj sample = (Obj) value;
        point(windows, record.type, millis(get(sample, "time")) + offset, (long) get(sample, "beatsPerMinute"), origin, zone);
      }
      return;
    }
    boolean steps = record.type.equals(D + "StepsRecord;"), sleep = record.type.equals(D + "SleepSessionRecord;");
    if (!steps && !sleep && !record.type.equals(D + "ExerciseSessionRecord;")) return;
    long start = millis(get(record, "startTime")) + offset;
    long end = millis(get(record, "endTime")) + (local ? shift((ZoneOffset) get(record, "endZoneOffset")) : 0);
    if (steps && start == end) {
      point(windows, record.type, start, (long) get(record, "count"), origin, zone);
      return;
    }
    Collection<?> parts = steps ? List.of() : items(record, sleep ? "stages" : "segments");
    for (int i = first(windows, start); i < windows.size(); i++) {
      Window window = windows.get(i);
      long lo = Math.max(start, window.start), hi = Math.min(end, window.end);
      if (lo >= hi) break;
      double value = hi - lo;
      if (steps) {
        value *= (long) get(record, "count") / (double) (end - start);
      } else {
        for (Object item : parts) {
          Obj part = (Obj) item;
          int type = (int) get(part, sleep ? "type" : "segmentType");
          // Awake, out of bed or awake in bed, and exercise rest or pause.
          if (sleep ? type == 1 || type == 3 || type == 7 : type == 66 || type == 67) {
            long a = millis(get(part, "startTime")) + offset, b = millis(get(part, "endTime")) + offset;
            value -= Math.max(0, Math.min(hi, b) - Math.max(lo, a));
          }
        }
      }
      window.add(record.type, Math.max(0, value), origin, zone);
    }
  }

  static Object aggregate(Vm vm, List<Obj> records, Obj request, Object group) {
    Set<Metric> metrics = new LinkedHashSet<>();
    Set<String> types = new HashSet<>(), origins = new HashSet<>();
    for (Object type : items(request, "aggregationTypes")) {
      Metric metric = (Metric) ((Obj) type).data;
      if (types.add(metric.descriptor())) HealthConnect.check(vm, metric.descriptor(), false);
      metrics.add(metric);
    }
    for (Object origin : items(request, "dataOriginsFilters")) origins.add((String) get((Obj) origin, "packageName"));
    Obj filter = (Obj) get(request, "timeRangeFilter");
    boolean local = filter.type.equals(H + "LocalTimeRangeFilter;");
    try {
      List<Window> windows = windows(vm, filter, group, local);
      for (Obj record : records) {
        if (!types.contains(record.type)) continue;
        Obj origin = (Obj) get((Obj) get(record, "metadata"), "dataOrigin");
        if (!origins.isEmpty() && !origins.contains(get(origin, "packageName"))) continue;
        collect(windows, record, origin, local);
      }
      if (group == null) return windows.get(0).result(vm, metrics, null, local);
      List<Obj> results = new ArrayList<>(windows.size());
      for (Window window : windows) results.add(window.result(vm, metrics, group, local));
      return results;
    } catch (ArithmeticException | DateTimeException ex) {
      throw new IllegalArgumentException("Invalid aggregate time range", ex);
    }
  }
}
