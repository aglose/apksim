package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.*;

/** Health Connect for one guest. The manager, its record ids and change tokens die with the process. */
final class HealthConnect {
  static final String H = "Landroid/health/connect/", D = H + "datatypes/";
  private static final String MANAGER = H + "HealthConnectManager;", LOG = H + "changelog/";
  private static final String EXCEPTION = H + "HealthConnectException;";
  record Metric(String descriptor, String name) implements Vm.Data {}
  private record Change(Obj record, Instant deleted) {}
  private record Token(long position, Set<String> types, Set<String> origins) {}
  private final Map<String, Obj> records = new LinkedHashMap<>();
  private final List<Change> changes = new ArrayList<>();
  private final Map<String, Token> tokens = new LinkedHashMap<>();
  private long discarded;

  static HealthConnect of(Vm vm) { return vm.state(HealthConnect.class, ignored -> new HealthConnect()); }
  private static String origin(Obj o) { return (String) get((Obj) get(meta(o), "dataOrigin"), "packageName"); }
  private static boolean owned(Vm vm, Obj o) { return vm.framework.context.pkg.equals(origin(o)) && !simulated(o); }
  private enum Source { LAUNCH, SHELL }
  private static boolean simulated(Obj o) { return o.data instanceof Source; }

  int add(Vm vm, String spec) { return add(vm, spec, Source.LAUNCH); }

  private synchronized int add(Vm vm, String spec, Source source) {
    List<Obj> batch = HealthSeeds.records(vm, spec);
    for (Obj o : batch) {
      Obj old = records.get(id(o));
      if (id(o) == null || old != null && !simulated(old)) throw new IllegalArgumentException("Invalid seed id");
    }
    for (Obj o : batch) {
      o.data = source;
      records.put(id(o), o);
      log(new Change(o, null));
    }
    return batch.size();
  }

  private static final Map<String, String> TYPES = Map.of(
      "body-fat", D + "BodyFatRecord;", "exercise-session", D + "ExerciseSessionRecord;",
      "heart-rate", D + "HeartRateRecord;", "sleep-session", D + "SleepSessionRecord;",
      "steps", D + "StepsRecord;", "weight", D + "WeightRecord;");

  synchronized String command(Vm vm, String arg) {
    String[] words = arg.strip().split("\\s+", 2);
    String name = words.length < 2 ? "" : words[1];
    if (words[0].isEmpty() || arg.equals("status")) return records.size() + " records";
    if (arg.equals("types")) return String.join(" ", new TreeSet<>(TYPES.keySet()));
    if (words[0].equals("add")) {
      try { return "ok (" + add(vm, name, Source.SHELL) + " records)"; }
      catch (IllegalArgumentException ex) { return "error: " + ex.getMessage(); }
    }
    String descriptor = TYPES.get(name);
    if (descriptor == null && !arg.equals("clear")) return "error: expected health add week|JSON, clear [TYPE], list TYPE or types";
    List<Obj> selected = records.values().stream().filter(o -> descriptor == null || o.type.equals(descriptor))
        .sorted(Comparator.comparing(HealthConnect::start).thenComparing(HealthConnect::id)).toList();
    if (words[0].equals("clear")) {
      Instant time = Instant.ofEpochMilli(vm.currentTimeMillis());
      for (Obj o : selected) log(new Change(records.remove(id(o)), time));
      return "ok (" + selected.size() + " removed)";
    }
    if (!words[0].equals("list")) return "error: unknown health command";
    StringBuilder out = new StringBuilder().append(selected.size()).append(" records");
    for (Obj o : selected) out.append("; ").append(start(o)).append(" ").append(id(o)).append(o.data == Source.LAUNCH ? " seed" : "");
    return out.toString();
  }

  static Object get(Obj o, String key) { return o == null || o.fields == null ? null : o.fields.get(key); }
  private static long number(Obj o, String key, long fallback) {
    return get(o, key) instanceof Number n ? n.longValue() : fallback;
  }
  private static List<?> list(Obj o, String key) { return get(o, key) instanceof List<?> l ? l : List.of(); }
  private static Obj meta(Obj o) { return (Obj) get(o, "metadata"); }
  private static String id(Obj o) { return (String) get(meta(o), "id"); }
  private static String client(Obj o) { return (String) get(meta(o), "clientRecordId"); }
  private static Instant start(Obj o) { return (Instant) get(o, get(o, "time") == null ? "startTime" : "time"); }
  private static String type(Object c) { return ((Vm.Type) c).descriptor(); }

  static Obj metric(Vm vm, String owner, String name) {
    Obj value = vm.allocate(D + "AggregationType;");
    value.data = new Metric(owner, name);
    return value;
  }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    if (owner.equals(MANAGER) && method.endsWith("Ljava/util/concurrent/Executor;Landroid/os/OutcomeReceiver;)V")) {
      for (Object arg : a) if (arg == null) throw new Vm.Thrown(new NullPointerException());
      HealthConnect store = of(vm);
      Object executor = a[a.length - 2], receiver = a[a.length - 1];
      // Copy the caller's collection before entering the store. Iteration may run guest code.
      Object input = method.contains("(Ljava/util/List;") ? Beans.list(vm, a[0]) : a[0];
      Object result;
      try {
        synchronized (store) {
          result = store.request(vm, method.substring(0, method.indexOf('(')), input, a.length == 4 ? a[1] : null);
        }
      } catch (IllegalArgumentException | SecurityException | UnsupportedOperationException e) {
        int code = e instanceof SecurityException ? 5 : e instanceof IllegalArgumentException ? 3 : 9;
        Obj error = Beans.make(vm, EXCEPTION, "errorCode", code);
        Errors.call(vm, EXCEPTION, "<init>(Ljava/lang/String;)V", error, new Object[]{e.getMessage()});
        Tasks.execute(vm, executor, () -> vm.call(receiver, "onError", "(Ljava/lang/Throwable;)V", error));
        return null;
      }
      Tasks.execute(vm, executor, () -> vm.call(receiver, "onResult", "(Ljava/lang/Object;)V", result));
      return null;
    }
    if (owner.equals(EXCEPTION) && method.equals("getErrorCode()I")) return get(self, "errorCode");
    if (self != null && owner.startsWith(H + "AggregateRecords") && owner.endsWith("Response;"))
      return HealthAggregates.response(vm, self, method, a);
    if (owner.equals(D + "units/Mass;") && method.equals("fromGrams(D)" + owner))
      return Beans.make(vm, owner, "inGrams", a[0]);
    if (owner.equals(D + "units/Percentage;") && method.equals("fromValue(D)" + owner))
      return Beans.make(vm, owner, "value", a[0]);
    if (owner.equals(H + "RecordIdFilter;") && (method.startsWith("fromId(") || method.startsWith("fromClientRecordId(")))
      return Beans.make(vm, owner, "recordType", a[0], method.startsWith("fromId(") ? "id" : "clientRecordId", a[1]);
    if (owner.equals(H + "ReadRecordsRequestUsingIds;") && method.equals("getRecordIdFilters()Ljava/util/List;")) {
      List<Obj> filters = new ArrayList<>();
      for (String key : List.of("id", "clientRecordId")) {
        for (Object id : list(self, key + "s"))
          filters.add(Beans.make(vm, H + "RecordIdFilter;", "recordType", get(self, "recordType"), key, id));
      }
      return filters;
    }
    if (owner.equals(D + "HeartRateRecord$Builder;") && method.startsWith("<init>(") && a.length == 4) {
      a = a.clone();
      a[3] = Beans.list(vm, a[3]);
      return Beans.call(vm, owner, method, self, a);
    }
    if (self != null && method.startsWith("get") && method.endsWith("()Ljava/util/Set;") && Beans.handles(owner)) {
      Object value = Beans.call(vm, owner, method, self, a);
      if (value instanceof List<?> values) return new LinkedHashSet<>(values);
    }
    if (method.equals("isBounded()Z")) return get(self, "startTime") != null && get(self, "endTime") != null ? 1 : 0;
    // DEX may name the base Record, IntervalRecord or ReadRecordsRequest as the method owner.
    if (self != null && !owner.equals(self.type) && Beans.handles(self.type) && method.startsWith("get"))
      return Beans.call(vm, self.type, method, self, a);
    return Platform.MISSING;
  }

  private static String permission(String descriptor, boolean write) {
    String group = switch (descriptor) {
      case D + "StepsRecord;" -> "STEPS";
      case D + "HeartRateRecord;" -> "HEART_RATE";
      case D + "SleepSessionRecord;" -> "SLEEP";
      case D + "ExerciseSessionRecord;" -> "EXERCISE";
      case D + "WeightRecord;" -> "WEIGHT";
      case D + "BodyFatRecord;" -> "BODY_FAT";
      case D + "BasalMetabolicRateRecord;" -> "BASAL_METABOLIC_RATE";
      default -> throw new UnsupportedOperationException("Unsupported health record " + descriptor);
    };
    return "android.permission.health." + (write ? "WRITE_" : "READ_") + group;
  }

  static void check(Vm vm, String descriptor, boolean write) {
    String name = permission(descriptor, write);
    if (vm.framework.context.permission(name) != 0) throw new SecurityException("Missing " + name);
  }

  private Object request(Vm vm, String name, Object input, Object group) {
    return switch (name) {
      case "insertRecords", "updateRecords" -> write(vm, (List<?>) input, name.equals("updateRecords"));
      case "readRecords" -> read(vm, (Obj) input);
      case "deleteRecords" -> { delete(vm, input, (Obj) group); yield null; }
      case "getChangeLogToken" -> {
        Set<String> types = new HashSet<>();
        for (Object c : list((Obj) input, "recordTypes")) {
          check(vm, type(c), false);
          types.add(type(c));
        }
        if (types.isEmpty()) throw new IllegalArgumentException("Missing record types");
        Token t = new Token(discarded + changes.size(), types, origins((Obj) input, "dataOriginFilters"));
        yield Beans.make(vm, LOG + "ChangeLogTokenResponse;", "token", token(t));
      }
      case "getChangeLogs" -> changes(vm, (Obj) input);
      case "aggregate", "aggregateGroupByPeriod", "aggregateGroupByDuration" ->
          HealthAggregates.aggregate(vm, List.copyOf(records.values()), (Obj) input, group);
      default -> throw new UnsupportedOperationException(name);
    };
  }

  private static Set<String> origins(Obj request, String key) {
    Set<String> values = new HashSet<>();
    for (Object o : list(request, key)) values.add((String) get((Obj) o, "packageName"));
    return values;
  }

  private static boolean inRange(Obj record, Obj filter) {
    if (filter == null) return true;
    Instant t = start(record);
    Object from = get(filter, "startTime"), until = get(filter, "endTime");
    if (filter.type.equals(H + "LocalTimeRangeFilter;")) {
      Object offset = get(record, get(record, "time") == null ? "startZoneOffset" : "zoneOffset");
      LocalDateTime local = LocalDateTime.ofInstant(t, offset instanceof ZoneOffset z ? z : ZoneOffset.UTC);
      return (from == null || !local.isBefore((LocalDateTime) from)) && (until == null || local.isBefore((LocalDateTime) until));
    }
    return (from == null || !t.isBefore((Instant) from)) && (until == null || t.isBefore((Instant) until));
  }

  private Obj read(Vm vm, Obj request) {
    String type = type(get(request, "recordType")), pkg = vm.framework.context.pkg;
    Set<String> origins = origins(request, "dataOrigins");
    boolean ids = request.type.equals(H + "ReadRecordsRequestUsingIds;");
    // A write grant alone permits only the caller's ids or an explicit, own-origin filter.
    boolean all = vm.framework.context.permission(permission(type, false)) == 0;
    if (!all) {
      check(vm, type, true);
      if (!ids && !origins.equals(Set.of(pkg))) throw new SecurityException("Missing read permission for other origins");
    }
    List<Obj> found = new ArrayList<>();
    for (Obj o : records.values()) {
      if ((!all && !owned(vm, o)) || (!origins.isEmpty() && !origins.contains(origin(o)))) continue;
      if (!type.equals(o.type) || !inRange(o, (Obj) get(request, "timeRangeFilter"))) continue;
      // Client ids live in the caller's namespace, even with a read grant for all origins.
      if (ids && !list(request, "ids").contains(id(o))
          && (!owned(vm, o) || client(o) == null || !list(request, "clientRecordIds").contains(client(o)))) continue;
      found.add(o);
    }
    if (ids) return Beans.make(vm, H + "ReadRecordsResponse;", "records", found, "nextPageToken", -1L);
    long page = number(request, "pageToken", -1), size = number(request, "pageSize", 1000);
    boolean ascending = page == -1 ? number(request, "ascending", 1) != 0 : (page & 1) == 0;
    long offset = page == -1 ? 0 : page >>> 1;
    if (offset > found.size() || size < 1 || size > 5000) throw new IllegalArgumentException("Invalid page");
    found.sort(ascending ? Comparator.comparing(HealthConnect::start) : Comparator.comparing(HealthConnect::start).reversed());
    int end = (int) Math.min(found.size(), offset + size);
    return Beans.make(vm, H + "ReadRecordsResponse;", "records", new ArrayList<>(found.subList((int) offset, end)),
        "nextPageToken", end == found.size() ? -1L : end * 2L + (ascending ? 0 : 1));
  }

  private Object write(Vm vm, List<?> batch, boolean update) {
    Map<String, Obj> next = new LinkedHashMap<>(records);
    List<Obj> result = new ArrayList<>(), changed = new ArrayList<>();
    Instant now = Instant.ofEpochMilli(vm.currentTimeMillis());
    for (Object value : batch) {
      if (!(value instanceof Obj source) || meta(source) == null || start(source) == null)
        throw new IllegalArgumentException("Invalid record");
      check(vm, source.type, true);
      String key = update ? id(source) : null;
      if (client(source) != null && !client(source).isEmpty()) {
        for (Obj old : next.values()) if (owned(vm, old) && old.type.equals(source.type) && client(source).equals(client(old))) {
          if (update && key != null && !key.isEmpty() && !key.equals(id(old))) throw new IllegalArgumentException("Conflicting record ids");
          key = id(old);
          break;
        }
      }
      Obj old = next.get(key);
      if (update && (old == null || !owned(vm, old) || !source.type.equals(old.type))) throw new IllegalArgumentException("Unknown record id");
      if (!update && old != null && number(meta(old), "clientRecordVersion", 0) > number(meta(source), "clientRecordVersion", 0)) {
        result.add(old);
        continue;
      }
      if (key == null) key = UUID.randomUUID().toString();
      Obj record = Beans.copy(vm, source, source.type), metadata = Beans.copy(vm, meta(source), D + "Metadata;");
      record.data = null; // Re-inserting a seed creates an app-owned record.
      Beans.set(metadata, "id", key);
      Beans.set(metadata, "lastModifiedTime", now);
      Beans.set(metadata, "dataOrigin", Beans.make(vm, D + "DataOrigin;", "packageName", vm.framework.context.pkg));
      if (get(metadata, "device") == null) Beans.set(metadata, "device", vm.allocate(D + "Device;"));
      Beans.set(record, "metadata", metadata);
      result.add(record);
      changed.add(record);
      next.put(key, record);
    }
    records.clear();
    records.putAll(next);
    for (Obj o : changed) log(new Change(o, null));
    return update ? null : Beans.make(vm, H + "InsertRecordsResponse;", "records", result);
  }

  private void delete(Vm vm, Object input, Obj range) {
    Set<String> remove = new HashSet<>();
    if (input instanceof List<?> filters) {
      for (Object value : filters) {
        Obj filter = (Obj) value;
        String type = type(get(filter, "recordType"));
        check(vm, type, true);
        for (Obj o : records.values()) if (owned(vm, o) && type.equals(o.type) && (id(o).equals(get(filter, "id"))
            || client(o) != null && client(o).equals(get(filter, "clientRecordId")))) remove.add(id(o));
      }
    } else {
      String type = type(input);
      check(vm, type, true);
      for (Obj o : records.values()) if (owned(vm, o) && type.equals(o.type) && inRange(o, range)) remove.add(id(o));
    }
    Instant now = Instant.ofEpochMilli(vm.currentTimeMillis());
    for (String key : remove) log(new Change(records.remove(key), now));
  }

  private void log(Change change) {
    changes.add(change);
    if (changes.size() > 20000) {
      changes.subList(0, 1000).clear();
      discarded += 1000;
    }
  }

  private String token(Token t) {
    if (tokens.size() >= 20000) tokens.remove(tokens.keySet().iterator().next());
    String key = UUID.randomUUID().toString();
    tokens.put(key, t);
    return key;
  }

  private Obj changes(Vm vm, Obj request) {
    Token t = tokens.get(get(request, "token"));
    if (t == null || t.position < discarded) throw new IllegalArgumentException("Invalid token");
    for (String type : t.types) check(vm, type, false);
    long limit = number(request, "pageSize", 1000);
    if (limit < 1 || limit > 5000) throw new IllegalArgumentException("Invalid page size");
    int cursor = (int) (t.position - discarded);
    List<Obj> up = new ArrayList<>(), deleted = new ArrayList<>();
    while (cursor < changes.size()) {
      Change c = changes.get(cursor);
      if (t.types.contains(c.record.type) && (t.origins.isEmpty() || t.origins.contains(origin(c.record)))) {
        if (up.size() + deleted.size() == limit) break;
        if (c.deleted == null) up.add(c.record);
        else deleted.add(Beans.make(vm, LOG + "ChangeLogsResponse$DeletedLog;", "deletedRecordId", id(c.record), "deletedTime", c.deleted));
      }
      cursor++;
    }
    String next = token(new Token(discarded + cursor, t.types, t.origins));
    return Beans.make(vm, LOG + "ChangeLogsResponse;", "upsertedRecords", up, "deletedLogs", deleted,
        "nextChangesToken", next, "hasMorePages", cursor < changes.size() ? 1 : 0);
  }
}
