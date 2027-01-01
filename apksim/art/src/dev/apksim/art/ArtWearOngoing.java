package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.dex.DexFile;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;

/**
 * Binary {@code VersionedParcelParcel} decoder for {@code androidx.wear.ongoing} ongoing activities
 * ({@code android.wearable.ongoingactivities.EXTENSIONS}). Reads field-by-field by {@code @ParcelField} number so R8-shrunk
 * APKs work without reflecting on renamed library methods, matching {@code WearOngoing} in the default runtime.
 */
final class ArtWearOngoing {
  static final String EXTRA = "android.wearable.ongoingactivities.EXTENSIONS";

  /** A stopwatch or countdown timer, using elapsedRealtime ms (-1 = not paused). */
  record Timer(long zero, boolean down, long pausedAt) {
    String text(long now) {
      long ms = (pausedAt >= 0 ? pausedAt : now) - zero;
      long seconds = Math.floorDiv(ms, 1000L);
      if (down) seconds = -seconds;
      boolean neg = seconds < 0;
      long abs = Math.abs(seconds);
      long h = abs / 3600;
      long m = (abs % 3600) / 60;
      long s = abs % 60;
      String formatted = h > 0
          ? String.format(Locale.ROOT, "%d:%02d:%02d", h, m, s)
          : String.format(Locale.ROOT, "%02d:%02d", m, s);
      return neg ? "-" + formatted : formatted;
    }
  }

  final String title;
  final Obj touchIntent;
  final List<String> templates;
  final Map<String, Object> parts;
  private final String fallbackText;

  private ArtWearOngoing(String title, Obj touchIntent, List<String> templates, Map<String, Object> parts, String fallbackText) {
    this.title = title;
    this.touchIntent = touchIntent;
    this.templates = templates;
    this.parts = parts;
    this.fallbackText = fallbackText;
  }

  /** Decodes an ongoing activity from a guest {@code Notification} if it has {@code FLAG_ONGOING_EVENT} and the extension. */
  static ArtWearOngoing decode(Vm vm, Obj notif, String notifTitle, String notifText, Obj contentIntent) {
    try {
      Object extrasObj = vm.get(DexFile.fieldRef("Landroid/app/Notification;", "Landroid/os/Bundle;", "extras"), notif);
      if (!(extrasObj instanceof Obj extras)) return null;
      if ((int) vm.call(extras, "containsKey", "(Ljava/lang/String;)Z", EXTRA) == 0) return null;
      State s = new State(vm);
      try {
        read(vm, extras, EXTRA, s::activity);
      } catch (RuntimeException ignored) {
        // Unreadable parcel: fall back to the notification's own title, text and contentIntent.
      }
      String title = s.title != null && !s.title.isEmpty() ? s.title : notifTitle;
      Obj touch = s.touch != null ? s.touch : contentIntent;
      return new ArtWearOngoing(title == null ? "" : title, touch, s.templates, s.parts, notifText == null ? "" : notifText);
    } catch (RuntimeException e) {
      return null;
    }
  }

  /** Evaluates the current status text at {@code elapsedRealtimeMs}, substituting {@code #part#} placeholders. */
  String status(long elapsedRealtimeMs) {
    for (String template : templates) {
      String filled = fill(template, elapsedRealtimeMs);
      if (filled != null) return filled;
    }
    return templates.isEmpty() ? fallbackText : "";
  }

  private String fill(String template, long now) {
    StringBuilder out = new StringBuilder();
    int at = 0;
    for (int open; (open = template.indexOf('#', at)) >= 0; ) {
      int close = template.indexOf('#', open + 1);
      if (close < 0) break;
      out.append(template, at, open);
      if (close == open + 1) {
        out.append('#');
      } else {
        Object part = parts.get(template.substring(open + 1, close));
        if (part == null) return null;
        out.append(part instanceof Timer t ? t.text(now) : part);
      }
      at = close + 1;
    }
    return out.append(template, at, template.length()).toString();
  }

  private interface FieldReader {
    void read(String type, int field, Obj parcel, int end);
  }

  private static final class State {
    final Vm vm;
    String title;
    Obj touch;
    List<String> templates = List.of();
    final Map<String, Object> parts = new HashMap<>();

    State(Vm vm) { this.vm = vm; }

    void activity(String type, int field, Obj parcel, int end) {
      switch (field) {
        case 3 -> status(parcel, end);
        case 4 -> {
          Object pi = vm.call(parcel, "readParcelable", "(Ljava/lang/ClassLoader;)Landroid/os/Parcelable;", (Object) null);
          if (pi instanceof Obj o) touch = o;
        }
        case 9 -> {
          Object s = vm.call(parcel, "readString", "()Ljava/lang/String;");
          if (s != null) title = String.valueOf(Vm.ref(s));
        }
        default -> {}
      }
    }

    private void status(Obj parcel, int end) {
      object(vm, parcel, end, (t, field, in, to) -> {
        if (field == 1) {
          int n = (int) vm.call(in, "readInt", "()I");
          if (n > 0 && (int) vm.call(in, "readInt", "()I") == 4) { // VersionedParcel.TYPE_STRING
            List<String> list = new ArrayList<>(n);
            for (int i = 0; i < n; i++) {
              Object s = vm.call(in, "readString", "()Ljava/lang/String;");
              list.add(s == null ? "" : String.valueOf(Vm.ref(s)));
            }
            templates = list;
          }
        } else if (field == 2) {
          Object b = vm.call(in, "readBundle", "(Ljava/lang/ClassLoader;)Landroid/os/Bundle;", (Object) null);
          if (b instanceof Obj bundle) {
            Object keys = vm.call(bundle, "keySet", "()Ljava/util/Set;");
            for (Object k : Beans.list(vm, keys)) {
              String name = String.valueOf(Vm.ref(k));
              part(bundle, name);
            }
          }
        }
      });
    }

    private void part(Obj bundle, String name) {
      long[] timer = {0, 0, -1};
      String type = read(vm, bundle, name, (t, field, p, end) -> {
        if (!t.contains("TimerStatusPart")) {
          if (field == 1) {
            Object s = vm.call(p, "readString", "()Ljava/lang/String;");
            parts.put(name, s == null ? "" : String.valueOf(Vm.ref(s)));
          }
        } else if (field == 1) {
          timer[0] = (long) vm.call(p, "readLong", "()J");
        } else if (field == 2) {
          timer[1] = (int) vm.call(p, "readInt", "()I");
        } else if (field == 3) {
          timer[2] = (long) vm.call(p, "readLong", "()J");
        }
      });
      if (type == null) return;
      if (type.contains("TimerStatusPart")) parts.put(name, new Timer(timer[0], timer[1] != 0, timer[2]));
      else if (type.contains("TextStatusPart")) parts.putIfAbsent(name, "");
    }
  }

  /** Reads a VersionedParcelable stored via {@code ParcelUtils.putVersionedParcelable} (key {@code "a"} inside a sub-Bundle). */
  private static String read(Vm vm, Obj from, String key, FieldReader reader) {
    Object innerObj = vm.call(from, "getBundle", "(Ljava/lang/String;)Landroid/os/Bundle;", key);
    if (!(innerObj instanceof Obj inner)) return null;
    Object heldObj = vm.call(inner, "getParcelable", "(Ljava/lang/String;)Landroid/os/Parcelable;", "a");
    if (!(heldObj instanceof Obj held)) return null;
    Obj parcel = (Obj) vm.callStatic(Parcels.TYPE, "obtain", "()" + Parcels.TYPE);
    try {
      vm.call(held, "writeToParcel", "(" + Parcels.TYPE + "I)V", parcel, 0);
      int end = (int) vm.call(parcel, "dataPosition", "()I");
      vm.call(parcel, "setDataPosition", "(I)V", 0);
      return object(vm, parcel, end, reader);
    } finally {
      vm.call(parcel, "recycle", "()V");
    }
  }

  /** VersionedParcelParcel wire format: UTF-16 class name, then (size, fieldNumber, value) records up to {@code end}. */
  static String object(Vm vm, Obj parcel, int end, FieldReader reader) {
    Object typeObj = vm.call(parcel, "readString", "()Ljava/lang/String;");
    if (typeObj == null) return null;
    String type = String.valueOf(Vm.ref(typeObj));
    for (int at = (int) vm.call(parcel, "dataPosition", "()I"); at < end; ) {
      vm.call(parcel, "setDataPosition", "(I)V", at);
      int size = (int) vm.call(parcel, "readInt", "()I");
      if (size < 8) break;
      int field = (int) vm.call(parcel, "readInt", "()I");
      reader.read(type, field, parcel, at + size);
      at += size;
    }
    return type;
  }
}
