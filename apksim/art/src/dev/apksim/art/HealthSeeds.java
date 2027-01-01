package dev.apksim.art;

import static dev.apksim.art.HealthConnect.D;
import static java.nio.charset.StandardCharsets.UTF_8;

import dev.apksim.art.Vm.Obj;
import dev.apksim.net.BrowserJson;
import java.time.*;
import java.util.*;
import java.util.regex.Pattern;

/** Synthetic Health Connect data. All times in a batch share one reading of the guest clock. */
final class HealthSeeds {
  private static final String ORIGIN = "dev.apksim.health";
  private final Vm vm;
  private final ZoneId zone = ZoneId.systemDefault();
  private final Instant now;
  private final LocalDate today;
  private final List<Obj> records = new ArrayList<>();
  private record Sample(Instant time, long bpm) {}
  private record Stage(Instant start, Instant end, int type) {}

  private HealthSeeds(Vm vm) {
    this.vm = vm;
    now = Instant.ofEpochMilli(vm.currentTimeMillis());
    today = now.atZone(zone).toLocalDate();
  }

  static List<Obj> records(Vm vm, String input) {
    HealthSeeds seeds = new HealthSeeds(vm);
    String spec = input == null ? "" : input.trim();
    if (spec.equals("week")) seeds.week();
    else if (spec.startsWith("{") || spec.startsWith("[")) seeds.json(spec);
    else throw new IllegalArgumentException("expected week or inline JSON");
    return seeds.records;
  }

  private Obj metadata(String type, String client, String content) {
    String key = ORIGIN + ":" + type + ":" + (client == null ? "seed:" + content : "client:" + client);
    return Beans.make(vm, D + "Metadata;", "id", UUID.nameUUIDFromBytes(key.getBytes(UTF_8)).toString(),
        "dataOrigin", Beans.make(vm, D + "DataOrigin;", "packageName", ORIGIN), "device", vm.allocate(D + "Device;"),
        "lastModifiedTime", now, "clientRecordId", client, "clientRecordVersion", 0L, "recordingMethod", 0);
  }

  private Obj interval(String type, String client, Instant start, Instant end, String content) {
    if (!start.isBefore(end)) throw new IllegalArgumentException("end must follow start");
    Obj record = Beans.make(vm, D + type + "Record;", "startTime", start, "endTime", end,
        "startZoneOffset", zone.getRules().getOffset(start), "endZoneOffset", zone.getRules().getOffset(end),
        "metadata", metadata(type, client, start + "/" + end + "/" + content));
    records.add(record);
    return record;
  }

  private void weight(String client, Instant time, double grams) {
    records.add(Beans.make(vm, D + "WeightRecord;", "time", time, "zoneOffset", zone.getRules().getOffset(time),
        "weight", Beans.make(vm, D + "units/Mass;", "inGrams", Double.doubleToLongBits(grams)),
        "metadata", metadata("Weight", client, time + "/" + grams)));
  }

  private void steps(String client, Instant start, Instant end, long count) {
    Beans.set(interval("Steps", client, start, end, Long.toString(count)), "count", count);
  }

  private void heart(String client, Instant start, Instant end, List<Sample> samples) {
    List<Obj> values = new ArrayList<>();
    for (Sample sample : samples) {
      if (sample.time.isBefore(start) || sample.time.isAfter(end)) throw new IllegalArgumentException("sample outside interval");
      values.add(Beans.make(vm, D + "HeartRateRecord$HeartRateSample;", "beatsPerMinute", sample.bpm, "time", sample.time));
    }
    Beans.set(interval("HeartRate", client, start, end, samples.toString()), "samples", values);
  }

  private void sleep(String client, Instant start, Instant end, String title, List<Stage> stages) {
    List<Obj> values = new ArrayList<>();
    Instant last = start;
    for (Stage s : stages) {
      if (s.start.isBefore(last) || !s.start.isBefore(s.end) || s.end.isAfter(end))
        throw new IllegalArgumentException("overlapping or out-of-range sleep stage");
      values.add(Beans.make(vm, D + "SleepSessionRecord$Stage;", "startTime", s.start, "endTime", s.end, "type", s.type));
      last = s.end;
    }
    Obj record = interval("SleepSession", client, start, end, stages + "/" + title);
    Beans.set(record, "stages", values);
    Beans.set(record, "title", title);
  }

  private static Map<?, ?> object(Object value) {
    if (value instanceof Map<?, ?> map) return map;
    throw new IllegalArgumentException("expected a JSON object");
  }

  private static List<?> list(Object value) {
    if (value instanceof List<?> items) return items;
    throw new IllegalArgumentException("expected a JSON array");
  }

  private static String text(Map<?, ?> o, String key) {
    if (o.get(key) instanceof String s) return s;
    throw new IllegalArgumentException("expected a string for " + key);
  }

  private static long whole(Map<?, ?> o, String key) {
    if (o.get(key) instanceof Number n && n.doubleValue() >= 0 && n.doubleValue() < 0x1p63
        && n.doubleValue() == n.longValue()) return n.longValue();
    throw new IllegalArgumentException("expected a nonnegative integer for " + key);
  }

  private static final Pattern DAY = Pattern.compile("(today|yesterday|-([0-9]+)d)\\s+([0-9]{1,2}):([0-9]{2})");
  private static final Pattern RELATIVE = Pattern.compile("([+-][0-9]+(?:\\.[0-9]+)?)([dhms])");

  private Instant time(Map<?, ?> o, String key) {
    String s = text(o, key).trim();
    if (s.equals("now")) return now;
    var day = DAY.matcher(s);
    if (day.matches()) {
      long days = day.group(2) != null ? Long.parseLong(day.group(2)) : day.group(1).equals("today") ? 0 : 1;
      return today.minusDays(days).atTime(Integer.parseInt(day.group(3)), Integer.parseInt(day.group(4))).atZone(zone).toInstant();
    }
    var relative = RELATIVE.matcher(s);
    int at = 0;
    long ms = now.toEpochMilli();
    while (relative.region(at, s.length()).lookingAt()) {
      long unit = switch (relative.group(2)) {
        case "d" -> 86400000;
        case "h" -> 3600000;
        case "m" -> 60000;
        default -> 1000;
      };
      double delta = unit * Double.parseDouble(relative.group(1));
      if (Math.abs(delta) >= 0x1p63) throw new IllegalArgumentException("time outside supported range");
      ms = Math.addExact(ms, (long) delta);
      at = relative.end();
    }
    if (at > 0 && at == s.length()) return Instant.ofEpochMilli(ms);
    try { return Instant.parse(s); }
    catch (DateTimeException e) { return LocalDateTime.parse(s).atZone(zone).toInstant(); }
  }

  private static int stage(Map<?, ?> o) {
    if (o.get("stage") instanceof Number && whole(o, "stage") <= 7) return (int) whole(o, "stage");
    return switch (text(o, "stage").toLowerCase(Locale.ROOT).replace('_', '-')) {
      case "unknown" -> 0;
      case "awake" -> 1;
      case "sleeping" -> 2;
      case "out-of-bed", "awake-out-of-bed" -> 3;
      case "light", "sleeping-light" -> 4;
      case "deep", "sleeping-deep" -> 5;
      case "rem", "sleeping-rem" -> 6;
      case "in-bed", "awake-in-bed" -> 7;
      default -> throw new IllegalArgumentException("unknown sleep stage");
    };
  }

  private static void checkOrigin(Map<?, ?> o) {
    if (o.containsKey("origin") && !ORIGIN.equals(o.get("origin")))
      throw new IllegalArgumentException("seed origin must be " + ORIGIN);
  }

  private void json(String spec) {
    // Use the public adapter to the HAR parser. Never interpret a control argument as a host path.
    Map<?, ?> root = BrowserJson.parseObject(spec.startsWith("[") ? "{\"records\":" + spec + "}" : spec);
    checkOrigin(root);
    List<?> items = root.containsKey("records") ? list(root.get("records")) : List.of(root);
    for (int i = 0; i < items.size(); i++) {
      try { record(object(items.get(i))); }
      catch (IllegalArgumentException | ArithmeticException | DateTimeException e) {
        throw new IllegalArgumentException("record " + (i + 1) + ": " + e.getMessage(), e);
      }
    }
  }

  private void record(Map<?, ?> o) {
    checkOrigin(o);
    String client = o.containsKey("clientId") ? text(o, "clientId") : null;
    switch (text(o, "type").toLowerCase(Locale.ROOT)) {
      case "steps" -> steps(client, time(o, "start"), time(o, "end"), whole(o, "count"));
      case "weight" -> {
        if (!(o.get("kg") instanceof Number kg) || !Double.isFinite(kg.doubleValue() * 1000) || kg.doubleValue() < 0)
          throw new IllegalArgumentException("invalid kg");
        weight(client, time(o, "time"), kg.doubleValue() * 1000);
      }
      case "heart-rate" -> {
        Instant start = time(o, "start");
        List<Sample> samples = new ArrayList<>();
        if (o.containsKey("samples")) {
          for (Object item : list(o.get("samples"))) {
            Map<?, ?> sample = object(item);
            samples.add(new Sample(time(sample, "time"), whole(sample, "bpm")));
          }
        } else samples.add(new Sample(start, whole(o, "bpm")));
        if (samples.isEmpty()) throw new IllegalArgumentException("missing heart-rate samples");
        samples.sort(Comparator.comparing(Sample::time));
        Instant end = o.containsKey("end") ? time(o, "end") : samples.get(samples.size() - 1).time.plusSeconds(1);
        heart(client, start, end, samples);
      }
      case "sleep", "sleep-session" -> {
        List<Stage> stages = new ArrayList<>();
        if (o.containsKey("stages")) {
          for (Object item : list(o.get("stages"))) {
            Map<?, ?> s = object(item);
            stages.add(new Stage(time(s, "start"), time(s, "end"), stage(s)));
          }
        }
        stages.sort(Comparator.comparing(Stage::start));
        sleep(client, time(o, "start"), time(o, "end"), o.containsKey("title") ? text(o, "title") : null, stages);
      }
      default -> throw new IllegalArgumentException("unsupported health record type");
    }
  }

  // Match the independent per-day random streams in dev.apksim.health.Seeds. Keep a day stable as
  // time advances and draw the omitted resting-heart-rate value before drawing the morning weight.
  private void week() {
    for (int back = 6; back >= 0; back--) {
      LocalDate day = today.minusDays(back);
      long seed = day.toEpochDay() * 31;
      Random night = new Random(seed + 1), morning = new Random(seed + 2);
      Instant bed = day.minusDays(1).atTime(22, 40).plusMinutes(night.nextInt(50)).atZone(zone).toInstant();
      Instant wake = day.atTime(6, 30).plusMinutes(night.nextInt(60)).atZone(zone).toInstant();
      if (!wake.isAfter(now)) {
        int[] cycle = {4, 5, 4, 6}; // light, deep, light, REM
        int[] minutes = {25, 30, 20, 15};
        List<Stage> stages = new ArrayList<>();
        Instant at = bed;
        for (int i = 0; at.isBefore(wake); i++) {
          Instant next = at.plusSeconds(60L * ((i == 9 ? 5 : minutes[i % 4]) + night.nextInt(10)));
          if (next.isAfter(wake)) next = wake;
          stages.add(new Stage(at, next, i == 9 ? 1 : cycle[i % 4]));
          at = next;
        }
        sleep(null, bed, wake, "Night", stages);
      }
      Instant weighing = day.atTime(7, 5).atZone(zone).toInstant();
      morning.nextInt(7);
      if (!weighing.isAfter(now)) weight(null, weighing, 72000 + morning.nextInt(900));

      Random walking = new Random(seed + 3), pulse = new Random(seed + 4);
      int bpm = 58;
      for (int hour = 0; hour < 24; hour++) {
        Instant from = day.atTime(hour, 0).atZone(zone).toInstant(), to = from.plusSeconds(3600);
        if (from.isAfter(now)) break;
        boolean awake = hour >= 7 && hour <= 22, running = hour == 18 && Math.floorMod(day.toEpochDay(), 3) == 0;
        int usual = switch (hour) {
          case 7, 8 -> 1400;
          case 12, 13 -> 1100;
          case 17, 19 -> 1300;
          case 9, 10, 11, 14, 15, 16 -> 450;
          default -> 250;
        };
        long count = running ? 6200 + walking.nextInt(800) : (long) (usual * (0.6 + walking.nextDouble() * 0.8));
        if (awake && !to.isAfter(now)) steps(null, from, to, count);
        List<Sample> samples = new ArrayList<>();
        for (int minute = 0; minute < 60; minute += awake ? 5 : 10) {
          Instant at = from.plusSeconds(minute * 60L);
          if (at.isAfter(now)) break;
          int target = running && minute < 45 ? 150 : awake ? 74 : 54;
          bpm += Math.max(-12, Math.min(12, target - bpm)) + pulse.nextInt(7) - 3;
          bpm = Math.max(45, Math.min(185, bpm));
          samples.add(new Sample(at, bpm));
        }
        if (!samples.isEmpty()) heart(null, from, samples.get(samples.size() - 1).time.plusSeconds(1), samples);
      }
    }
  }
}
