package dev.apksim.health;

import android.app.Application;
import android.health.connect.aidl.IHealthConnectService;
import android.health.connect.datatypes.Record;
import android.health.connect.internal.datatypes.RecordInternal;
import android.health.connect.internal.datatypes.utils.HealthConnectMappings;
import dev.apksim.Answers;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Iterator;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import org.robolectric.shadows.ShadowServiceManager;

/**
 * Health Connect (docs/health-connect.md): the platform service the framework's HealthConnectManager talks to
 * ({@link HealthService}), its records ({@link Store}), the launch's seeds ({@code --health FILE|PRESET}, {@link Seeds})
 * and the {@code health} command. On API 34 and later AndroidX's HealthConnectClient uses that manager, which it finds
 * with {@code getSystemService("healthconnect")}: without a service published under that name the answer was null,
 * {@code getSdkStatus} said SDK_UNAVAILABLE and apps hid what they read from it.
 *
 * <p>A running instance keeps the records with its data slot ({@code <slot>.device/health.store}), as a device keeps
 * them outside the app's data; a test run starts every test with an empty store and the launch's seeds. Seeds are the
 * records of their own data origin ({@code dev.apksim.health} unless the file names one), replaced at every launch that
 * passes {@code --health}, so a week preset follows the clock; records apps or {@code health add} wrote stay.
 *
 * <p>References framework classes only (android.health.connect), never AndroidX's, so an app without the client
 * library pays nothing but the service's registration.
 */
public final class Health {
  /** The name the framework's HealthServicesInitializer looks the service up by. */
  static final String SERVICE = "healthconnect";
  static final String SEED_ORIGIN = "dev.apksim.health";
  private static final String FILE = "health.store";

  private static Health instance;

  final Object lock = new Object();
  /** The records: read through {@link #store()}, which reads the slot's file on first use. */
  private final Store store = new Store();
  /** Only a ready store can replace the slot's file. A failed read blocks access until the next reset. */
  private enum Load { UNREAD, READY, FAILED }
  private Load load = Load.READY;
  /** The service's binder interface, made at the app's first getSystemService("healthconnect") ({@link #publish}). */
  private IHealthConnectService binder;

  synchronized IHealthConnectService binder() {
    if (binder == null) binder = new HealthService(this).binder();
    return binder;
  }
  private final Map<String, Integer> calls = new TreeMap<>();
  private ExecutorService answers;
  private ExecutorService writer;
  private Path file;
  /** The store changed since it was last written; a write is queued while [writeQueued]. */
  private boolean dirty, writeQueued;
  private java.util.function.Supplier<String> tmpTag = () -> String.valueOf(ProcessHandle.current().pid());
  /** Seeds made for a spec at a minute of the app's clock: a test run seeds every test again. */
  private static final Map<String, List<byte[]>> SEED_CACHE = new java.util.HashMap<>();
  private static final Map<String, List<Integer>> SEED_TYPES = new java.util.HashMap<>();

  private Health() {}

  private static synchronized Health get() {
    if (instance == null) instance = new Health();
    return instance;
  }

  /**
   * Before every Application.onCreate (DeviceIdentity: running instances, a standby's warm-up and each test's setup):
   * publishes the service (Robolectric's ServiceManager forgets it between tests), then the store: the slot's file in a
   * running instance ([deviceDir], else none), with this launch's --health seeds in place of the last ones; in a test
   * run, the seeds alone.
   */
  public static void reset(Application app, Path deviceDir, java.util.function.Supplier<String> tmpTag) {
    dev.apksim.LazyBinderServices.markHealthInitialized();
    Health h = get();
    h.tmpTag = tmpTag;
    h.publish();
    synchronized (h.lock) {
      h.flushLocked();  // the last slot's pending write, before the store is replaced
      h.calls.clear();
      h.store.clear();
      h.dirty = false;
      h.file = deviceDir == null ? null : deviceDir.resolve(FILE);
      // Read when something first asks (the app's first call, the health command, --health below): parsing a store of
      // a week's records is ~85 ms of a launch without the AOT cache, which an app that never asks need not pay.
      h.load = h.file == null ? Load.READY : Load.UNREAD;
      List<String> seeds = new ArrayList<>();
      for (int i = 0; System.getProperty("apksim.health." + i) != null; i++) seeds.add(System.getProperty("apksim.health." + i));
      if (!seeds.isEmpty()) {
        long now = h.now();
        // Seeds have ids derived from what they hold (Seeds.toInternal), so a launch that seeds the same records again
        // changes nothing: only seeds that are new or gone show up as changes (a week preset moves on a day at a time).
        java.util.Map<String, RecordInternal<?>> fresh = new java.util.LinkedHashMap<>();
        for (String s : seeds) {
          // A seed that does not load is a bad launch option: the caller ends a running instance with exit 2, and in a
          // test run every test's setup fails, rather than a launch going on with no records.
          for (RecordInternal<?> r : seeded(s, now)) fresh.put(r.getUuid().toString(), r);
        }
        List<String> gone = new ArrayList<>();
        for (Store.Entry e : h.store().records.values()) {
          if (e.seed && !fresh.containsKey(e.record.getUuid().toString())) gone.add(e.record.getUuid().toString());
        }
        boolean changed = !gone.isEmpty();
        for (String id : gone) h.store.delete(id, now);
        for (RecordInternal<?> r : fresh.values()) {
          Store.Entry old = h.store.records.get(r.getUuid().toString());
          if (old != null && old.seed) {
            r.setLastModifiedTime(old.record.getLastModifiedTime());
            if (java.util.Arrays.equals(Store.toBytes(old.record), Store.toBytes(r))) continue;
          }
          h.store.put(r, true, now);
          changed = true;
        }
        if (changed) h.changed();
      }
    }
  }

  /**
   * Publishes "healthconnect" in Robolectric's ServiceManager. The interface is a Proxy of the 60-method
   * IHealthConnectService, whose making loads every Health Connect parcel and callback class (~60 ms of a cold launch),
   * so it is made only when the framework asks the binder for it: the published binder is a {@link LazyBinder}, set
   * as the service's binder, and an app that never asks for Health Connect pays for neither. If Robolectric's
   * ServiceManager is not as expected, the interface is made now instead.
   */
  private void publish() {
    try {
      ShadowServiceManager.addBinderService(SERVICE, IHealthConnectService.class, (android.os.IInterface) null);
      java.lang.reflect.Field services = ShadowServiceManager.class.getDeclaredField("binderServices");
      services.setAccessible(true);
      Object entry = ((Map<?, ?>) services.get(null)).get(SERVICE);
      java.lang.reflect.Field cached = entry.getClass().getDeclaredField("cachedBinder");
      cached.setAccessible(true);
      cached.set(entry, new LazyBinder(this));
    } catch (ReflectiveOperationException | RuntimeException e) {
      ShadowServiceManager.addBinderService(SERVICE, IHealthConnectService.class, binder());
    }
  }

  /** The published binder: answers IHealthConnectService.Stub.asInterface with the service, made on that first call. */
  private static final class LazyBinder extends android.os.Binder {
    private final Health health;

    LazyBinder(Health health) {
      this.health = health;
    }

    @Override
    public android.os.IInterface queryLocalInterface(String descriptor) {
      return IHealthConnectService.DESCRIPTOR.equals(descriptor) ? health.binder() : super.queryLocalInterface(descriptor);
    }
  }

  /** [spec]'s records at [now], made once per spec and minute of the app's clock and copied for each use. */
  private static List<RecordInternal<?>> seeded(String spec, long now) {
    String key = spec + "@" + now / 60_000;
    List<byte[]> bytes;
    List<Integer> types;
    synchronized (SEED_CACHE) {
      bytes = SEED_CACHE.get(key);
      types = SEED_TYPES.get(key);
    }
    if (bytes == null) {
      List<RecordInternal<?>> rs;
      try {
        rs = Seeds.load(spec, now);
      } catch (Exception e) {
        throw new IllegalArgumentException("--health " + spec + ": " + e.getMessage(), e);
      }
      bytes = new ArrayList<>();
      types = new ArrayList<>();
      for (RecordInternal<?> r : rs) {
        bytes.add(Store.toBytes(r));
        types.add(r.getRecordType());
      }
      synchronized (SEED_CACHE) {
        SEED_CACHE.clear();
        SEED_CACHE.put(key, bytes);
        SEED_TYPES.clear();
        SEED_TYPES.put(key, types);
      }
    }
    List<RecordInternal<?>> out = new ArrayList<>(bytes.size());
    for (int i = 0; i < bytes.size(); i++) out.add(Store.fromBytes(bytes.get(i)));
    return out;
  }

  /** The store, the slot's file read into it on first use (under [lock]). */
  Store store() {
    if (load == Load.UNREAD) {
      try {
        readSlot();
        load = Load.READY;
      } catch (IOException | RuntimeException e) {
        store.clear();  // even a failure at the end of the change log must expose no partial records
        load = Load.FAILED;
        System.err.println("[apksim] health: could not read " + FILE + ": " + e);
      }
    }
    if (load == Load.FAILED) throw new IllegalStateException("could not read " + FILE + "; relaunch to retry");
    return store;
  }

  private void readSlot() throws IOException {
    // isRegularFile alone also returns false when the lookup failed. Only a missing file starts empty.
    if (Files.notExists(file, LinkOption.NOFOLLOW_LINKS)) return;
    if (!Files.isRegularFile(file, LinkOption.NOFOLLOW_LINKS)) throw new IOException("not a regular file");
    try (InputStream in = Files.newInputStream(file, LinkOption.NOFOLLOW_LINKS)) {
      store.read(in);
    }
  }

  /** The wall clock the app sees (SimClock: --clock and the clock command move it). */
  long now() {
    return dev.apksim.SimClock.currentTimeMillis();
  }

  void count(String method) {
    synchronized (lock) {
      calls.merge(method, 1, Integer::sum);
    }
  }

  interface Call {
    void run() throws Exception;
  }

  /** Sends an answer to the app's callback from the binder thread, in the order answers were decided. */
  void answer(Call c) {
    ExecutorService a;
    synchronized (this) {
      if (answers == null) {
        answers = Executors.newSingleThreadExecutor(r -> {
          Thread t = new Thread(r, "apksim-health-binder");
          t.setDaemon(true);
          return t;
        });
      }
      a = answers;
    }
    a.execute(() -> {
      try {
        c.run();
      } catch (Throwable t) {
        // A oneway call's callback that throws on a device is the app's problem in its own process: there, the
        // manager's callback hands results to the app's executor, so what throws here is the framework's (logged).
        System.err.println("[apksim] health: answering a call failed: " + t);
      }
    });
  }

  /**
   * The store changed (under [lock]): written to the slot's file, when there is one, by {@code apksim-health-store}, not
   * the caller (changes made meanwhile go in the same write), and at once by {@link #flush} on the way out.
   */
  void changed() {
    // An empty batch (including a binder insert or update) may never have called store().
    if (file == null || load != Load.READY) return;
    dirty = true;
    if (writeQueued) return;
    writeQueued = true;
    synchronized (this) {
      if (writer == null) {
        writer = Executors.newSingleThreadExecutor(r -> {
          Thread t = new Thread(r, "apksim-health-store");
          t.setDaemon(true);
          return t;
        });
      }
    }
    writer.execute(() -> {
      synchronized (lock) {
        writeQueued = false;
        flushLocked();
      }
    });
  }

  /** Writes the store if it changed (SlotDevice.flush: every way a running instance ends, and a checkpoint). */
  public static void flush() {
    Health h;
    synchronized (Health.class) {
      h = instance;
    }
    if (h == null) return;
    synchronized (h.lock) {
      h.flushLocked();
    }
  }

  /** Beside the file, then moved over it. */
  private void flushLocked() {
    if (!dirty || file == null) return;
    dirty = false;
    try {
      Path tmp = file.resolveSibling(FILE + tmpTag.get());
      try (OutputStream out = Files.newOutputStream(tmp)) {
        store.write(out);
      }
      Files.move(tmp, file, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
    } catch (IOException | RuntimeException e) {
      System.err.println("[apksim] health: could not save: " + e);
    }
  }

  String appName(String pkg) {
    Application app = org.robolectric.RuntimeEnvironment.getApplication();
    if (app != null && pkg.equals(app.getPackageName())) {
      try {
        return String.valueOf(app.getApplicationInfo().loadLabel(app.getPackageManager()));
      } catch (RuntimeException e) {
        return pkg;
      }
    }
    return SEED_ORIGIN.equals(pkg) ? "apksim" : pkg;
  }

  void setGranted(String permission, boolean on) {
    Application app = org.robolectric.RuntimeEnvironment.getApplication();
    if (on) {
      org.robolectric.Shadows.shadowOf(app).grantPermissions(permission);
    } else {
      org.robolectric.Shadows.shadowOf(app).denyPermissions(permission);
    }
  }

  // ---------------------------------------------------------------- the health command

  /**
   * {@code health}: records per type, the app's health permissions, calls made; {@code health add FILE|PRESET|JSON};
   * {@code health clear [TYPE]}; {@code health types}.
   */
  public static String command(String[] a) {
    dev.apksim.LazyBinderServices.ensureHealth();
    Health h = get();
    String op = a.length > 1 ? a[1] : "";
    try {
      switch (op) {
        case "" -> {
          return h.status();
        }
        case "add" -> {
          if (a.length < 3) return Answers.failed("usage: health add FILE|PRESET|JSON (presets: " + Seeds.PRESETS + ")");
          String spec = String.join(" ", Arrays.copyOfRange(a, 2, a.length));
          synchronized (h.lock) {
            long now = h.now();
            List<RecordInternal<?>> rs = Seeds.load(spec, now);
            for (RecordInternal<?> r : rs) h.store().put(r, false, now);
            if (!rs.isEmpty()) h.changed();
            return "ok (" + rs.size() + " records)";
          }
        }
        case "clear" -> {
          synchronized (h.lock) {
            Integer type = a.length > 2 ? Seeds.typeId(a[2]) : null;
            if (a.length > 2 && type == null) return Answers.failed("error: unknown record type " + a[2] + " (health types lists them)");
            long now = h.now();
            List<String> ids = new ArrayList<>();
            for (Store.Entry e : h.store().records.values()) {
              if (type == null || e.record.getRecordType() == type) ids.add(e.record.getUuid().toString());
            }
            for (String id : ids) h.store().delete(id, now);
            h.changed();
            return "ok (" + ids.size() + " removed)";
          }
        }
        case "list" -> {
          // health list TYPE: each record's start (an instant record's time) and id, by start. Seeds' ids come from
          // their content, so two lists agree exactly where the records are the same.
          if (a.length < 3) return Answers.failed("usage: health list TYPE");
          Integer type = Seeds.typeId(a[2]);
          if (type == null) return Answers.failed("error: unknown record type " + a[2] + " (health types lists them)");
          synchronized (h.lock) {
            List<String> out = new ArrayList<>();
            for (Store.Entry e : h.store().records.values()) {
              if (e.record.getRecordType() != type) continue;
              out.add(java.time.Instant.ofEpochMilli(HealthService.startMillis(e.record)) + " " + e.record.getUuid()
                  + (e.seed ? " seed" : ""));
            }
            out.sort(null);
            return out.size() + " records" + (out.isEmpty() ? "" : "; " + String.join("; ", out));
          }
        }
        case "types" -> {
          List<String> names = new ArrayList<>();
          for (Class<? extends Record> c : HealthConnectMappings.getInstance().getRecordIdToExternalRecordClassMap().values()) {
            names.add(Seeds.name(c));
          }
          names.sort(null);
          return String.join(" ", names);
        }
        default -> {
          return Answers.failed("usage: health [add FILE|PRESET|JSON | clear [TYPE] | list TYPE | types]");
        }
      }
    } catch (Exception e) {
      return Answers.failed("error: " + e.getMessage());
    }
  }

  private String status() {
    synchronized (lock) {
      Map<String, Integer> perType = new TreeMap<>();
      Map<Integer, Class<? extends Record>> classes = HealthConnectMappings.getInstance().getRecordIdToExternalRecordClassMap();
      for (Store.Entry e : store().records.values()) {
        Class<? extends Record> c = classes.get(e.record.getRecordType());
        perType.merge(c == null ? "type" + e.record.getRecordType() : Seeds.name(c), 1, Integer::sum);
      }
      StringBuilder b = new StringBuilder("records: ");
      if (perType.isEmpty()) b.append("none");
      for (Iterator<Map.Entry<String, Integer>> it = perType.entrySet().iterator(); it.hasNext(); ) {
        Map.Entry<String, Integer> e = it.next();
        b.append(e.getKey()).append(' ').append(e.getValue()).append(it.hasNext() ? ", " : "");
      }
      List<String> granted = new ArrayList<>(), denied = new ArrayList<>();
      for (String p : HealthService.requestedHealthPermissions()) {
        (HealthService.granted(p) ? granted : denied).add(p.substring("android.permission.health.".length()));
      }
      b.append("; granted: ").append(granted.isEmpty() ? "none" : String.join(" ", granted));
      b.append("; not granted: ").append(denied.isEmpty() ? "none" : String.join(" ", denied));
      b.append("; calls: ");
      if (calls.isEmpty()) b.append("none");
      List<String> cs = new ArrayList<>();
      calls.forEach((k, v) -> cs.add(k + " " + v));
      b.append(String.join(", ", cs));
      return b.toString();
    }
  }
}
