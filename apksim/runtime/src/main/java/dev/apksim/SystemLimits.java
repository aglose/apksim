package dev.apksim;

import android.app.Activity;
import android.app.Application;
import android.app.Service;
import android.content.Context;
import android.os.Looper;
import java.lang.ref.WeakReference;
import java.lang.reflect.Field;
import java.lang.reflect.Modifier;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Collection;
import java.util.Collections;
import java.util.HashMap;
import java.util.IdentityHashMap;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.Supplier;
import org.robolectric.Shadows;
import org.robolectric.shadows.ShadowLooper;

/**
 * What the system server allows one app to have registered at once (docs/internals/instrumentation-tests.md "System
 * limits"). Robolectric's services keep whatever they are given, so an app that never unregisters ran here for ever
 * and died on a device at the limit. The numbers and the exceptions are AOSP's, API 36:
 * - network requests, 99 outstanding per uid and the 100th refused with ConnectivityManager.TooManyRequestsException
 *   (ConnectivityService.MAX_NETWORK_REQUESTS_PER_UID is 100; its counter has always refused at count == limit);
 * - receivers, 1000 per process and the next one refused with IllegalStateException (BroadcastController's
 *   MAX_RECEIVERS_ALLOWED_PER_APP), a receiver with several filters counting once;
 * - alarms, 500 per uid ({@link TimeZones.ShadowSimAlarmManager}) and jobs, 151 per uid
 *   ({@link ShadowSimJobScheduler}), which are counted where they are kept.
 *
 * <p>A receiver registered through an activity or a service goes with it, as LoadedApk.removeContextRegistrations has
 * it; one registered straight on the base context they share here is not counted, since nothing says whose it is.
 *
 * <p>Network requests and receivers belong to the process, so in a test run what a test leaves registered counts in the
 * next one too, as on a device. But each test gets a fresh Application here and a device has one, so what the app
 * registers once a process is registered once a test, and nothing tells that for certain from a leak of the app's.
 * {@link #testEnded} therefore counts across tests only what the test class's own code registered. What the Application
 * registered at startup or still holds goes with it; the rest is reported, and counted only by
 * {@code -Dapksim.systemLimits=strict}.
 *
 * <p>A run whose tests left half of a limit or more registered ends with a line saying from where ({@link #runEnded});
 * {@code -Dapksim.systemLimits=report} says it whatever the number. {@code -Dapksim.systemLimits=test} counts each test
 * alone, {@code false} turns all four limits off.
 */
final class SystemLimits {
  private SystemLimits() {}

  private static final String MODE = System.getProperty("apksim.systemLimits", "true");
  static final boolean ON = !"false".equals(MODE);
  private static final boolean ACROSS_TESTS = !"test".equals(MODE);
  private static final boolean STRICT = "strict".equals(MODE);

  enum Kind {
    NETWORK_REQUESTS(99, "network requests"),
    RECEIVERS(1000, "broadcast receivers");

    final int max;
    final String what;

    Kind(int max, String what) {
      this.max = max;
      this.what = what;
    }
  }

  /** Where the app registered, for a test run: the frame to name, the class that made the call, every APK class above it. */
  private record Where(String site, String by, Set<String> classes) {}

  private static final class Entry {
    final WeakReference<Object> object;  // the shadows hold it while it is live; a leaked one counts without it
    final WeakReference<Context> component;  // the activity or service it was registered through, else null
    final Where where;
    final String test;
    final boolean startup;
    /** Its test is over: Robolectric forgot it, only this still counts it. */
    boolean ended;

    Entry(Object object, Context owner, Where where, String test, boolean startup) {
      this.object = new WeakReference<>(object);
      this.component = owner instanceof Activity || owner instanceof Service ? new WeakReference<>(owner) : null;
      this.where = where;
      this.test = test;
      this.startup = startup;
    }

    boolean released() {
      if (component == null) return false;
      Context c = component.get();
      return c == null || (c instanceof Activity a ? a.isDestroyed() : DESTROYED_SERVICES.contains(c));
    }
  }

  private static final Map<Kind, List<Entry>> ENTRIES = new java.util.EnumMap<>(Kind.class);
  /** Left by earlier tests, perhaps leaked: reported, not counted. At most a limit's worth of each kind. */
  private static final Map<Kind, List<Entry>> SUSPECTS = new java.util.EnumMap<>(Kind.class);
  private static final Set<Context> DESTROYED_SERVICES = Collections.newSetFromMap(new java.util.WeakHashMap<>());
  /** The running test, and whether its Application is still starting (test runs only); the class of one that ended. */
  private static String test;
  private static boolean starting;
  private static Class<?> testClass;

  private static final Set<String> REPORTED = new java.util.HashSet<>();

  private static List<Entry> entries(Kind kind) {
    return ENTRIES.computeIfAbsent(kind, k -> new ArrayList<>());
  }

  /** A service's onDestroy has run. */
  static void destroyed(Service service) {
    synchronized (ENTRIES) {
      DESTROYED_SERVICES.add(service);
    }
  }

  /**
   * Before a registration: throws what [refusal] makes when the app has its fill. [live] is what the shadow still has
   * registered, asked only at the limit, in case something emptied it without unregistering (a test calling
   * Robolectric's own clear or reset).
   */
  static void check(Kind kind, Object object, Supplier<? extends Collection<?>> live, java.util.function.IntFunction<RuntimeException> refusal) {
    if (!ON || object == null) return;
    int count;
    String report;
    synchronized (ENTRIES) {
      List<Entry> all = entries(kind);
      if (all.size() < kind.max) return;
      if (kind == Kind.RECEIVERS && find(all, object) != null) return;  // another filter of one it has
      Set<Object> still = Collections.newSetFromMap(new IdentityHashMap<>());
      still.addAll(live.get());
      all.removeIf(e -> {
        Object o = e.object.get();
        return !e.ended && (o == null || !still.contains(o) || e.released());
      });
      count = all.size();
      if (count < kind.max) return;
      // Once a test (or instance): code that goes on registering is refused every time.
      report = REPORTED.add(kind + " " + test) ? report(kind, all) : null;
    }
    if (report != null) System.err.println(report);
    throw refusal.apply(count);
  }

  /** After a registration; [owner]: the context a receiver was registered through, else null. */
  static void add(Kind kind, Object object, Context owner) {
    if (!ON || object == null) return;
    // Where from is for a test run; a running instance's report names the class, at no cost to its launch.
    Where where = TestActivities.testRun() ? where() : new Where(object.getClass().getName(), null, Set.of());
    synchronized (ENTRIES) {
      List<Entry> all = entries(kind);
      if (kind == Kind.RECEIVERS) {
        Entry known = find(all, object);
        if (known != null && !known.released()) return;
        all.remove(known);
      }
      all.add(new Entry(object, owner, where, test, starting));
    }
  }

  /** After unregistering: every registration of [object] is released, an earlier test's too. */
  static void remove(Kind kind, Object object) {
    if (!ON || object == null) return;
    synchronized (ENTRIES) {
      entries(kind).removeIf(e -> e.object.get() == object);
      List<Entry> suspects = SUSPECTS.get(kind);
      if (suspects != null) suspects.removeIf(e -> e.object.get() == object);
    }
  }

  private static Entry find(List<Entry> all, Object object) {
    for (Entry e : all) if (e.object.get() == object) return e;
    return null;
  }

  /** A test run's next test is about to make its Application. */
  static void testStarting(String name) {
    if (!ON) return;
    synchronized (ENTRIES) {
      test = name;
      starting = true;
    }
  }

  /** The test that runs now in an environment several share ({@link SimForeignRunner}): the one a report is to name. */
  static void testRunning(String name) {
    synchronized (ENTRIES) {
      test = name;
    }
  }

  /** The test's Application has started (its providers and onCreate ran). */
  static void applicationStarted() {
    synchronized (ENTRIES) {
      starting = false;
    }
  }

  /** The test that is ending, told before its teardown. */
  static void testClass(Class<?> c) {
    synchronized (ENTRIES) {
      testClass = c;
    }
  }

  /**
   * The test is over and Robolectric is about to forget its registrations and its Application. Stays counted: what the
   * test class's own code registered, which it would register again on a device, unless the Application holds it or the
   * code's object, or a release may still be on its way ({@link #settled}).
   */
  static void testEnded(Application app) {
    if (!ON) return;
    boolean own;
    synchronized (ENTRIES) {
      starting = false;
      own = ACROSS_TESTS && ENTRIES.values().stream().anyMatch(all -> all.stream().anyMatch(e -> !e.ended && !e.startup && byTest(e)));
    }
    boolean settled = own && settled();  // outside the lock: what it waits for may unregister
    synchronized (ENTRIES) {
      List<Object> startup = new ArrayList<>();
      int pending = 0;
      for (Map.Entry<Kind, List<Entry>> k : ENTRIES.entrySet()) {
        for (Iterator<Entry> it = k.getValue().iterator(); it.hasNext(); ) {
          Entry e = it.next();
          if (e.ended) continue;
          Object o = e.object.get();
          if (e.startup && o != null) startup.add(o);
          if (!ACROSS_TESTS || e.startup || o == null || !ofApp(o) || e.component != null) it.remove();
          else pending++;
        }
      }
      if (pending > 0) {
        Held held = null;
        try {
          held = heldBy(app, startup);
        } catch (RuntimeException | LinkageError e) {
          System.err.println("[apksim] system limits: " + e);
        }
        for (Map.Entry<Kind, List<Entry>> k : ENTRIES.entrySet()) {
          for (Iterator<Entry> it = k.getValue().iterator(); it.hasNext(); ) {
            Entry e = it.next();
            if (e.ended) continue;
            Object o = e.object.get();
            boolean counts = held != null && o != null && !held.has(o, e.where, app);
            if (counts && (STRICT || (settled && byTest(e)))) {
              e.ended = true;
              continue;
            }
            it.remove();
            List<Entry> suspects = SUSPECTS.computeIfAbsent(k.getKey(), x -> new ArrayList<>());
            if (counts && suspects.size() < k.getKey().max) suspects.add(e);
          }
        }
      }
      testClass = null;
    }
  }

  /** Whether the ended test's class (or a base class of it, or a class nested in one) made the call itself. */
  private static boolean byTest(Entry e) {
    for (Class<?> c = testClass; c != null && AppCallbacks.fromApk(c) && !isLibrary(c.getName()); c = c.getSuperclass()) {
      if (e.where.by != null && (e.where.by.equals(c.getName()) || e.where.by.startsWith(c.getName() + "$"))) return true;
    }
    return false;
  }

  /**
   * Nothing is left that may still unregister, as it would on a device moments later: no activity is alive, and no
   * looper has a task due (others than the main one get 200 ms to finish theirs).
   */
  private static boolean settled() {
    if (!TestActivities.alive().isEmpty()) return false;
    long deadline = System.nanoTime() + 200_000_000L;
    for (Looper l : ShadowLooper.getAllLoopers()) {
      if (!l.getThread().isAlive()) continue;
      while (!Shadows.shadowOf(l).isIdle()) {
        if (l == Looper.getMainLooper() || System.nanoTime() > deadline) return false;
        java.util.concurrent.locks.LockSupport.parkNanos(1_000_000);
      }
    }
    return true;
  }

  /**
   * The app's or its tests' own, so that it may count across tests: the framework's in-process singletons are made anew
   * for each test by Robolectric's reset and register again each time, and a PendingIntent has no owner to ask.
   */
  private static boolean ofApp(Object o) {
    return AppCallbacks.fromApk(o.getClass()) || o.getClass() == android.net.ConnectivityManager.NetworkCallback.class;
  }

  // ---- what an Application holds

  private static final int MAX_WALK = 200_000;

  /** What an Application holds, and the names of those objects' classes. */
  private record Held(Set<Object> objects, Set<String> classes) {
    /**
     * The registration is the Application's: it holds the callback, something the callback captures, or an object of a
     * class whose code was on the stack (a singleton's anonymous callback, which nothing but the system refers to).
     */
    boolean has(Object callback, Where where, Application app) {
      if (objects.contains(callback)) return true;
      for (Object c : captured(callback, app)) if (objects.contains(c)) return true;
      for (String c : where.classes) {
        for (String n = c; ; n = n.substring(0, n.lastIndexOf('$'))) {  // a lambda's or nested class's outer classes too
          if (classes.contains(n)) return true;
          if (n.lastIndexOf('$') <= 0) break;
        }
      }
      return false;
    }
  }

  /**
   * Everything reachable from the Application's fields, its class's statics, its lifecycle and component callbacks and
   * [startup], through the app's own objects and the JDK's containers; null when that is too much to walk. No app code
   * runs: fields are read.
   */
  private static Held heldBy(Application app, List<Object> startup) {
    if (app == null) return null;
    Set<Object> seen = Collections.newSetFromMap(new IdentityHashMap<>());
    ArrayDeque<Object> queue = new ArrayDeque<>();
    seen.add(app);
    visitFields(app, queue, seen);
    for (Class<?> c = app.getClass(); c != null && AppCallbacks.fromApk(c); c = c.getSuperclass()) {
      for (Field f : statics(c)) visit(read(f, null), queue, seen);
    }
    for (Object o : AppCallbacks.registered(app)) visit(o, queue, seen);
    for (Object o : startup) visit(o, queue, seen);
    while (!queue.isEmpty()) {
      if (seen.size() > MAX_WALK) return null;
      expand(queue.poll(), queue, seen);
    }
    Set<String> classes = new java.util.HashSet<>();
    for (Object o : seen) {
      for (Class<?> c = o.getClass(); c != null && AppCallbacks.fromApk(c); c = c.getSuperclass()) {
        if (!isLibrary(c.getName())) classes.add(c.getName());
      }
    }
    return new Held(seen, classes);
  }

  private static boolean isLibrary(String c) {
    return c.startsWith("androidx.") || c.startsWith("kotlin.") || c.startsWith("kotlinx.") || c.startsWith("org.junit.");
  }

  private static void expand(Object o, ArrayDeque<Object> queue, Set<Object> seen) {
    Class<?> c = o.getClass();
    if (c.isArray()) {
      if (o instanceof Object[] a) for (Object v : a) visit(v, queue, seen);
    } else if (c.getName().startsWith("java.")) {
      try {
        if (o instanceof Map<?, ?> m) {
          for (Map.Entry<?, ?> e : m.entrySet()) {
            visit(e.getKey(), queue, seen);
            visit(e.getValue(), queue, seen);
          }
        } else if (o instanceof Collection<?> all) {
          for (Object v : all) visit(v, queue, seen);
        } else if (o instanceof AtomicReference<?> r) {
          visit(r.get(), queue, seen);
        }
      } catch (RuntimeException e) {
        // changed by another thread meanwhile: what was read of it stands
      }
    } else {
      visitFields(o, queue, seen);
    }
  }

  private static void visitFields(Object o, ArrayDeque<Object> queue, Set<Object> seen) {
    for (Class<?> c = o.getClass(); c != null && AppCallbacks.fromApk(c); c = c.getSuperclass()) {
      for (Field f : fields(c)) visit(read(f, o), queue, seen);
    }
  }

  private static void visit(Object v, ArrayDeque<Object> queue, Set<Object> seen) {
    if (v == null || isPlain(v) || v instanceof Activity || v instanceof android.view.View) return;
    if (seen.add(v)) queue.add(v);
  }

  /**
   * What a callback captures that can tell whose it is: the app's objects and containers, not values, contexts, the
   * framework's managers and handlers, Kotlin objects or coroutine dispatchers, which anyone may share.
   */
  private static List<Object> captured(Object o, Application app) {
    List<Object> out = new ArrayList<>();
    for (Class<?> c = o.getClass(); c != null && AppCallbacks.fromApk(c); c = c.getSuperclass()) {
      for (Field f : fields(c)) {
        Object v = read(f, o);
        if (v == null || v == app || isPlain(v) || v instanceof Context || isKotlinObject(v) || isDispatcher(v)) continue;
        if (AppCallbacks.fromApk(v.getClass()) || v.getClass().isArray() || v.getClass().getName().startsWith("java.")) out.add(v);
      }
    }
    return out;
  }

  private static boolean isDispatcher(Object v) {
    for (Class<?> c = v.getClass(); c != null; c = c.getSuperclass()) {
      if (c.getName().equals("kotlinx.coroutines.CoroutineDispatcher")) return true;
    }
    return false;
  }

  private static boolean isPlain(Object v) {
    return v instanceof String || v instanceof Number && v.getClass().getName().startsWith("java.lang.") || v instanceof Boolean
        || v instanceof Character || v instanceof Class || v instanceof Enum || v instanceof Thread || v instanceof ClassLoader
        || v instanceof java.lang.ref.Reference;
  }

  private static boolean isKotlinObject(Object v) {
    for (Field f : statics(v.getClass())) if (f.getName().equals("INSTANCE") && read(f, null) == v) return true;
    return false;
  }

  private static final Map<Class<?>, List<Field>[]> FIELDS = new HashMap<>();

  private static List<Field> fields(Class<?> c) {
    return split(c)[0];
  }

  private static List<Field> statics(Class<?> c) {
    return split(c)[1];
  }

  /** The class's own reference fields: [instance, static]. */
  @SuppressWarnings("unchecked")
  private static List<Field>[] split(Class<?> c) {
    List<Field>[] known = FIELDS.get(c);
    if (known != null) return known;
    List<Field>[] out = new List[] {new ArrayList<>(), new ArrayList<>()};
    if (AppCallbacks.fromApk(c)) {
      try {
        for (Field f : c.getDeclaredFields()) {
          if (f.getType().isPrimitive()) continue;
          f.setAccessible(true);
          out[Modifier.isStatic(f.getModifiers()) ? 1 : 0].add(f);
        }
      } catch (RuntimeException | LinkageError e) {
        // a field of a class the APK lacks: nothing to read there
      }
    }
    FIELDS.put(c, out);
    return out;
  }

  private static Object read(Field f, Object o) {
    try {
      return f.get(o);
    } catch (IllegalAccessException | RuntimeException | LinkageError e) {  // LinkageError: a static of a class that cannot initialize
      return null;
    }
  }

  // ---- saying who

  /** The run's last test is over: what its tests left registered, when that is at least half of what Android allows. */
  static void runEnded() {
    if (!ON) return;
    synchronized (ENTRIES) {
      for (Kind kind : Kind.values()) {
        List<Entry> all = entries(kind);
        all.removeIf(e -> !e.ended);
        int left = all.size() + SUSPECTS.getOrDefault(kind, List.of()).size();
        if (left >= kind.max / 2 || (MODE.equals("report") && left > 0)) System.err.println(report(kind, all));
      }
    }
  }

  private static final StackWalker WALKER = StackWalker.getInstance(StackWalker.Option.RETAIN_CLASS_REFERENCE);

  /**
   * The site to name is the innermost frame outside the AndroidX and Kotlin libraries, else the innermost; the caller is
   * the innermost but for ContextCompat's, so that a library which registers on its own account is the caller itself.
   */
  private static Where where() {
    return WALKER.walk(frames -> {
      String first = null, site = null, by = null;
      Set<String> classes = new java.util.LinkedHashSet<>();
      for (StackWalker.StackFrame f : (Iterable<StackWalker.StackFrame>) frames::iterator) {
        if (!AppCallbacks.fromApk(f.getDeclaringClass())) continue;
        String c = f.getClassName();
        if (by == null && !c.startsWith("androidx.core.content.ContextCompat")) by = c;
        if (first == null) first = f.toStackTraceElement().toString();
        if (isLibrary(c)) continue;
        if (site == null) site = f.toStackTraceElement().toString();
        classes.add(c);
      }
      return new Where(site != null ? site : first != null ? first : "the framework", by, classes);
    });
  }

  private static String report(Kind kind, List<Entry> all) {
    long earlier = all.stream().filter(e -> e.ended).count();
    StringBuilder b = new StringBuilder("[apksim] system limits: the app has ").append(all.size()).append(' ').append(kind.what)
        .append(" registered (Android allows ").append(kind.max).append(')');
    if (earlier > 0) b.append("; ").append(earlier).append(" were left by earlier tests of this process, as they add up on a device");
    if (!all.isEmpty()) {
      b.append(". Registered from:");
      sites(all, b);
    }
    List<Entry> suspects = SUSPECTS.getOrDefault(kind, List.of());
    if (!suspects.isEmpty()) {
      b.append("\n[apksim]   ").append(suspects.size()).append(suspects.size() == kind.max ? " or more" : "")
          .append(" left by the app's code in earlier tests are not counted: a device would have them all if they were leaked, or")
          .append(" one test's if they are an app-wide object's (--jvm -Dapksim.systemLimits=strict counts them). Registered from:");
      sites(suspects, b);
    }
    return b.toString();
  }

  private static void sites(List<Entry> all, StringBuilder b) {
    Map<String, List<Entry>> sites = new LinkedHashMap<>();
    for (Entry e : all) sites.computeIfAbsent(e.where.site, s -> new ArrayList<>()).add(e);
    sites.entrySet().stream().sorted((x, y) -> y.getValue().size() - x.getValue().size()).limit(5).forEach(s -> {
      Entry first = s.getValue().get(0);
      b.append("\n[apksim]   ").append(s.getValue().size()).append("x ").append(s.getKey());
      if (first.test != null) b.append(" (first in ").append(first.test).append(')');
    });
    if (sites.size() > 5) b.append("\n[apksim]   and ").append(sites.size() - 5).append(" more places");
  }
}
