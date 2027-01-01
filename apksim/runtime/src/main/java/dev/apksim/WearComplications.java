package dev.apksim;

import android.app.Application;
import android.app.PendingIntent;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.content.pm.ServiceInfo;
import android.content.res.Resources;
import android.os.Binder;
import android.os.Bundle;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.OutcomeReceiver;
import android.os.Parcel;
import android.os.Parcelable;
import com.google.wear.services.complications.ActiveComplicationConfig;
import com.google.wear.services.complications.ComplicationData;
import com.google.wear.services.complications.ComplicationSlotConfig;
import com.google.wear.services.complications.ComplicationsManager;
import java.lang.reflect.InvocationTargetException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.WeakHashMap;
import java.util.concurrent.Executor;
import java.util.stream.Collectors;

/**
 * Wear OS complications: the `complication` control command. On a watch the system binds an app's
 * {@code ComplicationDataSourceService} for a watch face, tells it which slot it fills and with what type of data, and asks
 * for that data. Here the command is the watch face: the answer is text, and there is nothing to draw.
 *
 * <p>The AIDL is spoken in parcels, as R8 renames an app's copy of it, and so is the data, a type and a Bundle whose
 * keys are the same in androidx and in the older com.google.android.support:wearable. Only a text is asked of the app's own
 * {@code ComplicationText}, which knows how to count down. Nothing here is loaded before the command is used.
 * docs/internals/wear-complications.md.
 */
final class WearComplications {
  private static final String PACKAGE = "android.support.wearable.complications.";
  private static final String ACTION = PACKAGE + "ACTION_COMPLICATION_UPDATE_REQUEST";
  private static final String PROVIDER = PACKAGE + "IComplicationProvider";
  private static final String MANAGER = PACKAGE + "IComplicationManager";
  private static final int ON_UPDATE = 1, ON_DEACTIVATED = 2, ON_ACTIVATED = 3;  // IComplicationProvider's transactions
  private static final int UPDATE_DATA = 1;  // IComplicationManager's
  private static final int NO_DATA = 10;

  /** How long a source has to answer: "around 20 seconds" in the documentation of onComplicationRequest. */
  private static final long ANSWER_MS = 20_000;
  /** The shortest UPDATE_PERIOD_SECONDS a watch keeps to, whatever a source declares. */
  private static final int SHORTEST_PERIOD_S = 300;

  /** The types a source can be asked for, by their names in its manifest, and their numbers in the parcels. */
  private static final Map<String, Integer> TYPES = new LinkedHashMap<>();

  static {
    TYPES.put("SHORT_TEXT", 3);
    TYPES.put("LONG_TEXT", 4);
    TYPES.put("RANGED_VALUE", 5);
    TYPES.put("ICON", 6);
    TYPES.put("SMALL_IMAGE", 7);
    TYPES.put("LARGE_IMAGE", 8);
    TYPES.put("GOAL_PROGRESS", 13);
    TYPES.put("WEIGHTED_ELEMENTS", 14);
  }

  /** A ComplicationData as it is in a parcel: its number among the types, and its fields. */
  record Data(int type, Bundle fields) {}

  /** D as a parcel has it, its texts made by the ComplicationText that LOADER has. */
  static Data data(ComplicationData d, ClassLoader loader) {
    return new Data(d.getType(), d.toWire(text -> {
      Parcel p = Parcel.obtain();
      try {
        p.writeBundle(text);
        p.setDataPosition(0);
        return (Parcelable) ((Parcelable.Creator<?>) Class.forName(PACKAGE + "ComplicationText", true, loader)
            .getField("CREATOR").get(null)).createFromParcel(p);
      } catch (ReflectiveOperationException e) {
        throw new IllegalStateException(e);
      } finally {
        p.recycle();
      }
    }));
  }

  private static int nextId = 1;
  /** The complication that the command shows, or null. */
  private static Active current;
  /** Every active one: that, and those on the watch face ({@link WearWatchFaces}). Main thread. */
  private static final List<Active> ACTIVE = new ArrayList<>();

  /**
   * What each of the app's managers was told is active, by id. An update has the id only, which is the slot's: this says which source it is for.
   * Main thread.
   */
  private static final Map<ComplicationsManager, Map<Integer, Told>> TOLD = new WeakHashMap<>();

  private record Told(ComponentName source, String type) {}

  private WearComplications() {}

  /** SHOW brings the app back if it is hidden, as after `home`. */
  static String command(Application app, Runnable show, String[] a) {
    String sub = a.length > 1 ? a[1] : "status";
    if (a.length > (sub.equals("show") ? 4 : 2)) return usage();
    switch (sub) {
      case "list" -> {
        List<ServiceInfo> sources = sources(app);
        if (sources.isEmpty()) return "complications: none (no service with an intent filter for " + ACTION + ")";
        StringBuilder b = new StringBuilder("complications:");
        for (ServiceInfo s : sources) {
          b.append(b.charAt(b.length() - 1) == ':' ? " " : "; ").append(name(s).flattenToShortString())
              .append(' ').append(quoted(s.loadLabel(app.getPackageManager()))).append(' ').append(String.join(",", types(s)));
        }
        return b.toString();
      }
      case "show" -> {
        if (a.length < 3) return usage();
        ServiceInfo source;
        String type;
        try {
          source = find(app, a[2]);
          type = type(source, a.length > 3 ? a[3] : null);
        } catch (IllegalArgumentException e) {
          return Answers.failed("error: " + e.getMessage());
        }
        if (current != null) current.end();
        current = activate(app, source, type, newId(), null);
        return "ok " + current.name.flattenToShortString() + " " + type;
      }
      case "status" -> {
        return current == null ? "no complication" : current.status();
      }
      case "refresh", "tap", "remove" -> {
        if (current == null) return Answers.failed("error: no complication is active (complication show COMPONENT [TYPE])");
        return switch (sub) {
          case "refresh" -> current.refresh();
          case "tap" -> current.tap(show);
          default -> {
            current.end();
            current = null;
            yield "ok";
          }
        };
      }
      default -> {
        return usage();
      }
    }
  }

  /**
   * The system's side of {@code ComplicationDataSourceUpdateRequester}: up to Android 15 a broadcast to the watch's own
   * app, after that the Wear SDK, through which the library asks its source itself and hands over the data. From the first
   * `show` on; before it an app is told that none of its complications is active.
   */
  private static void answerUpdateRequests() {
    if (RemoteBroadcasts.systemApp != null) return;
    Handler main = new Handler(Looper.getMainLooper());
    RemoteBroadcasts.systemApp = i -> {
      String action = i.getAction();
      boolean all = (PACKAGE + "ACTION_REQUEST_UPDATE_ALL").equals(action);
      if (!all && !(PACKAGE + "ACTION_REQUEST_UPDATE").equals(action)) return;
      ComponentName source = i.getParcelableExtra(PACKAGE + "EXTRA_PROVIDER_COMPONENT");
      int[] ids = i.getIntArrayExtra(PACKAGE + "EXTRA_COMPLICATION_IDS");
      main.post(() -> {
        for (Active a : ACTIVE) {
          if (!a.name.equals(source)) continue;
          if (all || ids != null && Arrays.stream(ids).anyMatch(id -> id == a.id)) a.updateRequested();
        }
      });
    };
    ComplicationsManager.setHost(new ComplicationsManager.Host() {
      @Override
      public void active(ComplicationsManager by, Executor executor, OutcomeReceiver<List<ActiveComplicationConfig>, Throwable> receiver) {
        main.post(() -> {
          TOLD.put(by, ACTIVE.stream().collect(Collectors.toMap(a -> a.id, a -> new Told(a.name, a.type))));
          List<ActiveComplicationConfig> active = ACTIVE.stream()
              .map(a -> new ActiveComplicationConfig(new ComplicationSlotConfig(a.id, a.name, TYPES.get(a.type)))).toList();
          executor.execute(() -> receiver.onResult(active));
        });
      }

      @Override
      public void update(ComplicationsManager by, int id, ComplicationData data, Executor executor, OutcomeReceiver<Void, Throwable> receiver) {
        main.post(() -> {
          Active to = null;
          for (Active a : ACTIVE) if (a.id == id) to = a;
          // The answer of a source that was replaced meanwhile is not for the one that has the slot now. A manager that was not told of the id names no source.
          Told told = TOLD.getOrDefault(by, Map.of()).get(id);
          if (told != null && to != null && !told.equals(new Told(to.name, to.type))) to = null;
          Throwable refused = to == null ? ComplicationsManager.notActive(id) : to.updated(data);
          executor.execute(() -> {
            if (refused == null) receiver.onResult(null);
            else receiver.onError(refused);
          });
        });
      }
    });
  }

  /** For a slot that has had none: what the sources know it by. */
  static int newId() {
    return nextId++;
  }

  private static Active activate(Application app, ServiceInfo source, String type, int id, Runnable changed) {
    Active a = new Active(app, source, type, id, changed);
    ACTIVE.add(a);
    answerUpdateRequests();
    a.bind();
    return a;
  }

  /**
   * SOURCE, named as for `complication show` or one of the watch's own, for a slot of the watch face that takes ACCEPTED, the numbers of types in the slot's
   * own order: with TYPE, or the first of them the source has. ID is the slot's, whatever is in it ({@link #newId}). CHANGED runs when it has data. Throws IllegalArgumentException.
   */
  static Filled forSlot(Application app, String source, String type, int[] accepted, int id, Runnable changed) {
    String fits = typeForSlot(app, source, type, accepted);
    if (WearSystemComplications.has(source)) return WearSystemComplications.fill(app, source, fits, changed);
    return activate(app, find(app, source), fits, id, changed);
  }

  /** The type that {@link #forSlot} would ask SOURCE for. Throws as it does, and asks for nothing. */
  static String typeForSlot(Application app, String source, String type, int[] accepted) {
    if (WearSystemComplications.has(source)) return WearSystemComplications.typeForSlot(source, type, accepted);
    ServiceInfo s;
    try {
      s = find(app, source);
    } catch (IllegalArgumentException e) {
      throw new IllegalArgumentException(e.getMessage() + "; the watch has " + WearSystemComplications.list());
    }
    return fitting(name(s).flattenToShortString(), types(s), type == null ? null : type(s, type), accepted);
  }

  /** TYPE if a slot that takes ACCEPTED does, or without one the first of those that SOURCE, which has the types HAS, can give. */
  static String fitting(String source, List<String> has, String type, int[] accepted) {
    List<String> takes = List.of(typeNames(accepted).split(","));
    if (type != null) {
      if (takes.contains(type)) return type;
      throw new IllegalArgumentException("the slot does not take " + type + ", but " + String.join(", ", takes));
    }
    for (String t : takes) if (has.contains(t)) return t;
    throw new IllegalArgumentException("the slot takes " + String.join(", ", takes) + ", and " + source + " has " + String.join(", ", has));
  }

  static int typeNumber(String name) {
    return TYPES.get(name);
  }

  /** The names of the types with these numbers. */
  static String typeNames(int[] numbers) {
    StringBuilder b = new StringBuilder();
    for (int number : numbers) TYPES.forEach((name, n) -> {
      if (n == number) b.append(b.length() == 0 ? "" : ",").append(name);
    });
    return b.toString();
  }

  private static String usage() {
    return Answers.failed("usage: complication [status | list | show COMPONENT [TYPE] | refresh | tap | remove]");
  }

  private static List<ServiceInfo> sources(Application app) {
    List<ServiceInfo> out = new ArrayList<>();
    for (ResolveInfo r : app.getPackageManager().queryIntentServices(
        new Intent(ACTION).setPackage(app.getPackageName()), PackageManager.GET_META_DATA)) {
      out.add(r.serviceInfo);
    }
    return out;
  }

  private static ComponentName name(ServiceInfo s) {
    return new ComponentName(s.packageName, s.name);
  }

  /** The types S declares, in its order. */
  private static List<String> types(ServiceInfo s) {
    List<String> out = new ArrayList<>();
    String declared = s.metaData == null ? null : s.metaData.getString(PACKAGE + "SUPPORTED_TYPES");
    if (declared == null) return out;
    for (String t : declared.split(",")) if (!t.isBlank()) out.add(t.trim().toUpperCase(Locale.ROOT));
    return out;
  }

  /** The type ASKED for, or the first the source declares. A watch asks for no other: the user is not offered it. */
  private static String type(ServiceInfo s, String asked) {
    List<String> declared = types(s);
    declared.retainAll(TYPES.keySet());
    if (declared.isEmpty()) {
      throw new IllegalArgumentException(name(s).flattenToShortString() + " declares no type in its " + PACKAGE + "SUPPORTED_TYPES");
    }
    if (asked == null) return declared.get(0);
    String type = asked.toUpperCase(Locale.ROOT);
    if (declared.contains(type)) return type;
    throw new IllegalArgumentException(name(s).flattenToShortString() + " has no " + type + "; it declares " + String.join(", ", declared));
  }

  /** The whole name of the app's source ASKED, as `complication show` takes one. Throws IllegalArgumentException. */
  static ComponentName named(Application app, String asked) {
    return name(find(app, asked));
  }

  /** COMPONENT as `tile show` takes one: PKG/.Source, .Source, a full class name, or a simple name only one source has. */
  private static ServiceInfo find(Application app, String asked) {
    String pkg = app.getPackageName();
    String wanted = asked.startsWith(pkg + "/") ? asked.substring(pkg.length() + 1) : asked;
    if (wanted.startsWith(".")) wanted = pkg + wanted;
    List<ServiceInfo> simple = new ArrayList<>();
    List<String> all = new ArrayList<>();
    for (ServiceInfo s : sources(app)) {
      if (s.name.equals(wanted)) return s;
      if (s.name.endsWith("." + wanted)) simple.add(s);
      all.add(name(s).flattenToShortString());
    }
    if (simple.size() == 1) return simple.get(0);
    throw new IllegalArgumentException(simple.size() > 1 ? asked + " could be any of " + simple.stream().map(s -> s.name).toList()
        : "no complication " + asked + (all.isEmpty() ? " (the app has none)" : "; the app has " + String.join(", ", all)));
  }

  /** The class loader for the texts inside, which FIELDS needs again for each Bundle in it. */
  private static Bundle withLoader(Bundle fields, ClassLoader loader) {
    fields.setClassLoader(loader);
    return fields;
  }

  /** S as one word of a one-line answer. */
  private static String quoted(CharSequence s) {
    return '"' + s.toString().replace("\\", "\\\\").replace("\"", "\\\"").replaceAll("\\R", "\\\\n") + '"';
  }

  /** One slot of the watch face, filled by one source. Main thread, but for what the source's answer arrives on. */
  static final class Active extends Filled {
    final ComponentName name;
    final int id;
    private final int periodS;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final Runnable late = () -> fail("no answer in " + ANSWER_MS / 1000 + " s");
    private final Runnable periodic = () -> request();
    private IBinder provider;
    private boolean bound;
    private boolean ended;
    private boolean activated;
    private boolean waiting;
    /** An update the app asked for is on its way. */
    private boolean updating;
    private int requests;
    private int answers;
    private String error;

    private final ServiceConnection connection = new ServiceConnection() {
      @Override
      public void onServiceConnected(ComponentName component, IBinder binder) {
        if (ended) return;
        provider = binder;
        if (!activated) {  // once: this is called again when the service comes back
          activated = true;
          if (!send(ON_ACTIVATED, true)) return;
        }
        request();
      }

      @Override
      public void onServiceDisconnected(ComponentName component) {
        provider = null;
      }

      @Override
      public void onNullBinding(ComponentName component) {
        fail("its onBind returned null");
      }
    };

    /** IComplicationManager, which a source answers through, from any thread. */
    private final Binder manager = new Binder() {
      @Override
      protected boolean onTransact(int code, Parcel in, Parcel reply, int flags) {
        if (code != UPDATE_DATA) return false;
        in.enforceInterface(MANAGER);
        in.readInt();  // the complication's id: each has a manager of its own
        Data[] read = new Data[1];
        String[] unreadable = new String[1];
        try {
          if (in.readInt() != 0) {
            read[0] = new Data(in.readInt(), in.readBundle(app.getClassLoader()));
            read[0].fields.size();  // unparcelled here, where a class it cannot find is an answer that cannot be read
          }
        } catch (RuntimeException | LinkageError e) {
          unreadable[0] = "its data cannot be read: " + e;
        }
        if (reply != null) reply.writeNoException();
        main.post(() -> {
          if (ended) return;
          if (unreadable[0] != null) {
            fail(unreadable[0]);
            return;
          }
          answered();
          answers++;
          if (read[0] != null) show(read[0]);
        });
        return true;
      }
    };

    Active(Application app, ServiceInfo source, String type, int id, Runnable changed) {
      super(app, type, changed);
      this.name = WearComplications.name(source);
      this.id = id;
      this.periodS = source.metaData.getInt(PACKAGE + "UPDATE_PERIOD_SECONDS", 0);
    }

    void bind() {
      expect();
      bound = app.bindService(new Intent(ACTION).setComponent(name), connection, Context.BIND_AUTO_CREATE);
      if (!bound) fail("it could not be bound");
    }

    String refresh() {
      if (provider != null) request();
      else if (error != null) return Answers.failed("error: " + error);
      return "ok";  // without a provider yet: asked for once it is bound
    }

    /** The app says its data has changed. As for a tile, a request that is out is answered first, and they come a second apart. */
    void updateRequested() {
      if (updating) return;
      updating = true;
      main.postDelayed(this::update, 1000);
    }

    private void update() {
      if (waiting) {
        main.postDelayed(this::update, 1000);
        return;
      }
      updating = false;
      request();
    }

    /** The app hands over new data, unasked. What is wrong with it, or null. */
    Throwable updated(ComplicationData d) {
      Data read;
      try {
        read = WearComplications.data(d, app.getClassLoader());
      } catch (RuntimeException | LinkageError e) {
        fail("its data cannot be read: " + e);
        return e;
      }
      answered();
      answers++;
      show(read);
      return null;
    }

    private void request() {
      if (provider == null) return;
      expect();
      requests++;
      send(ON_UPDATE, true);
      main.removeCallbacks(periodic);
      if (periodS > 0) main.postDelayed(periodic, Math.max(periodS, SHORTEST_PERIOD_S) * 1000L);
    }

    /** Calls the source, as AIDL would: ID, and the type and the manager when TYPED. False if it threw. */
    private boolean send(int code, boolean typed) {
      Parcel out = Parcel.obtain(), reply = Parcel.obtain();
      try {
        out.writeInterfaceToken(PROVIDER);
        out.writeInt(id);
        if (typed) {
          out.writeInt(TYPES.get(type));
          out.writeStrongBinder(manager);
        }
        if (!provider.transact(code, out, reply, 0)) throw new IllegalStateException("it does not know transaction " + code);
        reply.readException();
        return true;
      } catch (Exception | LinkageError e) {
        fail(e.toString());
        return false;
      } finally {
        reply.recycle();
        out.recycle();
      }
    }

    /** The user, or another watch face, has no use for it any more. */
    @Override
    void end() {
      if (provider != null && activated) send(ON_DEACTIVATED, false);
      ended = true;
      ACTIVE.remove(this);
      main.removeCallbacksAndMessages(null);
      provider = null;
      if (bound) app.unbindService(connection);
      bound = false;
    }

    String tap(Runnable show) {
      if (data() == null) return Answers.failed("error: there is no data to tap" + (error == null ? "" : ": " + error));
      Data shown = now(data());
      if (!valid(shown)) return Answers.failed("error: its data is not valid at this time, so a watch face shows nothing to tap");
      PendingIntent tap = shown.fields.getParcelable("TAP_ACTION");
      if (tap == null) return Answers.failed("error: its data has no tap action");
      // The face is what the user sees on a watch: the app it opens is hidden no longer.
      if (tap.isActivity()) show.run();
      try {
        tap.send();
        return "ok";
      } catch (PendingIntent.CanceledException e) {
        return Answers.failed("error: its tap action was cancelled");
      }
    }

    private void expect() {
      error = null;
      waiting = true;
      main.removeCallbacks(late);
      main.postDelayed(late, ANSWER_MS);
    }

    private void answered() {
      error = null;
      waiting = false;
      main.removeCallbacks(late);
    }

    private void fail(String why) {
      answered();
      error = why.replaceAll("\\R", " ");
      System.err.println("[apksim] complication " + name.flattenToShortString() + " " + type + ": " + error);
    }

    @Override
    String status() {
      StringBuilder b = new StringBuilder(name.flattenToShortString()).append(' ').append(type).append(' ');
      if (error != null) return b.append("error: ").append(error).toString();
      if (waiting) return b.append("loading").toString();
      b.append("shown requests=").append(requests).append(" answers=").append(answers);
      if (data() == null) return b.append(" nothing: it answered that there is no update").toString();
      return b.append(describe()).toString();
    }

  }

  /** What is in a slot: a source of the app's ({@link Active}), or one of the watch's own ({@link WearSystemComplications}). Main thread. */
  abstract static class Filled {
    final Application app;
    final String type;
    private final Runnable changed;
    /** The last data. A source that answers null keeps it. */
    private Data data;

    /** CHANGED runs when it has data. */
    Filled(Application app, String type, Runnable changed) {
      this.app = app;
      this.type = type;
      this.changed = changed;
    }

    /** One line, for the command's answer. */
    abstract String status();

    /** The slot has no use for it any more. */
    abstract void end();

    final Data data() {
      return data;
    }

    final void show(Data d) {
      data = d;
      if (changed != null) changed.run();
    }

    /** The data as a ComplicationData in a parcel, for the watch face's copy of that class. Null without data. */
    Parcel parcel() {
      if (data == null) return null;
      Parcel p = Parcel.obtain();
      p.writeInt(data.type);
      p.writeBundle(data.fields);
      p.setDataPosition(0);
      return p;
    }

    /** What a watch face would draw at this moment, as KEY=VALUE words, each with a space before it. */
    final String describe() {
      return describe(now(data));
    }

    private String describe(Data d) {
      StringBuilder b = new StringBuilder();
      Bundle f = d.fields;
      if (!valid(d)) return " not-valid-now";
      if (d.type == NO_DATA) {
        b.append(" no-data");
        Bundle placeholder = f.getBundle("PLACEHOLDER_FIELDS");
        if (placeholder == null) return b.toString();
        return b.append(" placeholder:").append(
            describe(new Data(f.getInt("PLACEHOLDER_TYPE"), withLoader(placeholder, app.getClassLoader())))).toString();
      }
      text(b, "text", f, "SHORT_TEXT", "LONG_TEXT");
      text(b, "title", f, "SHORT_TITLE", "LONG_TITLE");
      text(b, "description", f, "IMAGE_CONTENT_DESCRIPTION", "CONTENT_DESCRIPTION");  // the second in the older library
      if (f.containsKey("DYNAMIC_VALUE")) b.append(" value=dynamic");
      else if (f.containsKey("VALUE")) b.append(" value=").append(f.getFloat("VALUE"));
      if (f.containsKey("MIN_VALUE")) b.append(" min=").append(f.getFloat("MIN_VALUE"));
      if (f.containsKey("MAX_VALUE")) b.append(" max=").append(f.getFloat("MAX_VALUE"));
      if (f.containsKey("TARGET_VALUE")) b.append(" target=").append(f.getFloat("TARGET_VALUE"));
      float[] weights = f.getFloatArray("ELEMENT_WEIGHTS");
      if (weights != null) b.append(" weights=").append(Arrays.toString(weights).replace(" ", ""));
      if (f.getParcelable("ICON") != null) b.append(" icon");
      if (f.getParcelable("SMALL_IMAGE") != null) b.append(" small-image");
      if (f.getParcelable("LARGE_IMAGE") != null) b.append(" large-image");
      if (f.getParcelable("TAP_ACTION") != null) b.append(" tap");
      return b.toString();
    }

    /** The first of FIELDS that F has. No data has both a short and a long one. */
    private void text(StringBuilder b, String key, Bundle f, String... fields) {
      for (String field : fields) {
        Parcelable text = f.getParcelable(field);
        if (text == null) continue;
        String at = String.valueOf(textNow(text));
        if (!at.isEmpty()) b.append(' ').append(key).append('=').append(quoted(at));
        return;
      }
    }

    /** What TEXT, the app's ComplicationText, says now: a countdown, or the time in some zone, follows the clock. */
    private Object textNow(Parcelable text) {
      long now = SimClock.currentTimeMillis();
      try {
        try {
          return text.getClass().getMethod("getTextAt", Resources.class, long.class).invoke(text, app.getResources(), now);
        } catch (NoSuchMethodException androidxOnly) {
          return text.getClass().getMethod("getText", Context.class, long.class).invoke(text, app, now);
        }
      } catch (InvocationTargetException e) {
        return "(" + e.getCause() + ")";
      } catch (ReflectiveOperationException shrunk) {
        // The older library lets R8 drop what the app itself does not call. A plain text is in the parcel as it is.
        Parcel p = Parcel.obtain();
        try {
          text.writeToParcel(p, 0);
          p.setDataPosition(0);
          Bundle f = p.readBundle(app.getClassLoader());
          if (f.containsKey("difference_style") || f.containsKey("format_style")) return "(a time, which the app's library has no code to write out)";
          return f.getCharSequence("surrounding_string");
        } finally {
          p.recycle();
        }
      }
    }

    /** A watch face draws D only from its start time to its end time. */
    final boolean valid(Data d) {
      long now = SimClock.currentTimeMillis();
      return now >= d.fields.getLong("START_TIME", 0) && now <= d.fields.getLong("END_TIME", Long.MAX_VALUE);
    }

    /** The timeline's entry for this moment, the one valid for the shortest time as there may be several, or else D itself. */
    final Data now(Data d) {
      Parcelable[] entries = d.fields.getParcelableArray("TIMELINE");
      if (entries == null) return d;
      long now = Math.floorDiv(SimClock.currentTimeMillis(), 1000L), shortest = Long.MAX_VALUE;
      Data best = d;
      for (Parcelable e : entries) {
        Bundle f = withLoader((Bundle) e, app.getClassLoader());
        long start = f.getLong("TIMELINE_START_TIME", -1), end = f.getLong("TIMELINE_END_TIME", -1);  // -1: open
        if (start != -1 && now < start || end != -1 && now >= end) continue;
        long length = start == -1 || end == -1 ? Long.MAX_VALUE - 1 : end - start;
        if (length < shortest) {
          shortest = length;
          best = new Data(f.getInt("TIMELINE_ENTRY_TYPE", d.type), f);
        }
      }
      return best;
    }
  }
}
