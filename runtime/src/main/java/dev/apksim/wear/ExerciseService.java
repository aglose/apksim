package dev.apksim.wear;

import android.location.Location;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.Parcel;
import android.os.SystemClock;
import dev.apksim.Answers;
import dev.apksim.Sensors;
import dev.apksim.SimClock;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.TreeSet;
import java.util.function.Consumer;

/**
 * ExerciseClient's service: one exercise at a time, prepared, started, paused, resumed and ended by the app, with an
 * update at each of those, at each new value and once a second while it is active. Its totals are what the device did
 * while it was active: steps (`sensor steps`), distance (location fixes, `whs distance`), calories, floors
 * and the ground climbed (`whs`).
 */
final class ExerciseService extends HealthServices.Service {
  private static final int GET_API_VERSION = 1, START = 2, PAUSE = 3, RESUME = 4, END = 5, MARK_LAP = 6, GET_CURRENT_INFO = 7,
      SET_LISTENER = 8, CLEAR_LISTENER = 9, ADD_GOAL = 10, OVERRIDE_AUTO_PAUSE = 11, GET_CAPABILITIES = 12, FLUSH = 13,
      REMOVE_GOAL = 14, PREPARE = 15;

  /** The client asks for version 3 or more before it calls for type configs, batching modes or debounced goals. */
  private static final int API_VERSION = 2;

  // ExerciseState
  private static final int NONE = 0, ACTIVE = 2, PAUSED = 4, AUTO_PAUSED = 6, PREPARING = 15, ENDED = 18;
  // ExerciseEndReason
  private static final int PERMISSION_LOST = 1, PAUSE_EXPIRED = 2, MISSING_LISTENER = 3, USER_END = 4, SUPERSEDED = 5, PREPARE_EXPIRED = 6;
  // ExerciseTrackedStatus
  private static final int OTHER_APP_IN_PROGRESS = 1, OWNED_IN_PROGRESS = 2, NONE_IN_PROGRESS = 3;

  /** ExerciseType's ids, with the names `whs` has for them. */
  private static final Map<Integer, String> EXERCISES = new LinkedHashMap<>();

  static {
    EXERCISES.put(8, "biking");
    EXERCISES.put(37, "hiking");
    EXERCISES.put(55, "running");
    EXERCISES.put(56, "treadmill");
    EXERCISES.put(79, "walking");
    EXERCISES.put(82, "workout");
    EXERCISES.put(9, "stationary-biking");
    EXERCISES.put(13, "calisthenics");
    EXERCISES.put(25, "elliptical");
    EXERCISES.put(32, "golf");
    EXERCISES.put(36, "hiit");
    EXERCISES.put(48, "pilates");
    EXERCISES.put(53, "rowing");
    EXERCISES.put(54, "rowing-machine");
    EXERCISES.put(61, "skiing");
    EXERCISES.put(62, "snowboarding");
    EXERCISES.put(68, "stair-climbing");
    EXERCISES.put(70, "strength-training");
    EXERCISES.put(71, "stretching");
    EXERCISES.put(73, "open-water-swimming");
    EXERCISES.put(74, "pool-swimming");
    EXERCISES.put(83, "yoga");
  }

  /** Those the watch can tell a stop in: biking, hiking, running, treadmill and walking. */
  private static boolean pausesItself(int exercise) {
    return (exercise == 8 || exercise == 37 || exercise == 55 || exercise == 56 || exercise == 79) && HealthServices.has("auto-pause");
  }

  static boolean isExercise(String name) {
    return EXERCISES.containsValue(name);
  }

  private static boolean has(int exercise) {
    return EXERCISES.containsKey(exercise) && HealthServices.has(EXERCISES.get(exercise));
  }

  /** `whs end`'s reasons, each one the watch has of its own. */
  private static final Map<String, Integer> END_REASONS = Map.of("permission-lost", PERMISSION_LOST, "pause-expired", PAUSE_EXPIRED,
      "missing-listener", MISSING_LISTENER, "prepare-expired", PREPARE_EXPIRED);

  private static final List<HealthData.Type> TOTALS = List.of(HealthData.STEPS, HealthData.DISTANCE, HealthData.CALORIES,
      HealthData.FLOORS, HealthData.ELEVATION_GAIN, HealthData.ELEVATION_LOSS);
  /** What has a value at any time, and a least, a greatest and an average over the exercise. */
  private static final List<HealthData.Type> READINGS = List.of(HealthData.HEART_RATE, HealthData.SPEED, HealthData.PACE,
      HealthData.STEPS_PER_MINUTE, HealthData.ELEVATION, HealthData.VO2_MAX);
  private static final List<HealthData.Type> GOALS = List.of(HealthData.STEPS, HealthData.DISTANCE, HealthData.CALORIES,
      HealthData.FLOORS, HealthData.ELEVATION_GAIN, HealthData.ACTIVE_DURATION);
  private static final Set<String> TYPES = new LinkedHashSet<>();

  static {
    TYPES.add(HealthData.LOCATION.name());
    for (HealthData.Type t : TOTALS) TYPES.add(t.name());
    for (HealthData.Type t : READINGS) TYPES.add(t.name());
  }

  /** `whs`'s names for the readings no sensor of apksim's gives. */
  static final Map<String, HealthData.Type> READING_COMMANDS = Map.of("speed", HealthData.SPEED, "cadence",
      HealthData.STEPS_PER_MINUTE, "elevation", HealthData.ELEVATION, "vo2max", HealthData.VO2_MAX);

  private static final String NO_EXERCISE = "No exercise is in progress";
  private static final String NO_AUTO_PAUSE = "Auto-pause is not supported for this exercise on this device";

  /** Faster than this between two fixes, somebody put the device elsewhere (`location LAT LNG`): no distance covered. */
  private static final double MAX_SPEED = 100;

  /** What the app asked for, from an ExerciseConfig or a WarmUpConfig. */
  private static final class Config {
    byte[] message;
    int exercise;
    final Set<String> points = new LinkedHashSet<>();  // each new value
    final Set<String> aggregates = new LinkedHashSet<>();  // totals and statistics
    boolean autoPause, gps;
    final List<Goal> goals = new ArrayList<>();

    static Config exercise(byte[] message) {
      Config c = new Config();
      c.message = message;
      Proto.Reader r = new Proto.Reader(message);
      while (r.next()) {
        switch (r.field) {
          case 1 -> c.exercise = (int) r.number;
          case 2 -> c.points.add(HealthData.typeName(r.bytes));
          case 3 -> c.aggregates.add(HealthData.typeName(r.bytes));
          case 4 -> c.autoPause = r.number != 0;
          case 5 -> c.gps = r.number != 0;
          case 6 -> c.goals.add(new Goal(r.bytes));
          default -> {
          }
        }
      }
      return c;
    }

    static Config warmUp(byte[] message) {
      Config c = new Config();
      Proto.Reader r = new Proto.Reader(message);
      while (r.next()) {
        if (r.field == 1) c.exercise = (int) r.number;
        if (r.field == 2) c.points.add(HealthData.typeName(r.bytes));
      }
      c.gps = c.points.contains(HealthData.LOCATION.name());
      return c;
    }

    boolean wants(HealthData.Type t) {
      return points.contains(t.name()) || aggregates.contains(t.name());
    }

    /** Why Health Services refuses it, or null. */
    String refused() {
      if (!has(exercise)) return "Exercise type " + exercise + " is not supported on this device";
      if (autoPause && !pausesItself(exercise)) return NO_AUTO_PAUSE;
      Set<String> types = new LinkedHashSet<>(points);
      types.addAll(aggregates);
      if (gps) types.add(HealthData.LOCATION.name());
      for (String t : types) if (!TYPES.contains(t) || !HealthServices.hasType(t)) return t + " is not supported on this device";
      for (Goal g : goals) if (!g.supported()) return "A goal for " + g.condition.type() + " is not supported on this device";
      return missing();
    }

    /** The failure for a permission the app does not have (now), or null. */
    String missing() {
      Set<String> types = new LinkedHashSet<>(points);
      types.addAll(aggregates);
      if (gps) types.add(HealthData.LOCATION.name());
      return HealthServices.missing(types);
    }
  }

  /** An ExerciseGoal, and how often it was reached: once, or for a milestone at each further period. */
  private static final class Goal {
    private static final int MILESTONE = 2;

    final byte[] message;
    HealthData.Condition condition = new HealthData.Condition("", 0, 0);
    private int kind;
    private double period;
    private long reached;
    private Span span = new Span();  // since the exercise began, the goal was added or the last milestone
    private long activeBefore;  // the active time when the span began

    Goal(byte[] message) {
      this.message = message == null ? new byte[0] : message;
      Proto.Reader r = new Proto.Reader(message);
      while (r.next()) {
        switch (r.field) {
          case 1 -> kind = (int) r.number;
          case 2 -> condition = HealthData.Condition.read(r.bytes);
          case 3 -> period = HealthData.number(r.bytes);
          default -> {
          }
        }
      }
    }

    /** Its next milestone is measured from here on. */
    void begin(long active) {
      span = new Span();
      activeBefore = active;
    }

    boolean supported() {
      return GOALS.stream().anyMatch(t -> t.name().equals(condition.type())) && HealthServices.hasType(condition.type())
          && (condition.comparison() == HealthData.GREATER_THAN || condition.comparison() == HealthData.GREATER_THAN_OR_EQUAL);
    }

    boolean reachedNow(double value) {
      if (kind != MILESTONE || period <= 0) {
        if (reached > 0 || !condition.met(value)) return false;
        reached = 1;
        return true;
      }
      double periods = (value - condition.threshold()) / period;
      long times = (long) (condition.comparison() == HealthData.GREATER_THAN ? Math.ceil(periods) : Math.floor(periods) + 1);
      if (times <= reached) return false;
      reached = times;
      return true;
    }
  }

  /** What was measured over a span: the whole exercise, a lap, or up to a milestone. */
  private static final class Span {
    final long start = SimClock.currentTimeMillis();
    private final Map<String, Double> totals = new LinkedHashMap<>();
    private final Map<String, double[]> readings = new LinkedHashMap<>();  // least, greatest, sum, count

    void add(HealthData.Type type, double amount) {
      totals.merge(type.name(), amount, Double::sum);
    }

    double total(HealthData.Type type) {
      return totals.getOrDefault(type.name(), 0.0);
    }

    void reading(HealthData.Type type, double v) {
      double[] r = readings.computeIfAbsent(type.name(), t -> new double[] {v, v, 0, 0});
      r[0] = Math.min(r[0], v);
      r[1] = Math.max(r[1], v);
      r[2] += v;
      r[3]++;
    }

    /** The AggregateDataPoints for the types asked for; an average needs a reading. */
    Map<HealthData.Type, Consumer<Proto.Writer>> aggregates(Set<String> wanted) {
      long now = Math.max(start, SimClock.currentTimeMillis());
      Map<HealthData.Type, Consumer<Proto.Writer>> out = new LinkedHashMap<>();
      for (HealthData.Type t : TOTALS) if (wanted.contains(t.name())) out.put(t, HealthData.total(t, total(t), start, now));
      for (HealthData.Type t : READINGS) {
        double[] r = readings.get(t.name());
        if (r != null && wanted.contains(t.name())) out.put(t, HealthData.statistics(t, r[0], r[1], r[2] / r[3], start, now));
      }
      return out;
    }
  }

  // All guarded by this; what the client is told goes through the outbox.
  private int state = NONE;
  private int endReason;
  private int otherApp;  // the exercise another app does (`whs other-app`), 0 for none
  private Config config = new Config();
  private Span exercise = new Span(), lap = new Span();
  private int laps;
  private long activeBefore, activeSince;  // ms active until the last pause, and the uptime of the last start or resume
  private long lapActive;  // the active time when the lap began
  private final Map<String, Double> pending = new LinkedHashMap<>();  // the amounts no update has told yet
  private final List<Consumer<Proto.Writer>> achieved = new ArrayList<>();  // the goals no update has told yet
  private long told;  // when the last update with those went out, since boot
  private Location fix;
  private int gps = HealthData.LOCATION_ACQUIRING;  // the location's availability
  private Location from;  // where the distance was last measured from: the device's place at a start or resume, then each fix
  private boolean newFix;
  private final Map<String, Double> readings = new LinkedHashMap<>();  // the values now, but for the heart rate
  private boolean speedOfFix;  // the speed is the last fix's, not `whs speed`'s
  private boolean elevationOfFix;  // and so for the elevation
  private double climbedFrom = Double.NaN;  // the elevation last counted from while active
  private IBinder listener;
  private boolean endUntold;  // it ended while nobody listened: the next listener hears of it
  private final Outbox outbox = new Outbox();

  private final Handler handler = new Handler(Looper.getMainLooper());
  private final Tick tick = new Tick();

  /** Once a second while the exercise is active, on the main looper; stopped, its queued run does nothing. */
  private final class Tick implements Sensors.Tick {
    @Override
    public void run() {
      synchronized (ExerciseService.this) {
        if (state != ACTIVE || !HealthServices.present()) return;
        handler.postDelayed(this, 1000);
        beat();
        tell(update());
      }
      outbox.send();
    }
  }

  ExerciseService() {
    super("IExerciseApiService");
  }

  @Override
  boolean call(int code, Parcel data, Parcel reply) {
    switch (code) {
      case GET_API_VERSION -> {
        reply.writeNoException();
        reply.writeInt(API_VERSION);
      }
      case GET_CAPABILITIES -> answer(reply, capabilities());
      case PREPARE -> {
        byte[] request = config(message(data));
        IBinder status = data.readStrongBinder();
        reply.writeNoException();
        act(status, () -> prepare(Config.warmUp(request)));
      }
      case START -> {
        byte[] request = config(message(data));
        IBinder status = data.readStrongBinder();
        reply.writeNoException();
        act(status, () -> start(Config.exercise(request)));
      }
      case PAUSE, RESUME, END, MARK_LAP -> {
        data.readString();  // the app's package
        IBinder status = data.readStrongBinder();
        reply.writeNoException();
        act(status, () -> switch (code) {
          case PAUSE -> pause();
          case RESUME -> resume();
          case END -> end(USER_END);
          default -> markLap();
        });
      }
      case FLUSH -> {
        message(data);
        IBinder status = data.readStrongBinder();
        reply.writeNoException();
        act(status, () -> started() ? told(update()) : refuse(NO_EXERCISE));
      }
      case GET_CURRENT_INFO -> {
        data.readString();
        IBinder callback = data.readStrongBinder();
        reply.writeNoException();
        event(callback, "internal.IExerciseInfoCallback", 1, info());
      }
      case SET_LISTENER -> {
        data.readString();
        IBinder callback = data.readStrongBinder(), status = data.readStrongBinder();
        reply.writeNoException();
        act(status, () -> {
          listener = callback;
          if (endUntold) {
            endUntold = false;
            return told(update());
          }
          return state == PREPARING || started() ? told(availability(HealthData.HEART_RATE), availability(HealthData.LOCATION), update()) : told();
        });
      }
      case CLEAR_LISTENER -> {
        data.readString();
        IBinder callback = data.readStrongBinder(), status = data.readStrongBinder();
        reply.writeNoException();
        act(status, () -> {
          if (listener == callback) listener = null;
          return told();
        });
      }
      case ADD_GOAL, REMOVE_GOAL -> {
        Goal goal = new Goal(goal(data));
        IBinder status = data.readStrongBinder();
        reply.writeNoException();
        act(status, () -> changeGoal(goal, code == ADD_GOAL));
      }
      case OVERRIDE_AUTO_PAUSE -> {
        boolean on = autoPause(message(data));
        IBinder status = data.readStrongBinder();
        reply.writeNoException();
        act(status, () -> {
          if (!started()) return refuse(NO_EXERCISE);
          if (on && !pausesItself(config.exercise)) return refuse(NO_AUTO_PAUSE);
          config.autoPause = on;
          return told();
        });
      }
      default -> {
        return false;
      }
    }
    return true;
  }

  /** What a call did: why it failed, or the events its listener hears after the call has succeeded. */
  private record Outcome(String error, List<byte[]> events) {}

  private static Outcome refuse(String error) {
    return new Outcome(error, List.of());
  }

  private static Outcome told(byte[]... events) {
    return new Outcome(null, List.of(events));
  }

  private void act(IBinder status, java.util.function.Supplier<Outcome> action) {
    Outcome o;
    boolean busy;
    synchronized (this) {
      o = action.get();
      busy = outbox.sending();
      Outcome done = o;
      if (!busy) outbox.add(() -> status(status, done.error()));  // before what the listener is told
      o.events().forEach(this::tell);
    }
    if (busy) status(status, o.error());  // the app may be waiting for it in the event it is hearing
    outbox.send();
    HealthServices.activityChanged();
  }

  /** With the lock held, and outbox.send() after it. */
  private void tell(byte[] event) {
    IBinder l = listener;
    if (l != null && event.length > 0) outbox.add(() -> event(l, "IExerciseUpdateListener", 1, event));
  }

  /** A request's package is field 1 and its configuration field 2. */
  private static byte[] config(byte[] request) {
    Proto.Reader r = new Proto.Reader(request);
    while (r.next()) if (r.field == 2) return r.bytes;
    return new byte[0];
  }

  /** An AutoPauseAndResumeConfigRequest's flag, field 2. */
  private static boolean autoPause(byte[] request) {
    Proto.Reader r = new Proto.Reader(request);
    while (r.next()) if (r.field == 2) return r.number != 0;
    return false;
  }

  /** An ExerciseGoalRequest is no message: the package, then the goal as writeParcelable writes it. */
  private static byte[] goal(Parcel data) {
    if (data.readInt() == 0) return null;
    data.readString();
    return data.readString() == null ? null : data.createByteArray();
  }

  private static byte[] capabilities() {
    return new Proto.Writer().message(1, all -> {
      for (int exercise : EXERCISES.keySet()) {
        if (!has(exercise)) continue;
        all.message(1, entry -> entry.varint(1, exercise).message(2, c -> {
          if (HealthServices.has(HealthData.LOCATION)) c.message(1, HealthData.LOCATION::write);
          for (HealthData.Type t : READINGS) if (HealthServices.has(t)) c.message(1, t::write);
          for (HealthData.Type t : TOTALS) if (HealthServices.has(t)) c.message(1, t::write);
          for (int field : new int[] {2, 3}) {  // goals, milestones
            for (HealthData.Type t : GOALS) {
              if (!HealthServices.has(t)) continue;
              c.message(field, g -> g.message(1, t::write).varint(2, HealthData.GREATER_THAN)
                  .varint(2, HealthData.GREATER_THAN_OR_EQUAL));
            }
          }
          c.varint(4, pausesItself(exercise) ? 1 : 0).varint(5, 1);  // auto-pause; laps
        }));
      }
    }).toBytes();
  }

  // ---- the exercise ----

  private boolean started() {
    return state == ACTIVE || state == PAUSED || state == AUTO_PAUSED;
  }

  private Outcome prepare(Config c) {
    if (started()) return refuse("An exercise is already in progress");
    String refused = c.refused();
    if (refused != null) return refuse(refused);
    begin(c, PREPARING);
    return told(availability(HealthData.HEART_RATE), availability(HealthData.LOCATION), update());
  }

  private Outcome start(Config c) {
    String refused = c.refused();
    if (refused != null) return refuse(refused);
    byte[] superseded = started() ? ended(SUPERSEDED) : new byte[0];
    otherApp = 0;
    begin(c, ACTIVE);
    run();
    beat();
    return told(superseded, availability(HealthData.HEART_RATE), availability(HealthData.LOCATION), update());
  }

  private void begin(Config c, int now) {
    config = c;
    state = now;
    endReason = 0;
    exercise = new Span();
    lap = new Span();
    laps = 0;
    activeBefore = lapActive = 0;
    pending.clear();
    achieved.clear();
    c.goals.forEach(g -> g.begin(0));
    told = SystemClock.elapsedRealtime();
    newFix = fix != null;
    endUntold = false;
  }

  /** Active from now on. */
  private void run() {
    state = ACTIVE;
    activeSince = SystemClock.elapsedRealtime();
    from = fix;
    climbedFrom = reading(HealthData.ELEVATION);
    handler.removeCallbacks(tick);
    handler.postDelayed(tick, 1000);
  }

  /** The device is a watch again: an active exercise goes on being told. */
  synchronized void tickAgain() {
    from = null;  // the ground covered meanwhile does not count
    if (elevationOfFix) climbedFrom = Double.NaN;
    handler.removeCallbacks(tick);
    if (state == ACTIVE) handler.postDelayed(tick, 1000);
  }

  private void stop(int now) {
    if (state == ACTIVE) achieve();  // by the time that passed since the last update
    activeBefore = active();
    state = now;
    handler.removeCallbacks(tick);
  }

  private Outcome pause() {
    if (!started()) return refuse(NO_EXERCISE);
    if (state == PAUSED) return told();
    stop(PAUSED);
    return told(update());
  }

  private Outcome resume() {
    if (!started()) return refuse(NO_EXERCISE);
    if (state == ACTIVE) return told();
    run();
    return told(update());
  }

  /** The app's end, of a preparation too. */
  private Outcome end(int reason) {
    if (!started() && state != PREPARING) return refuse(NO_EXERCISE);
    return told(ended(reason));
  }

  private byte[] ended(int reason) {
    stop(ENDED);
    endReason = reason;
    endUntold = listener == null;
    return update();
  }

  /** The watch's own doing: whs auto-pause | auto-resume | end REASON | other-app NAME|off. */
  String control(String[] a) {
    String reply;
    synchronized (this) {
      reply = switch (a[1]) {
        case "auto-pause" -> {
          if (state != ACTIVE) yield Answers.failed("error: no exercise is active");
          if (!config.autoPause) yield Answers.failed("error: the app did not turn auto-pause on");
          stop(AUTO_PAUSED);
          tell(update());
          yield "ok";
        }
        case "auto-resume" -> {
          if (state != AUTO_PAUSED) yield Answers.failed("error: no exercise is auto-paused");
          run();
          tell(update());
          yield "ok";
        }
        case "end" -> {
          Integer reason = a.length == 3 ? END_REASONS.get(a[2]) : null;
          if (reason == null) yield Answers.failed("error: usage: whs end " + String.join("|", new TreeSet<>(END_REASONS.keySet())));
          boolean applies = switch (reason) {
            case PREPARE_EXPIRED -> state == PREPARING;
            case PAUSE_EXPIRED -> state == PAUSED || state == AUTO_PAUSED;
            case PERMISSION_LOST -> state == PREPARING || started();
            default -> started();
          };
          if (!applies) yield Answers.failed("error: " + (reason == PREPARE_EXPIRED ? "no exercise is being prepared"
              : reason == PAUSE_EXPIRED ? "no exercise is paused" : "no exercise is in progress"));
          tell(ended(reason));
          yield "ok";
        }
        case "other-app" -> {
          int exercise = 0;
          for (var e : EXERCISES.entrySet()) if (a.length == 3 && e.getValue().equals(a[2])) exercise = e.getKey();
          if (exercise == 0 && !(a.length == 3 && a[2].equals("off"))) {
            yield Answers.failed("error: usage: whs other-app " + String.join("|", EXERCISES.values()) + "|off");
          }
          if (exercise != 0 && started()) tell(ended(SUPERSEDED));
          otherApp = exercise;
          yield "ok";
        }
        default -> throw new IllegalArgumentException(a[1]);
      };
    }
    outbox.send();
    return reply;
  }

  /** An exercise that needs a permission the app has no more ends. */
  void permissionLost() {
    synchronized (this) {
      if (state != PREPARING && !started() || config.missing() == null) return;
      tell(ended(PERMISSION_LOST));
    }
    outbox.send();
  }

  private Outcome changeGoal(Goal goal, boolean add) {
    if (!started()) return refuse(NO_EXERCISE);
    if (!add) {
      config.goals.removeIf(g -> java.util.Arrays.equals(g.message, goal.message));
      return told();
    }
    if (!goal.supported()) return refuse("A goal for " + goal.condition.type() + " is not supported on this device");
    goal.begin(active());
    config.goals.add(goal);
    return told();
  }

  private Outcome markLap() {
    if (!started()) return refuse(NO_EXERCISE);
    laps++;
    long active = active(), now = SimClock.currentTimeMillis();
    Span done = lap;
    long inLap = active - lapActive;
    lap = new Span();
    lapActive = active;
    return told(new Proto.Writer().message(2, r -> r.message(1, s -> {
      s.varint(1, laps).varint(2, done.start).varint(3, Math.max(done.start, now)).varint(4, inLap);
      metrics(s, done);
    })).toBytes());
  }

  /** The totals and statistics in a lap's or a milestone's summary. */
  private void metrics(Proto.Writer summary, Span span) {
    span.aggregates(config.aggregates).forEach((type, point) -> summary.message(5, m -> m.message(1, type::write).message(2, point)));
  }

  /** Notes the goals reached by now for the next update a listener hears: a one-time goal, or a milestone's summary. */
  private void achieve() {
    for (Goal g : config.goals) {
      if (!g.reachedNow(value(g.condition.type()))) continue;
      if (g.kind != Goal.MILESTONE) {
        achieved.add(u -> u.message(5, a -> a.bytes(1, g.message)));
        continue;
      }
      long active = active();
      Proto.Writer s = new Proto.Writer().varint(1, g.span.start).varint(2, Math.max(g.span.start, SimClock.currentTimeMillis()))
          .varint(3, active - g.activeBefore).message(4, a -> a.bytes(1, g.message));
      metrics(s, g.span);
      achieved.add(u -> u.bytes(6, s.toBytes()));
      g.begin(active);
    }
  }

  /** Milliseconds active so far. */
  private long active() {
    return activeBefore + (state == ACTIVE ? SystemClock.elapsedRealtime() - activeSince : 0);
  }

  /** The value now, NaN for none. */
  private double reading(HealthData.Type type) {
    return type == HealthData.HEART_RATE ? HealthServices.heartRate() : readings.getOrDefault(type.name(), Double.NaN);
  }

  /** At the start and each second sample every reading. Between ticks sample only what changed:
   * a stream of GPS fixes must not give extra weight to the heart rate at the time. */
  private void beat() {
    for (HealthData.Type t : READINGS) sample(t, reading(t));
  }

  private void sample(HealthData.Type type, double value) {
    if (Double.isNaN(value)) return;
    exercise.reading(type, value);
    lap.reading(type, value);
    for (Goal g : config.goals) g.span.reading(type, value);
  }

  private double value(String type) {
    if (type.equals(HealthData.ACTIVE_DURATION.name())) return active() / 1000;
    for (HealthData.Type t : TOTALS) if (t.name().equals(type)) return exercise.total(t);
    return 0;
  }

  // ---- what the device did ----

  void heartRateChanged(boolean availabilityMoved) {
    synchronized (this) {
      if (state != PREPARING && !started() || !config.wants(HealthData.HEART_RATE)) return;
      if (state == ACTIVE) sample(HealthData.HEART_RATE, HealthServices.heartRate());
      if (availabilityMoved) tell(availability(HealthData.HEART_RATE));
      tell(update());
    }
    outbox.send();
  }

  /** `whs speed`, `cadence`, `elevation` or `vo2max`; NaN for none. */
  void read(HealthData.Type type, double value) {
    synchronized (this) {
      if (type == HealthData.SPEED) speedOfFix = false;
      if (type == HealthData.ELEVATION) elevationOfFix = false;
      set(type, value);
      if (state != PREPARING && !started()) return;
      tell(update());
    }
    outbox.send();
  }

  private void set(HealthData.Type type, double value) {
    if (Double.isNaN(value)) readings.remove(type.name());
    else {
      Double previous = readings.put(type.name(), value);
      if (state == ACTIVE && (previous == null || previous != value)) sample(type, value);
    }
    if (type == HealthData.SPEED) set(HealthData.PACE, value > 0 ? 1_000_000 / value : Double.NaN);  // standing has no pace
    if (type != HealthData.ELEVATION || state != ACTIVE) return;
    double climbed = value - climbedFrom;
    if (climbed > 0) count(HealthData.ELEVATION_GAIN, climbed);
    if (climbed < 0) count(HealthData.ELEVATION_LOSS, -climbed);
    climbedFrom = value;
  }

  /** Steps, metres, calories or floors: they count while the exercise is active. */
  void add(HealthData.Type type, double amount) {
    synchronized (this) {
      if (state != ACTIVE || !TOTALS.contains(type)) return;
      count(type, amount);
      tell(update());
    }
    outbox.send();
  }

  private void count(HealthData.Type type, double amount) {
    exercise.add(type, amount);
    lap.add(type, amount);
    for (Goal g : config.goals) g.span.add(type, amount);
    pending.merge(type.name(), amount, Double::sum);
  }

  /** Whether somebody put the device elsewhere: nobody covers the ground between these fixes in their time. */
  private static boolean jumped(Location a, Location b) {
    double seconds = Math.max(1, (b.getElapsedRealtimeNanos() - a.getElapsedRealtimeNanos()) / 1e9);
    return a.distanceTo(b) > MAX_SPEED * seconds;
  }

  /** A fix, or null while the device has no location, and the location's availability. */
  void located(Location l, int availability) {
    double covered = 0;
    synchronized (this) {
      boolean moved = gps != availability;
      gps = availability;
      boolean elsewhere = l != null && fix != null && jumped(fix, l);
      fix = l;
      if (l == null) from = null;  // the ground covered meanwhile is not known
      if (l != null && l.hasSpeed()) {
        speedOfFix = true;
        set(HealthData.SPEED, l.getSpeed());
      } else if (speedOfFix) {
        speedOfFix = false;
        set(HealthData.SPEED, Double.NaN);
      }
      if (l != null && l.hasAltitude()) {
        if (elevationOfFix && elsewhere) climbedFrom = Double.NaN;  // as for the distance
        elevationOfFix = true;
        set(HealthData.ELEVATION, l.getAltitude());
      } else if (elevationOfFix) {
        elevationOfFix = false;
        set(HealthData.ELEVATION, Double.NaN);
      }
      if (state != PREPARING && !started() || !config.gps) return;
      if (moved) tell(availability(HealthData.LOCATION));
      if (l != null) {
        newFix = true;
        if (state == ACTIVE) {
          if (from != null) {
            double metres = from.distanceTo(l);
            if (metres > 0 && !jumped(from, l)) {
              covered = metres;
              count(HealthData.DISTANCE, metres);
            }
          }
          from = l;
        }
        tell(update());
      }
    }
    outbox.send();
    if (covered > 0) HealthServices.addToDay(HealthData.DISTANCE, covered);
  }

  // ---- events ----

  /** Whether a sensor has a reading, if the app asked for it; else an empty message. */
  private byte[] availability(HealthData.Type type) {
    if (type == HealthData.LOCATION) {
      return config.gps ? new Proto.Writer().message(3, HealthData.locationAvailability(gps)).toBytes() : new byte[0];
    }
    if (!config.wants(HealthData.HEART_RATE)) return new byte[0];
    int now = HealthServices.heartRateAvailability();
    return new Proto.Writer().message(3, HealthData.availability(HealthData.HEART_RATE, now)).toBytes();
  }

  /** The ExerciseUpdate event for now: the state, what is new since the last one, the totals and the goals just reached. */
  private byte[] update() {
    long now = SystemClock.elapsedRealtime(), active = active();
    Proto.Writer u = new Proto.Writer().varint(1, state);
    if (state != PREPARING) u.varint(2, exercise.start);
    u.varint(3, active);
    for (HealthData.Type t : READINGS) {
      double v = reading(t);
      if (state != ENDED && !Double.isNaN(v)) point(u, t, HealthData.reading(t, v));
    }
    if (newFix && fix != null && state != ENDED) point(u, HealthData.LOCATION, HealthData.location(fix));
    long since = told;
    for (HealthData.Type t : TOTALS) {
      Double amount = pending.get(t.name());
      if (amount != null) point(u, t, HealthData.interval(t, amount, since, Math.max(since, now)));
    }
    if (state == ACTIVE) achieve();
    if (listener != null) achieved.forEach(goal -> goal.accept(u));
    if (config.message != null) u.bytes(7, config.message);
    if (state != PREPARING) exercise.aggregates(config.aggregates).values().forEach(a -> u.message(8, a));
    u.varint(9, now);
    if (state != PREPARING) u.message(10, c -> c.varint(1, SimClock.currentTimeMillis()).varint(2, active));
    if (endReason != 0) u.varint(11, endReason);
    if (listener != null) {  // else the next listener is told
      pending.clear();
      achieved.clear();
      newFix = false;
      told = now;
    }
    return new Proto.Writer().message(1, r -> r.bytes(1, u.toBytes())).toBytes();
  }

  private void point(Proto.Writer update, HealthData.Type type, Consumer<Proto.Writer> point) {
    if (config.points.contains(type.name())) update.message(4, m -> m.message(1, type::write).message(2, point));
  }

  private synchronized byte[] info() {
    byte[] doing = doing();
    if (doing == null) doing = state == PREPARING ? info(OWNED_IN_PROGRESS, config.exercise) : info(NONE_IN_PROGRESS, 0);
    return new Proto.Writer().bytes(1, doing).toBytes();
  }

  private static byte[] info(int status, int exercise) {
    return new Proto.Writer().varint(1, status).varint(2, exercise).toBytes();
  }

  /** The ExerciseInfo of the exercise the wearer is doing, or null: preparing one is not doing it. */
  synchronized byte[] doing() {
    if (started()) return info(OWNED_IN_PROGRESS, config.exercise);
    return otherApp != 0 ? info(OTHER_APP_IN_PROGRESS, otherApp) : null;
  }

  /** The exercise for `whs`. */
  synchronized String describe() {
    String name = switch (state) {
      case PREPARING -> "preparing";
      case ACTIVE -> "active";
      case PAUSED -> "paused";
      case AUTO_PAUSED -> "auto-paused";
      case ENDED -> "ended";
      default -> "none";
    };
    String other = otherApp == 0 ? "" : " | other-app " + EXERCISES.get(otherApp);
    if (state == NONE) return "exercise none" + other;
    return String.format(Locale.ROOT, "exercise %s %s active=%ds steps=%d distance=%.1fm calories=%.1fkcal laps=%d floors=%.1f climbed=%.1fm",
        name, EXERCISES.get(config.exercise), active() / 1000, Math.round(exercise.total(HealthData.STEPS)),
        exercise.total(HealthData.DISTANCE), exercise.total(HealthData.CALORIES), laps,
        exercise.total(HealthData.FLOORS), exercise.total(HealthData.ELEVATION_GAIN)) + other;
  }

  /** Between tests. */
  synchronized void close() {
    state = NONE;
    otherApp = 0;
    listener = null;
    endUntold = false;
    fix = from = null;
    readings.clear();
    speedOfFix = elevationOfFix = false;
    gps = HealthData.LOCATION_ACQUIRING;
    handler.removeCallbacks(tick);
  }
}
