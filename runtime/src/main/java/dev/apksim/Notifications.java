package dev.apksim;

import static org.robolectric.Shadows.shadowOf;
import static org.robolectric.util.ReflectionHelpers.ClassParameter.from;

import android.app.Application;
import android.app.Notification;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ApplicationInfo;
import android.content.pm.ResolveInfo;
import android.os.Bundle;
import android.os.Handler;
import android.service.notification.StatusBarNotification;
import java.util.IdentityHashMap;
import java.util.List;
import java.util.Map;
import org.robolectric.shadows.ShadowPendingIntent;
import org.robolectric.util.ReflectionHelpers;

/**
 * Notifications the app posts. Robolectric keeps them in a list nobody looks at; here each new one shows as a
 * heads-up banner on the window (a click opens it, as tapping a notification does) and in the log, and the
 * `notifications` command lists and opens them, headless too. As on Android 13+, an app targeting 33+ needs
 * POST_NOTIFICATIONS for its notifications to be seen.
 *
 * <p>For the system shell (`apksim os`, native/shell.m), which draws the status bar's icons, heads-up notifications and
 * the notification shade: {@code notifications watch} makes each change to what is shown print
 * {@code [apksim] system: notifications}, and {@code notifications shell} answers them all as base64 of a JSON array
 * (key, title, text, big text, sub text, time, ongoing, progress, the small icon as a white PNG, its color, the action
 * titles, whether it pops up as a heads-up); {@code open}, {@code action} and {@code dismiss} take a notification's key.
 */
final class Notifications {
  private final Application app;
  /** Brings the app back from the home or lock screen; nothing when it is in front (DeviceControls.show). */
  private final Runnable toFront;
  private final NotificationManager manager;
  private final Map<Notification, Boolean> seen = new IdentityHashMap<>();
  private StatusBarNotification lastShown;
  /** The shell asked to hear of changes (`notifications watch`), and what it last heard. */
  private boolean watched;
  private String watchedSignature = "";
  /** Until when (System.nanoTime) an activity started by a tap's broadcast or service brings the app forward; 0 for none. */
  private long tapUntil;

  Notifications(Application app, Runnable toFront) {
    this.app = app;
    this.toFront = toFront;
    manager = app.getSystemService(NotificationManager.class);
  }

  void tick() {
    if (watched) {
      // What the shell shows: the keys and post times of those allowed, as one string; a change prints a line for it.
      StringBuilder sig = new StringBuilder();
      if (allowed()) {
        for (StatusBarNotification sbn : manager.getActiveNotifications()) {
          sig.append(sbn.getKey()).append('@').append(sbn.getPostTime()).append(';');
        }
      }
      if (!sig.toString().equals(watchedSignature)) {
        watchedSignature = sig.toString();
        System.err.println("[apksim] system: notifications");
      }
    }
    for (StatusBarNotification sbn : manager.getActiveNotifications()) {
      Notification n = sbn.getNotification();
      if (seen.put(n, Boolean.TRUE) != null) continue;
      if (!allowed()) {
        System.err.println("[apksim] notification not shown, POST_NOTIFICATIONS is not granted: " + title(n));
        // A device drops it, so the app does not find it among its active ones; a foreground service's stays.
        if ((n.flags & Notification.FLAG_FOREGROUND_SERVICE) == 0) manager.cancel(sbn.getTag(), sbn.getId());
        continue;
      }
      System.err.println("[apksim] notification: " + title(n) + " — " + text(n));
      lastShown = sbn;
      SimWindow.showBanner(label(), title(n), text(n));
    }
  }

  private boolean allowed() {
    return allowed(app);
  }

  /** Whether the app's notifications are shown; NotificationManager answers by it too (ShadowSimNotificationManager). */
  static boolean allowed(Application app) {
    ApplicationInfo info = app.getApplicationInfo();
    return info.targetSdkVersion < 33
        || app.checkSelfPermission("android.permission.POST_NOTIFICATIONS") == PackageManager.PERMISSION_GRANTED;
  }

  /** notifications: those posted, numbered; notifications open N|last; notifications clear. */
  String run(String[] a) {
    List<StatusBarNotification> all = List.of(manager.getActiveNotifications());
    String op = a.length > 1 ? a[1] : "list";
    switch (op) {
      case "open" -> {
        StatusBarNotification n = a.length > 2 && !a[2].equals("last") ? at(all, a[2]) : lastShown;
        if (n == null) return Answers.failed("no such notification");
        return open(n);
      }
      case "watch" -> {
        watched = true;
        watchedSignature = "";  // the next tick tells the shell what there is now
        return "ok";
      }
      case "shell" -> {
        return shellList(allowed() ? all : List.of());
      }
      case "action" -> {
        // action KEY N: the notification's Nth action button (from 1), as tapping it in the shade.
        StatusBarNotification n = a.length > 3 ? at(all, a[2]) : null;
        if (n == null) return Answers.failed("no such notification");
        Notification.Action[] actions = n.getNotification().actions;
        int i = Integer.parseInt(a[3]) - 1;
        if (actions == null || i < 0 || i >= actions.length || actions[i].actionIntent == null) return Answers.failed("no such action");
        try {
          send(actions[i].actionIntent);
        } catch (PendingIntent.CanceledException e) {
          return Answers.failed("its intent was cancelled");
        }
        return "ok";
      }
      case "dismiss" -> {
        // dismiss KEY: swiped away in the shade (or "Clear all"): gone unless ongoing, and its deleteIntent sent.
        StatusBarNotification n = a.length > 2 ? at(all, a[2]) : null;
        if (n == null) return Answers.failed("no such notification");
        Notification no = n.getNotification();
        if ((no.flags & (Notification.FLAG_ONGOING_EVENT | Notification.FLAG_NO_CLEAR)) != 0) return Answers.failed("ongoing");
        manager.cancel(n.getTag(), n.getId());
        if (no.deleteIntent != null) {
          try {
            no.deleteIntent.send();
          } catch (PendingIntent.CanceledException e) {
            // nothing to tell
          }
        }
        return "ok";
      }
      case "clear" -> {
        manager.cancelAll();
        return "ok";
      }
      case "list", "status" -> {
        if (all.isEmpty()) return "none";
        StringBuilder out = new StringBuilder();
        for (int i = 0; i < all.size(); i++) {
          if (i > 0) out.append(" ; ");
          Notification n = all.get(i).getNotification();
          out.append(i + 1).append(": ").append(title(n)).append(" — ").append(text(n));
        }
        return out.toString();
      }
      default -> {
        return Answers.failed("usage: notifications [list | open N|KEY|last | clear | watch | shell | action KEY N | dismiss KEY]");
      }
    }
  }

  /** The banner was clicked. */
  String openLast() {
    return lastShown == null ? "no notification" : open(lastShown);
  }

  private String open(StatusBarNotification sbn) {
    SimWindow.hideBanner();
    Notification n = sbn.getNotification();
    if ((n.flags & Notification.FLAG_AUTO_CANCEL) != 0) manager.cancel(sbn.getTag(), sbn.getId());
    PendingIntent intent = n.contentIntent;
    if (intent == null) return Answers.failed("the notification has no action: " + title(n));
    try {
      send(intent);
    } catch (PendingIntent.CanceledException e) {
      return Answers.failed("its intent was cancelled");
    }
    return "opened: " + title(n);
  }

  /**
   * A tap's intent. One that starts an activity of the app brings it back from the home or lock screen, as the started
   * activity's task comes to the front on a device; a broadcast's or a service's, or another app's activity (a web page
   * in the browser), leaves the app where it is.
   */
  private void send(PendingIntent intent) throws PendingIntent.CanceledException {
    if (!shadowOf(intent).isActivity()) {
      // Android 12 stops an app that targets it from starting an activity this way (a notification trampoline).
      if (watched && app.getApplicationInfo().targetSdkVersion < 31) tapUntil = System.nanoTime() + 5_000_000_000L;
      intent.send();
      return;
    }
    ResolveInfo to = app.getPackageManager().resolveActivity(shadowOf(intent).getSavedIntent(), 0);
    boolean local = to != null && app.getPackageName().equals(to.activityInfo.packageName);
    if (local) toFront.run();
    // As PendingIntent.send(), but for no result: Robolectric's own passes request code 0, which Host takes for a start
    // for a result, and so made a second copy of a singleTask activity where the running one gets onNewIntent.
    ReflectionHelpers.callInstanceMethod(ShadowPendingIntent.class, shadowOf(intent), "send",
        from(Context.class, app), from(int.class, 0), from(Intent.class, null), from(PendingIntent.OnFinished.class, null),
        from(Handler.class, null), from(String.class, null), from(Bundle.class, null), from(int.class, -1));
    if (local && watched) SystemLink.send("foreground");
  }

  /** An activity start the app asked for. Main thread. */
  void started() {
    if (tapUntil == 0) return;
    boolean tapped = System.nanoTime() - tapUntil < 0;
    tapUntil = 0;
    if (!tapped) return;
    toFront.run();
    SystemLink.send("foreground");
  }

  /**
   * A notification by its number in the list (from 1) or by its key (StatusBarNotification.getKey), given as it is or
   * as {@code b64:} and base64 of it (a key holds the notification's tag, which may have spaces; the shell sends that).
   */
  private static StatusBarNotification at(List<StatusBarNotification> all, String which) {
    if (which.startsWith("b64:")) {
      try {
        which = new String(java.util.Base64.getDecoder().decode(which.substring(4)), java.nio.charset.StandardCharsets.UTF_8);
      } catch (IllegalArgumentException e) {
        return null;
      }
    }
    for (StatusBarNotification sbn : all) {
      if (sbn.getKey().equals(which)) return sbn;
    }
    try {
      int i = Integer.parseInt(which) - 1;
      return i >= 0 && i < all.size() ? all.get(i) : null;
    } catch (NumberFormatException e) {
      return null;
    }
  }

  /** The notifications for the shell, as base64 of a JSON array (one line, whatever the texts hold). */
  private String shellList(List<StatusBarNotification> all) {
    org.json.JSONArray out = new org.json.JSONArray();
    for (StatusBarNotification sbn : all) {
      Notification n = sbn.getNotification();
      try {
        org.json.JSONObject o = new org.json.JSONObject();
        o.put("key", sbn.getKey());
        o.put("title", title(n));
        o.put("text", text(n));
        CharSequence big = n.extras.getCharSequence(Notification.EXTRA_BIG_TEXT);
        if (big != null) o.put("bigText", big.toString());
        CharSequence sub = n.extras.getCharSequence(Notification.EXTRA_SUB_TEXT);
        if (sub != null) o.put("subText", sub.toString());
        o.put("when", n.when != 0 ? n.when : sbn.getPostTime());
        o.put("posted", sbn.getPostTime());
        o.put("ongoing", (n.flags & (Notification.FLAG_ONGOING_EVENT | Notification.FLAG_NO_CLEAR)) != 0);
        o.put("color", n.color);
        int max = n.extras.getInt(Notification.EXTRA_PROGRESS_MAX, 0);
        boolean indeterminate = n.extras.getBoolean(Notification.EXTRA_PROGRESS_INDETERMINATE, false);
        if (max > 0 || indeterminate) {
          o.put("progress", indeterminate ? -1 : (double) n.extras.getInt(Notification.EXTRA_PROGRESS, 0) / max);
        }
        org.json.JSONArray actions = new org.json.JSONArray();
        if (n.actions != null) {
          for (Notification.Action action : n.actions) actions.put(String.valueOf(action.title));
        }
        o.put("actions", actions);
        android.app.NotificationChannel channel = n.getChannelId() == null ? null : manager.getNotificationChannel(n.getChannelId());
        int importance = channel != null ? channel.getImportance() : n.priority >= Notification.PRIORITY_HIGH ? 4 : 3;
        o.put("headsUp", importance >= NotificationManager.IMPORTANCE_HIGH || n.fullScreenIntent != null);
        String icon = smallIcon(n);
        if (icon != null) o.put("icon", icon);
        out.put(o);
      } catch (org.json.JSONException | RuntimeException e) {
        System.err.println("[apksim] notifications: cannot describe " + title(n) + ": " + e);
      }
    }
    return java.util.Base64.getEncoder().encodeToString(out.toString().getBytes(java.nio.charset.StandardCharsets.UTF_8));
  }

  /** The small icon, drawn white on transparent (status bar icons are masks) at 48 px, as base64 of a PNG; or null. */
  private String smallIcon(Notification n) {
    android.graphics.drawable.Icon icon = n.getSmallIcon();
    if (icon == null) return null;
    android.graphics.Bitmap b = android.graphics.Bitmap.createBitmap(48, 48, android.graphics.Bitmap.Config.ARGB_8888);
    try {
      android.graphics.drawable.Drawable d = icon.loadDrawable(app);
      if (d == null) return null;
      d = d.mutate();
      d.setColorFilter(new android.graphics.PorterDuffColorFilter(android.graphics.Color.WHITE, android.graphics.PorterDuff.Mode.SRC_IN));
      d.setBounds(0, 0, 48, 48);
      d.draw(new android.graphics.Canvas(b));
      java.io.ByteArrayOutputStream png = new java.io.ByteArrayOutputStream();
      b.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, png);
      return java.util.Base64.getEncoder().encodeToString(png.toByteArray());
    } catch (RuntimeException e) {
      return null;
    } finally {
      b.recycle();
    }
  }

  private String label() {
    return String.valueOf(app.getApplicationInfo().loadLabel(app.getPackageManager()));
  }

  private static String title(Notification n) {
    CharSequence t = n.extras.getCharSequence(Notification.EXTRA_TITLE);
    return t == null ? "" : t.toString();
  }

  private static String text(Notification n) {
    CharSequence t = n.extras.getCharSequence(Notification.EXTRA_TEXT);
    return t == null ? "" : t.toString();
  }
}
