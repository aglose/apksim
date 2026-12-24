package dev.apksim;

import android.app.Notification;
import android.app.PendingIntent;
import android.graphics.drawable.Icon;
import android.os.Bundle;
import android.os.Parcel;
import android.os.Parcelable;
import android.service.notification.StatusBarNotification;
import android.text.format.DateUtils;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * An ongoing activity of the app's: the workout, timer or call that a watch shows on its face and at the top of its apps.
 * {@code androidx.wear.ongoing} puts it into the extras of an ongoing notification as a VersionedParcelable. It is read from
 * its parcel, field by field, as a watch's system does, and not through the app's copy of the library, whose methods R8
 * renames. The numbers below are the {@code @ParcelField}s of OngoingActivityData, OngoingActivityStatus, TextStatusPart and
 * TimerStatusPart (wear-ongoing 1.0.0 to 1.1.1). What it does not say is the notification's. docs/internals/wear-home.md.
 */
final class WearOngoing {
  private static final String EXTRA = "android.wearable.ongoingactivities.EXTENSIONS";

  /** A stopwatch, or a timer that counts down, as the library has it: times of SystemClock.elapsedRealtime, -1 for none. */
  private record Timer(long zero, boolean down, long pausedAt) {
    String text(long now) {
      long ms = (pausedAt >= 0 ? pausedAt : now) - zero;
      long seconds = Math.floorDiv(ms, 1000L);
      if (down) seconds = -seconds;
      return (seconds < 0 ? "-" : "") + DateUtils.formatElapsedTime(Math.abs(seconds));
    }
  }

  final StatusBarNotification notification;
  /** The app's: the classes in the parcels are its own copy's. */
  private final ClassLoader loader;
  Icon icon;
  PendingIntent touch;
  String title;
  private List<String> templates = List.of();
  /** By name, a String or a {@link Timer}. */
  private final Map<String, Object> parts = new HashMap<>();

  /** The ongoing activities among {@code shown}, newest first; those posted in one turn of the main thread have one time, and no order. */
  static List<WearOngoing> of(List<StatusBarNotification> shown, ClassLoader loader) {
    List<WearOngoing> found = new ArrayList<>();
    for (StatusBarNotification sbn : shown) if (is(sbn.getNotification())) found.add(new WearOngoing(sbn, loader));
    found.sort(Comparator.comparingLong((WearOngoing o) -> o.notification.getPostTime()).reversed());
    return found;
  }

  /** The system takes one only from a notification that is ongoing. */
  static boolean is(Notification n) {
    return (n.flags & Notification.FLAG_ONGOING_EVENT) != 0 && n.extras.containsKey(EXTRA);
  }

  private WearOngoing(StatusBarNotification sbn, ClassLoader loader) {
    notification = sbn;
    this.loader = loader;
    Notification n = sbn.getNotification();
    try {
      read(n.extras, EXTRA, this::activity);
    } catch (RuntimeException e) {
      System.err.println("[apksim] an ongoing activity that cannot be read, shown as its notification: " + e);
    }
    if (icon == null) icon = n.getSmallIcon();
    if (touch == null) touch = n.contentIntent;
    if (title == null || title.isEmpty()) title = Notifications.title(n);
  }

  /** Its status at {@code now} (SystemClock.elapsedRealtime), or the notification's text without one. */
  String status(long now) {
    for (String template : templates) {
      String filled = fill(template, now);
      if (filled != null) return filled;
    }
    return templates.isEmpty() ? Notifications.text(notification.getNotification()) : "";
  }

  /** "#name#" is a part and "##" a '#'; null when it names a part that is not there: the next template is for that. */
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

  private void activity(String type, int field, Parcel p, int end) {
    switch (field) {
      case 2 -> icon = p.readParcelable(loader, Icon.class);
      case 3 -> status(p, end);
      case 4 -> touch = p.readParcelable(loader, PendingIntent.class);
      case 9 -> title = p.readString();
      default -> { }  // the animated icon, the LocusId, a number, the category, a time, the description
    }
  }

  private void status(Parcel p, int end) {
    object(p, end, (type, field, in, to) -> {
      if (field == 1) {
        int n = in.readInt();
        if (n > 0 && in.readInt() == 4) {  // VersionedParcel.TYPE_STRING; it can write no other CharSequence
          templates = new ArrayList<>();
          for (int i = 0; i < n; i++) templates.add(in.readString());
        }
      } else if (field == 2) {
        Bundle bundle = in.readBundle(loader);
        for (String name : bundle.keySet()) part(bundle, name);
      }
    });
  }

  private void part(Bundle bundle, String name) {
    long[] timer = {0, 0, -1};
    // What is left at its default is not written.
    String type = read(bundle, name, (t, field, p, end) -> {
      if (!t.contains("TimerStatusPart")) {
        if (field == 1) parts.put(name, String.valueOf(p.readString()));
      } else if (field == 1) {
        timer[0] = p.readLong();
      } else if (field == 2) {
        timer[1] = p.readInt();
      } else if (field == 3) {
        timer[2] = p.readLong();
      }
    });
    if (type == null) return;
    if (type.contains("TimerStatusPart")) parts.put(name, new Timer(timer[0], timer[1] != 0, timer[2]));
    else if (type.contains("TextStatusPart")) parts.putIfAbsent(name, "");
  }

  private interface Field {
    /** {@code p} is at the field's value, which goes up to {@code end}. {@code type}: the class of the object it belongs to. */
    void read(String type, int field, Parcel p, int end);
  }

  /** What ParcelUtils.putVersionedParcelable put into {@code from}: the object's class, or null without one. */
  private String read(Bundle from, String key, Field fields) {
    Bundle inner = from.getBundle(key);
    if (inner == null) return null;
    inner.setClassLoader(loader);
    Parcelable held = inner.getParcelable("a", Parcelable.class);
    if (held == null) return null;
    Parcel p = Parcel.obtain();
    try {
      held.writeToParcel(p, 0);
      int end = p.dataPosition();
      p.setDataPosition(0);
      return object(p, end, fields);
    } finally {
      p.recycle();
    }
  }

  /** VersionedParcelParcel's format: the class's name, then for each field its size (with these two), its number and its value. */
  private static String object(Parcel p, int end, Field fields) {
    String type = p.readString();
    if (type == null) return null;
    for (int at = p.dataPosition(); at < end; ) {
      p.setDataPosition(at);
      int size = p.readInt();
      if (size < 8) break;
      fields.read(type, p.readInt(), p, at + size);
      at += size;
    }
    return type;
  }
}
