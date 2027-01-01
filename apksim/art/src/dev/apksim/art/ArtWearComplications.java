package dev.apksim.art;

import dev.apksim.ArtFilter;
import dev.apksim.ArtManifest.Info;
import dev.apksim.ArtManifest.Kind;
import dev.apksim.art.Vm.Obj;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Date;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.TimeZone;

/**
 * Wear OS complications in ART: the {@code complication} command, real AIDL binding to guest
 * {@code ComplicationDataSourceService} ({@code IComplicationProvider} / {@code IComplicationManager}),
 * {@code ComplicationDataSourceUpdateRequester} broadcast handling, and the 9 built-in watch system sources.
 */
final class ArtWearComplications {
  static final String PACKAGE = "android.support.wearable.complications.";
  static final String ACTION = PACKAGE + "ACTION_COMPLICATION_UPDATE_REQUEST";
  private static final String ACTION_UPDATE = PACKAGE + "ACTION_REQUEST_UPDATE";
  private static final String ACTION_UPDATE_ALL = PACKAGE + "ACTION_REQUEST_UPDATE_ALL";
  private static final String EXTRA_PROVIDER = PACKAGE + "EXTRA_PROVIDER_COMPONENT";
  private static final String EXTRA_IDS = PACKAGE + "EXTRA_COMPLICATION_IDS";
  private static final String PROVIDER = PACKAGE + "IComplicationProvider";
  private static final String MANAGER = PACKAGE + "IComplicationManager";
  private static final int ON_UPDATE = 1, ON_DEACTIVATED = 2, ON_ACTIVATED = 3;
  private static final int UPDATE_DATA = 1;
  private static final int NO_DATA = 10;
  private static final long ANSWER_MS = 20_000;
  private static final int SHORTEST_PERIOD_S = 300;

  static final Map<String, Integer> TYPES = new LinkedHashMap<>();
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

  /** Built-in watch system complication sources (matching WearSystemComplications). */
  enum SystemSource {
    BATTERY(1, List.of("RANGED_VALUE", "SHORT_TEXT", "LONG_TEXT", "ICON")),
    DATE(2, List.of("SHORT_TEXT")),
    TIME(3, List.of("SHORT_TEXT")),
    STEPS(4, List.of("SHORT_TEXT")),
    WORLD_CLOCK(5, List.of("SHORT_TEXT")),
    NOTIFICATIONS(7, List.of("SHORT_TEXT", "ICON")),
    DAY_OF_WEEK(13, List.of("SHORT_TEXT")),
    DAY_AND_DATE(16, List.of("SHORT_TEXT")),
    HEART_RATE(17, List.of("SHORT_TEXT", "ICON"));

    final int number;
    final List<String> types;

    SystemSource(int number, List<String> types) {
      this.number = number;
      this.types = types;
    }

    String word() { return name().toLowerCase(Locale.ROOT).replace('_', '-'); }

    static SystemSource find(String word) {
      for (SystemSource s : values()) if (s.word().equals(word)) return s;
      return null;
    }

    static String byNumber(int num) {
      for (SystemSource s : values()) if (s.number == num) return s.word();
      return null;
    }
  }

  record Data(int type, Obj fields) {}

  private final Framework fw;
  private final Vm vm;
  private int nextId = 1;
  private Active current;
  private final List<Active> active = new ArrayList<>();
  private boolean listeningBroadcasts;

  ArtWearComplications(Framework fw) {
    this.fw = fw;
    this.vm = fw.vm;
  }

  static ArtWearComplications of(Vm vm) {
    return vm.state(ArtWearComplications.class, v -> new ArtWearComplications(v.framework));
  }

  String command(String arg) {
    String trimmed = arg.trim();
    String[] parts = trimmed.isEmpty() ? new String[0] : trimmed.split("\\s+");
    String sub = parts.length > 0 ? parts[0] : "status";
    switch (sub) {
      case "list" -> {
        List<Info> sources = sources();
        if (sources.isEmpty()) return "complications: none (no service with an intent filter for " + ACTION + ")";
        StringBuilder b = new StringBuilder("complications:");
        for (Info s : sources) {
          b.append(b.charAt(b.length() - 1) == ':' ? " " : "; ")
              .append(shortComponent(s.name())).append(' ')
              .append(quoted(labelOf(s))).append(' ')
              .append(String.join(",", typesOf(s)));
        }
        return b.toString();
      }
      case "show" -> {
        if (parts.length < 2 || parts.length > 3) return usage();
        Info source;
        String type;
        try {
          source = findSource(parts[1]);
          type = pickType(source, parts.length > 2 ? parts[2] : null);
        } catch (IllegalArgumentException e) {
          return "error: " + e.getMessage();
        }
        if (current != null) current.end();
        current = activate(source, type, null);
        return "ok " + shortComponent(source.name()) + " " + type;
      }
      case "status" -> {
        return current == null ? "no complication" : current.status();
      }
      case "refresh", "tap", "remove" -> {
        if (current == null) return "error: no complication is active (complication show COMPONENT [TYPE])";
        return switch (sub) {
          case "refresh" -> current.refresh();
          case "tap" -> current.tap();
          default -> {
            current.end();
            current = null;
            yield "ok";
          }
        };
      }
      case "system" -> {
        StringBuilder b = new StringBuilder();
        for (SystemSource s : SystemSource.values()) {
          if (b.length() > 0) b.append("; ");
          b.append(s.word()).append('=').append(systemValue(s, s.types.get(0)));
        }
        return b.toString();
      }
      default -> { return usage(); }
    }
  }

  private static String usage() {
    return "error: usage: complication [status | list | show COMPONENT [TYPE] | refresh | tap | remove | system]";
  }

  Active activate(Info source, String type, Runnable onChanged) {
    ensureBroadcastListeners();
    Active a = new Active(source, type, nextId++, onChanged);
    active.add(a);
    a.bind();
    return a;
  }

  private void ensureBroadcastListeners() {
    if (listeningBroadcasts) return;
    listeningBroadcasts = true;
    Broadcasts.of(vm).registerHost(ACTION_UPDATE, intent -> handleUpdateBroadcast(intent, false));
    Broadcasts.of(vm).registerHost(ACTION_UPDATE_ALL, intent -> handleUpdateBroadcast(intent, true));
  }

  private void handleUpdateBroadcast(Obj intent, boolean all) {
    Object compObj = vm.call(intent, "getParcelableExtra", "(Ljava/lang/String;)Landroid/os/Parcelable;", EXTRA_PROVIDER);
    String targetName = compObj instanceof Obj o && o.data instanceof Component c ? c.name() : null;
    if (targetName == null) return;
    Object idsObj = vm.call(intent, "getIntArrayExtra", "(Ljava/lang/String;)[I", EXTRA_IDS);
    int[] ids = idsObj instanceof int[] a ? a : null;
    for (Active a : List.copyOf(active)) {
      if (!a.serviceName.equals(targetName)) continue;
      if (all || (ids != null && Arrays.stream(ids).anyMatch(id -> id == a.id))) {
        a.updateRequested();
      }
    }
  }

  /** Evaluates a built-in watch system complication source for a watch face slot. */
  String systemValue(SystemSource source, String type) {
    long now = vm.currentTimeMillis();
    Locale locale = vm.resources.locale();
    TimeZone tz = TimeZone.getDefault();
    return switch (source) {
      case BATTERY -> "100%";
      case DATE -> format(now, "d", locale, tz);
      case TIME -> format(now, "h:mm", locale, tz);
      case DAY_OF_WEEK -> format(now, "EEE", locale, tz);
      case DAY_AND_DATE -> format(now, "EEE d", locale, tz);
      case WORLD_CLOCK -> {
        TimeZone ny = TimeZone.getTimeZone("America/New_York");
        boolean inNy = tz.getRawOffset() == ny.getRawOffset();
        TimeZone other = inNy ? TimeZone.getTimeZone("Europe/London") : ny;
        yield (inNy ? "LON " : "NYC ") + format(now, "h:mm", locale, other);
      }
      case NOTIFICATIONS -> String.valueOf(fw.launcher.activeNotificationCount());
      case STEPS -> {
        String s = SensorControls.command(vm, "steps");
        yield s != null && !s.startsWith("error:") && !s.isEmpty() ? s : "0";
      }
      case HEART_RATE -> {
        String hr = SensorControls.command(vm, "heart-rate");
        yield hr != null && !hr.startsWith("error:") && !hr.isEmpty() ? hr : "--";
      }
    };
  }

  private static String format(long ms, String pattern, Locale locale, TimeZone tz) {
    SimpleDateFormat f = new SimpleDateFormat(pattern, locale);
    f.setTimeZone(tz);
    return f.format(new Date(ms));
  }

  List<Info> sources() {
    List<Info> out = new ArrayList<>();
    if (fw.manifest == null) return out;
    for (Info info : fw.manifest.components(Kind.SERVICE)) {
      if (!info.enabled()) continue;
      for (ArtFilter f : info.filters()) {
        if (f.actions.contains(ACTION)) { out.add(info); break; }
      }
    }
    return out;
  }

  Info findSource(String asked) {
    String pkg = fw.manifest == null ? "" : fw.manifest.packageName();
    String wanted = asked.startsWith(pkg + "/") ? asked.substring(pkg.length() + 1) : asked;
    if (wanted.startsWith(".") && !pkg.isEmpty()) wanted = pkg + wanted;
    List<Info> simple = new ArrayList<>();
    List<String> all = new ArrayList<>();
    for (Info s : sources()) {
      if (s.name().equals(wanted)) return s;
      if (s.name().endsWith("." + wanted)) simple.add(s);
      all.add(shortComponent(s.name()));
    }
    if (simple.size() == 1) return simple.get(0);
    throw new IllegalArgumentException(simple.size() > 1 ? asked + " matches multiple complications"
        : "no complication " + asked + (all.isEmpty() ? " (the app has none)" : "; the app has " + String.join(", ", all)));
  }

  List<String> typesOf(Info s) {
    List<String> out = new ArrayList<>();
    Object raw = s.metadata().get(PACKAGE + "SUPPORTED_TYPES");
    String declared = raw instanceof String str ? str : null;
    if (declared == null) return out;
    for (String t : declared.split(",")) if (!t.isBlank()) out.add(t.trim().toUpperCase(Locale.ROOT));
    return out;
  }

  String pickType(Info s, String asked) {
    List<String> declared = typesOf(s);
    declared.retainAll(TYPES.keySet());
    if (declared.isEmpty()) throw new IllegalArgumentException(shortComponent(s.name()) + " declares no SUPPORTED_TYPES");
    if (asked == null) return declared.get(0);
    String upper = asked.toUpperCase(Locale.ROOT);
    if (declared.contains(upper)) return upper;
    throw new IllegalArgumentException(shortComponent(s.name()) + " has no " + upper + "; it declares " + String.join(", ", declared));
  }

  private String shortComponent(String name) {
    String pkg = fw.manifest == null ? "" : fw.manifest.packageName();
    if (!pkg.isEmpty() && name.startsWith(pkg + ".")) return pkg + "/" + name.substring(pkg.length());
    return pkg.isEmpty() ? name : pkg + "/" + name;
  }

  private String labelOf(Info s) {
    String lit = s.literal("label");
    if (lit != null && !lit.isEmpty()) return lit;
    int res = s.label();
    if (res != 0) {
      try {
        CharSequence t = vm.resources.text(res);
        if (t != null && t.length() > 0) return t.toString();
      } catch (RuntimeException ignored) {}
    }
    int dot = s.name().lastIndexOf('.');
    return dot >= 0 ? s.name().substring(dot + 1) : s.name();
  }

  private static String quoted(String s) {
    return '"' + s.replace("\\", "\\\\").replace("\"", "\\\"").replaceAll("\\R", "\\\\n") + '"';
  }

  /** One active complication slot bound to a guest {@code ComplicationDataSourceService}. */
  final class Active {
    final String serviceName;
    final String type;
    final int id;
    private final int periodS;
    private final Runnable onChanged;
    private Obj provider;
    private boolean bound, ended, activated, waiting, updating;
    private int requests, answers;
    private Data data;
    private String error;
    private final Services.Listener listener;
    private final Obj managerBinder;

    Active(Info source, String type, int id, Runnable onChanged) {
      this.serviceName = source.name();
      this.type = type;
      this.id = id;
      this.onChanged = onChanged;
      Object p = source.metadata().get(PACKAGE + "UPDATE_PERIOD_SECONDS");
      this.periodS = p instanceof Number n ? n.intValue() : 0;
      this.managerBinder = Binders.host(vm, MANAGER, (code, in, reply, flags) -> {
        if (code != UPDATE_DATA) return false;
        vm.call(in, "enforceInterface", "(Ljava/lang/String;)V", MANAGER);
        vm.call(in, "readInt", "()I"); // complication id
        Data read = null;
        String unreadable = null;
        try {
          if ((int) vm.call(in, "readInt", "()I") != 0) {
            int dataType = (int) vm.call(in, "readInt", "()I");
            Obj fields = (Obj) vm.call(in, "readBundle", "(Ljava/lang/ClassLoader;)Landroid/os/Bundle;", (Object) null);
            read = new Data(dataType, fields);
          }
        } catch (RuntimeException e) {
          unreadable = "its data cannot be read: " + e;
        }
        if (reply != null) vm.call(reply, "writeNoException", "()V");
        Data finalRead = read;
        String finalErr = unreadable;
        fw.loopers.postMain(() -> {
          if (ended) return;
          if (finalErr != null) { fail(finalErr); return; }
          waiting = false;
          error = null;
          answers++;
          if (finalRead != null) {
            data = finalRead;
            if (onChanged != null) onChanged.run();
          }
        });
        return true;
      });
      this.listener = (what, binder) -> {
        if (ended) return;
        if (what == Services.CONNECTED && binder instanceof Obj b) {
          provider = b;
          if (!activated) {
            activated = true;
            if (!send(ON_ACTIVATED, true)) return;
          }
          request();
        } else if (what == Services.NULL) {
          fail("its onBind returned null");
        } else {
          provider = null;
        }
      };
    }

    void bind() {
      waiting = true;
      error = null;
      Obj intent = vm.allocate(Intents.TYPE);
      vm.call(intent, "<init>", "(Ljava/lang/String;)V", ACTION);
      Intents.of(intent).component = new Component(fw.manifest.packageName(), serviceName);
      bound = Services.of(vm).bindLocal(intent, listener, 1, null);
      if (!bound) fail("it could not be bound");
      else scheduleTimeout();
    }

    private void scheduleTimeout() {
      fw.loopers.postMain(() -> {
        if (!ended && waiting) fail("no answer in " + ANSWER_MS / 1000 + " s");
      }, ANSWER_MS);
    }

    String refresh() {
      if (provider != null) request();
      else if (error != null) return "error: " + error;
      return "ok";
    }

    void updateRequested() {
      if (updating || ended) return;
      updating = true;
      fw.loopers.postMain(this::runUpdate, 1000);
    }

    private void runUpdate() {
      if (ended) return;
      if (waiting) {
        fw.loopers.postMain(this::runUpdate, 1000);
        return;
      }
      updating = false;
      request();
    }

    private void request() {
      if (provider == null || ended) return;
      waiting = true;
      error = null;
      requests++;
      send(ON_UPDATE, true);
      scheduleTimeout();
      if (periodS > 0) {
        long delayMs = Math.max(periodS, SHORTEST_PERIOD_S) * 1000L;
        fw.loopers.postMain(() -> { if (!ended) request(); }, delayMs);
      }
    }

    private boolean send(int code, boolean typed) {
      Obj out = (Obj) vm.callStatic(Parcels.TYPE, "obtain", "()" + Parcels.TYPE);
      Obj reply = (Obj) vm.callStatic(Parcels.TYPE, "obtain", "()" + Parcels.TYPE);
      try {
        vm.call(out, "writeInterfaceToken", "(Ljava/lang/String;)V", PROVIDER);
        vm.call(out, "writeInt", "(I)V", id);
        if (typed) {
          vm.call(out, "writeInt", "(I)V", TYPES.get(type));
          vm.call(out, "writeStrongBinder", "(Landroid/os/IBinder;)V", managerBinder);
        }
        int ok = (int) vm.call(provider, "transact", "(I" + Parcels.TYPE + Parcels.TYPE + "I)Z", code, out, reply, 0);
        if (ok == 0) throw new IllegalStateException("it does not know transaction " + code);
        vm.call(reply, "readException", "()V");
        return true;
      } catch (RuntimeException e) {
        fail(e.toString());
        return false;
      } finally {
        vm.call(reply, "recycle", "()V");
        vm.call(out, "recycle", "()V");
      }
    }

    void end() {
      if (provider != null && activated) send(ON_DEACTIVATED, false);
      ended = true;
      active.remove(this);
      provider = null;
      if (bound) Services.of(vm).unbind(listener);
      bound = false;
    }

    String tap() {
      if (data == null) return "error: there is no data to tap" + (error == null ? "" : ": " + error);
      Data shown = currentEntry(data);
      if (!valid(shown)) return "error: its data is not valid at this time";
      Object tapObj = vm.call(shown.fields, "getParcelable", "(Ljava/lang/String;)Landroid/os/Parcelable;", "TAP_ACTION");
      if (!(tapObj instanceof Obj pi)) return "error: its data has no tap action";
      PendingIntents.of(vm).send(pi, 0, null, null, null, false);
      fw.behind.open();
      return "ok";
    }

    private void fail(String why) {
      waiting = false;
      error = why.replaceAll("\\R", " ");
    }

    Data currentData() {
      if (data == null) return null;
      Data d = currentEntry(data);
      return valid(d) ? d : null;
    }

    String shortText() {
      if (data == null) return "";
      Data d = currentEntry(data);
      if (!valid(d) || d.type == NO_DATA) return "";
      for (String k : new String[]{"SHORT_TEXT", "LONG_TEXT"}) {
        Object t = vm.call(d.fields, "getParcelable", "(Ljava/lang/String;)Landroid/os/Parcelable;", k);
        if (t instanceof Obj textObj) {
          String s = evalText(textObj);
          if (!s.isEmpty()) return s;
        }
      }
      return "";
    }

    String status() {
      StringBuilder b = new StringBuilder(shortComponent(serviceName)).append(' ').append(type).append(' ');
      if (error != null) return b.append("error: ").append(error).toString();
      if (waiting) return b.append("loading").toString();
      b.append("shown requests=").append(requests).append(" answers=").append(answers);
      if (data == null) return b.append(" nothing: it answered that there is no update").toString();
      return b.append(describe(currentEntry(data))).toString();
    }

    private String describe(Data d) {
      if (d.fields == null) return "";
      if (!valid(d)) return " not-valid-now";
      StringBuilder b = new StringBuilder();
      if (d.type == NO_DATA) {
        b.append(" no-data");
        Object ph = vm.call(d.fields, "getBundle", "(Ljava/lang/String;)Landroid/os/Bundle;", "PLACEHOLDER_FIELDS");
        if (ph instanceof Obj phObj) {
          int phType = (int) vm.call(d.fields, "getInt", "(Ljava/lang/String;)I", "PLACEHOLDER_TYPE");
          b.append(" placeholder:").append(describe(new Data(phType, phObj)));
        }
        return b.toString();
      }
      appendText(b, "text", d.fields, "SHORT_TEXT", "LONG_TEXT");
      appendText(b, "title", d.fields, "SHORT_TITLE", "LONG_TITLE");
      appendText(b, "description", d.fields, "IMAGE_CONTENT_DESCRIPTION", "CONTENT_DESCRIPTION");
      if (hasKey(d.fields, "DYNAMIC_VALUE")) b.append(" value=dynamic");
      else if (hasKey(d.fields, "VALUE")) b.append(" value=").append(bundleFloat(d.fields, "VALUE"));
      if (hasKey(d.fields, "MIN_VALUE")) b.append(" min=").append(bundleFloat(d.fields, "MIN_VALUE"));
      if (hasKey(d.fields, "MAX_VALUE")) b.append(" max=").append(bundleFloat(d.fields, "MAX_VALUE"));
      if (hasKey(d.fields, "TARGET_VALUE")) b.append(" target=").append(bundleFloat(d.fields, "TARGET_VALUE"));
      if (vm.call(d.fields, "getParcelable", "(Ljava/lang/String;)Landroid/os/Parcelable;", "ICON") != null) b.append(" icon");
      if (vm.call(d.fields, "getParcelable", "(Ljava/lang/String;)Landroid/os/Parcelable;", "SMALL_IMAGE") != null) b.append(" small-image");
      if (vm.call(d.fields, "getParcelable", "(Ljava/lang/String;)Landroid/os/Parcelable;", "LARGE_IMAGE") != null) b.append(" large-image");
      if (vm.call(d.fields, "getParcelable", "(Ljava/lang/String;)Landroid/os/Parcelable;", "TAP_ACTION") != null) b.append(" tap");
      return b.toString();
    }

    private boolean hasKey(Obj bundle, String key) {
      return (int) vm.call(bundle, "containsKey", "(Ljava/lang/String;)Z", key) != 0;
    }

    private float bundleFloat(Obj bundle, String key) {
      Object v = vm.call(bundle, "getFloat", "(Ljava/lang/String;)F", key);
      if (v instanceof Float f) return f;
      if (v instanceof Integer i) return Float.intBitsToFloat(i);
      return 0f;
    }

    private void appendText(StringBuilder b, String key, Obj fields, String... names) {
      for (String n : names) {
        Object t = vm.call(fields, "getParcelable", "(Ljava/lang/String;)Landroid/os/Parcelable;", n);
        if (t instanceof Obj textObj) {
          String s = evalText(textObj);
          if (!s.isEmpty()) b.append(' ').append(key).append('=').append(quoted(s));
          return;
        }
      }
    }

    private String evalText(Obj textObj) {
      long now = vm.currentTimeMillis();
      try {
        if (vm.hasMethod(textObj, "getTextAt", "(Landroid/content/res/Resources;J)Ljava/lang/CharSequence;")) {
          Object res = vm.call(fw.app != null ? fw.app : vm.allocate("Landroid/content/Context;"), "getResources", "()Landroid/content/res/Resources;");
          Object s = vm.call(textObj, "getTextAt", "(Landroid/content/res/Resources;J)Ljava/lang/CharSequence;", res, now);
          return s == null ? "" : String.valueOf(Vm.ref(s));
        }
        if (vm.hasMethod(textObj, "getText", "(Landroid/content/Context;J)Ljava/lang/CharSequence;")) {
          Object ctx = fw.app != null ? fw.app : vm.allocate("Landroid/content/Context;");
          Object s = vm.call(textObj, "getText", "(Landroid/content/Context;J)Ljava/lang/CharSequence;", ctx, now);
          return s == null ? "" : String.valueOf(Vm.ref(s));
        }
      } catch (RuntimeException ignored) {}
      // R8-shrunk fallback: read surrounding_string from parcel
      Obj p = (Obj) vm.callStatic(Parcels.TYPE, "obtain", "()" + Parcels.TYPE);
      try {
        vm.call(textObj, "writeToParcel", "(" + Parcels.TYPE + "I)V", p, 0);
        vm.call(p, "setDataPosition", "(I)V", 0);
        Obj b = (Obj) vm.call(p, "readBundle", "(Ljava/lang/ClassLoader;)Landroid/os/Bundle;", (Object) null);
        if (b == null) return "";
        Object s = vm.call(b, "getCharSequence", "(Ljava/lang/String;)Ljava/lang/CharSequence;", "surrounding_string");
        return s == null ? "" : String.valueOf(Vm.ref(s));
      } catch (RuntimeException e) {
        return "";
      } finally {
        vm.call(p, "recycle", "()V");
      }
    }

    private boolean valid(Data d) {
      if (d.fields == null) return true;
      long now = vm.currentTimeMillis();
      long start = (long) vm.call(d.fields, "getLong", "(Ljava/lang/String;J)J", "START_TIME", 0L);
      long end = (long) vm.call(d.fields, "getLong", "(Ljava/lang/String;J)J", "END_TIME", Long.MAX_VALUE);
      return now >= start && now <= end;
    }

    private Data currentEntry(Data d) {
      if (d.fields == null) return d;
      Object arr = vm.call(d.fields, "getParcelableArray", "(Ljava/lang/String;)[Landroid/os/Parcelable;", "TIMELINE");
      if (!(arr instanceof Object[] entries) || entries.length == 0) return d;
      long now = Math.floorDiv(vm.currentTimeMillis(), 1000L), shortest = Long.MAX_VALUE;
      Data best = d;
      for (Object e : entries) {
        if (!(e instanceof Obj f)) continue;
        long start = (long) vm.call(f, "getLong", "(Ljava/lang/String;J)J", "TIMELINE_START_TIME", -1L);
        long end = (long) vm.call(f, "getLong", "(Ljava/lang/String;J)J", "TIMELINE_END_TIME", -1L);
        if (start != -1 && now < start || end != -1 && now >= end) continue;
        long len = start == -1 || end == -1 ? Long.MAX_VALUE - 1 : end - start;
        if (len < shortest) {
          shortest = len;
          int t = (int) vm.call(f, "getInt", "(Ljava/lang/String;I)I", "TIMELINE_ENTRY_TYPE", d.type);
          best = new Data(t, f);
        }
      }
      return best;
    }
  }
}
