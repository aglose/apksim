package dev.apksim;

import static org.robolectric.Shadows.shadowOf;
import static org.robolectric.util.ReflectionHelpers.ClassParameter.from;

import android.app.Application;
import android.app.Notification;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.RemoteInput;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ApplicationInfo;
import android.content.pm.ResolveInfo;
import android.os.Bundle;
import android.os.Handler;
import android.os.SystemClock;
import android.service.notification.StatusBarNotification;
import java.util.ArrayList;
import java.util.Comparator;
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
    // In the order they were posted: the banner that stays is the newest's, which a click on it opens (`last`).
    StatusBarNotification[] all = manager.getActiveNotifications();
    java.util.Arrays.sort(all, Comparator.comparingLong(ShadowSimNotificationManager::order));
    for (StatusBarNotification sbn : all) {
      Notification n = sbn.getNotification();
      if (seen.put(n, Boolean.TRUE) != null) continue;
      if (!allowed()) {
        System.err.println("[apksim] notification not shown, POST_NOTIFICATIONS is not granted: " + title(n));
        // A device drops it, so the app does not find it among its active ones; a foreground service's stays.
        if ((n.flags & Notification.FLAG_FOREGROUND_SERVICE) == 0) manager.cancel(sbn.getTag(), sbn.getId());
        continue;
      }
      System.err.println("[apksim] notification: " + title(n) + " — " + text(n));
      // Not for a summary beside its group, which `last` leaves out too.
      if (inShade(sbn, all)) SimWindow.showBanner(label(), title(n), text(n));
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

  /** notifications: those posted, numbered; notifications open N|last; notifications reply N|last TEXT; notifications clear. */
  String run(String[] a) {
    List<StatusBarNotification> all = List.of(manager.getActiveNotifications());
    String op = a.length > 1 ? a[1] : "list";
    switch (op) {
      case "open" -> {
        StatusBarNotification n = a.length > 2 ? find(all, a[2]) : find(all, "last");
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
        StatusBarNotification n = a.length > 3 ? find(all, a[2]) : null;
        if (n == null) return Answers.failed("no such notification");
        List<Notification.Action> actions = actions(n.getNotification());
        int i = Integer.parseInt(a[3]) - 1;
        if (i < 0 || i >= actions.size() || actions.get(i).actionIntent == null) return Answers.failed("no such action");
        return press(actions.get(i));
      }
      case "actions" -> {
        // actions N|KEY|last: the buttons, numbered as `action` takes them, and what those that take a text offer.
        StatusBarNotification n = a.length > 2 ? find(all, a[2]) : null;
        if (n == null) return Answers.failed("no such notification");
        StringBuilder out = new StringBuilder();
        int i = 0;
        for (Notification.Action action : actions(n.getNotification())) {
          out.append(out.isEmpty() ? "" : " ; ").append(++i).append(": ").append(action.title);
          RemoteInput input = input(action);
          if (input == null) continue;
          out.append(input.getAllowFreeFormInput() ? " (takes a text" : " (takes a choice");
          if (input.getChoices() != null) out.append(": ").append(String.join(", ", input.getChoices()));
          out.append(')');
        }
        return out.isEmpty() ? "none" : out.toString();
      }
      case "ongoing" -> {
        // ongoing [N]: a watch app's ongoing activities, newest first, with their status now; N: tapped, as on the watch face.
        List<WearOngoing> list = ongoing();
        if (a.length > 2) {
          for (int i = 0; i < list.size(); i++) if (a[2].equals(String.valueOf(i + 1))) return touch(list.get(i));
          return Answers.failed("no such ongoing activity");
        }
        StringBuilder out = new StringBuilder();
        for (WearOngoing o : list) {
          out.append(out.isEmpty() ? "" : " ; ").append(list.indexOf(o) + 1).append(": ").append(o.title).append(" — ")
              .append(o.status(SystemClock.elapsedRealtime()));
        }
        return out.isEmpty() ? "none" : out.toString();
      }
      case "reply" -> {
        // reply N|KEY|last TEXT: TEXT typed under the first action that takes one, and sent.
        StatusBarNotification n = a.length > 3 ? find(all, a[2]) : null;
        if (a.length < 4) return Answers.failed("usage: notifications reply N|KEY|last TEXT");
        if (n == null) return Answers.failed("no such notification");
        for (Notification.Action action : actions(n.getNotification())) {
          if (input(action) != null) return reply(action, String.join(" ", List.of(a).subList(3, a.length)));
        }
        return Answers.failed("it takes no reply");
      }
      case "dismiss" -> {
        // dismiss KEY: swiped away in the shade (or "Clear all"): gone unless ongoing, and its deleteIntent sent.
        StatusBarNotification n = a.length > 2 ? at(all, a[2]) : null;
        if (n == null) return Answers.failed("no such notification");
        return dismiss(n);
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
        return Answers.failed("usage: notifications [list | open N|KEY|last | clear | watch | shell | actions N|KEY|last | action KEY N | reply N|KEY|last TEXT | ongoing [N] | dismiss KEY]");
      }
    }
  }

  private StatusBarNotification find(List<StatusBarNotification> all, String which) {
    if (!which.equals("last")) return at(all, which);
    // The newest of those shown now: the banner's is a moment old, and may have been taken back.
    return shown().stream().max(Comparator.comparingLong(ShadowSimNotificationManager::order)).orElse(null);
  }

  /** The ongoing activities (androidx.wear.ongoing) among those shown, newest first. */
  List<WearOngoing> ongoing() {
    return WearOngoing.of(shown(), app.getClassLoader());
  }

  String touch(WearOngoing o) {
    if (o.touch == null) return Answers.failed("it has no touch intent");
    try {
      send(o.touch, null);
    } catch (PendingIntent.CanceledException e) {
      return Answers.failed("its intent was cancelled");
    }
    return "ok";
  }

  /** What the device shows, as its shade has it: none without the permission, and not the summary of a group that has others. */
  List<StatusBarNotification> shown() {
    if (!allowed()) return List.of();
    StatusBarNotification[] all = manager.getActiveNotifications();
    return java.util.Arrays.stream(all).filter(s -> inShade(s, all)).toList();
  }

  /** Not the summary of a group that has others among {@code all}. */
  private static boolean inShade(StatusBarNotification s, StatusBarNotification[] all) {
    String group = s.getNotification().getGroup();
    return (s.getNotification().flags & Notification.FLAG_GROUP_SUMMARY) == 0 || group == null
        || java.util.Arrays.stream(all).noneMatch(o -> o != s && group.equals(o.getNotification().getGroup()));
  }

  /** The keys and post times of {@link #shown}, as one string: another one means something was posted, changed or taken back. {@code ongoing}: of ongoing activities alone. */
  String shownKeys(boolean ongoing) {
    StringBuilder keys = new StringBuilder();
    for (StatusBarNotification s : shown()) {
      if (ongoing && !WearOngoing.is(s.getNotification())) continue;
      keys.append(s.getKey()).append('@').append(ShadowSimNotificationManager.order(s)).append(';');
    }
    return keys.toString();
  }

  static boolean clearable(StatusBarNotification sbn) {
    return (sbn.getNotification().flags & (Notification.FLAG_ONGOING_EVENT | Notification.FLAG_NO_CLEAR)) == 0;
  }

  /** Swiped away in the shade: gone unless ongoing, and its deleteIntent sent. */
  String dismiss(StatusBarNotification sbn) {
    if (!clearable(sbn)) return Answers.failed("ongoing");
    manager.cancel(sbn.getTag(), sbn.getId());
    dropSummary(sbn);
    PendingIntent told = sbn.getNotification().deleteIntent;
    if (told != null) {
      try {
        told.send();
      } catch (PendingIntent.CanceledException e) {
        // nothing to tell
      }
    }
    return "ok";
  }

  /** The user has taken away {@code gone}, the last of its group: the group's summary goes with it, as in a device's shade. */
  private void dropSummary(StatusBarNotification gone) {
    String group = gone.getNotification().getGroup();
    if (group == null) return;
    List<StatusBarNotification> left = java.util.Arrays.stream(manager.getActiveNotifications())
        .filter(o -> group.equals(o.getNotification().getGroup()) && !o.getKey().equals(gone.getKey())).toList();
    if (left.size() == 1 && (left.get(0).getNotification().flags & Notification.FLAG_GROUP_SUMMARY) != 0) dismiss(left.get(0));
  }

  String press(Notification.Action action) {
    if (action.actionIntent == null) return Answers.failed("no such action");
    try {
      send(action.actionIntent, null);
    } catch (PendingIntent.CanceledException e) {
      return Answers.failed("its intent was cancelled");
    }
    return "ok";
  }

  /** An icon of the notification's, from the app's resources. */
  android.graphics.drawable.Drawable load(android.graphics.drawable.Icon icon) {
    return icon.loadDrawable(app);
  }

  /** The actions the device offers: a watch has a notification's own for watches (WearableExtender) in place of the others. */
  static List<Notification.Action> actions(Notification n) {
    if (Device.current().watch()) {
      List<Notification.Action> watch = new Notification.WearableExtender(n).getActions();
      if (!watch.isEmpty()) return watch;
    }
    return n.actions == null ? List.of() : List.of(n.actions);
  }

  /** What an action asks a text for (the first RemoteInput that is not for pictures and the like alone), or null. */
  static RemoteInput input(Notification.Action action) {
    RemoteInput[] inputs = action.getRemoteInputs();  // without those for data only
    return inputs == null || inputs.length == 0 ? null : inputs[0];
  }

  /** {@link #reply(Notification.Action, String, boolean)} for a text of which nobody says which it was: one of the choices is taken for that. */
  String reply(Notification.Action action, String text) {
    return reply(action, text, choices(action).contains(text));
  }

  private static List<String> choices(Notification.Action action) {
    CharSequence[] choices = input(action).getChoices();
    List<String> out = new ArrayList<>();
    if (choices != null) for (CharSequence c : choices) out.add(c.toString());
    return out;
  }

  /**
   * Sends {@code text} as the system UI does once it is typed, or picked from the choices ({@code choice}). The notification stays as it is
   * until the app posts it again.
   */
  String reply(Notification.Action action, String text, boolean choice) {
    RemoteInput input = input(action);
    if (!choice && !input.getAllowFreeFormInput()) return Answers.failed("error: it takes only " + String.join(", ", choices(action)));
    if (action.actionIntent == null) return Answers.failed("no such action");
    Intent filled = new Intent().addFlags(Intent.FLAG_RECEIVER_FOREGROUND);
    Bundle results = new Bundle();
    results.putCharSequence(input.getResultKey(), text);
    RemoteInput.addResultsToIntent(action.getRemoteInputs(), filled, results);
    RemoteInput.setResultsSource(filled, choice ? RemoteInput.SOURCE_CHOICE : RemoteInput.SOURCE_FREE_FORM_INPUT);
    try {
      send(action.actionIntent, filled);
    } catch (PendingIntent.CanceledException e) {
      return Answers.failed("its intent was cancelled");
    }
    // As on a device, where the app is started and finds no text.
    return action.actionIntent.isImmutable() ? "sent, but the app does not get the text: its PendingIntent is FLAG_IMMUTABLE" : "ok";
  }

  String open(StatusBarNotification sbn) {
    SimWindow.hideBanner();
    Notification n = sbn.getNotification();
    if ((n.flags & Notification.FLAG_AUTO_CANCEL) != 0) {
      manager.cancel(sbn.getTag(), sbn.getId());
      dropSummary(sbn);
    }
    PendingIntent intent = n.contentIntent;
    if (intent == null) return Answers.failed("the notification has no action: " + title(n));
    if (Host.locked()) toFront.run();  // whatever it starts; a button only for an activity of the app
    try {
      send(intent, null);
    } catch (PendingIntent.CanceledException e) {
      return Answers.failed("its intent was cancelled");
    }
    return "opened: " + title(n);
  }

  /**
   * A tap's intent. One that starts an activity of the app brings it back from the home or lock screen, as the started
   * activity's task comes to the front on a device; a broadcast's or a service's, or another app's activity (a web page
   * in the browser), leaves the app where it is ({@link #open} unlocks first). {@code fillIn}: what a reply adds to it, or null.
   */
  private void send(PendingIntent intent, Intent fillIn) throws PendingIntent.CanceledException {
    if (!shadowOf(intent).isActivity()) {
      // Android 12 stops an app that targets it from starting an activity this way (a notification trampoline).
      if (watched && app.getApplicationInfo().targetSdkVersion < 31) tapUntil = System.nanoTime() + 5_000_000_000L;
      intent.send(app, 0, fillIn);
      return;
    }
    // Asked before the app comes to the front, which a cancelled intent does not do.
    if (shadowOf(intent).isCanceled()) throw new PendingIntent.CanceledException();
    ResolveInfo to = app.getPackageManager().resolveActivity(shadowOf(intent).getSavedIntent(), 0);
    boolean local = to != null && app.getPackageName().equals(to.activityInfo.packageName);
    if (local) toFront.run();
    // As PendingIntent.send(), but for no result: Robolectric's own passes request code 0, which Host takes for a start
    // for a result, and so made a second copy of a singleTask activity where the running one gets onNewIntent.
    AppTasks.sent(null, () -> ReflectionHelpers.callInstanceMethod(ShadowPendingIntent.class, shadowOf(intent), "send",
        from(Context.class, app), from(int.class, 0), from(Intent.class, fillIn), from(PendingIntent.OnFinished.class, null),
        from(Handler.class, null), from(String.class, null), from(Bundle.class, null), from(int.class, -1)));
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
        for (Notification.Action action : actions(n)) actions.put(String.valueOf(action.title));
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

  String label() {
    return String.valueOf(app.getApplicationInfo().loadLabel(app.getPackageManager()));
  }

  static String title(Notification n) {
    CharSequence t = n.extras.getCharSequence(Notification.EXTRA_TITLE);
    return t == null ? "" : t.toString();
  }

  static String text(Notification n) {
    CharSequence t = n.extras.getCharSequence(Notification.EXTRA_TEXT);
    return t == null ? "" : t.toString();
  }
}
