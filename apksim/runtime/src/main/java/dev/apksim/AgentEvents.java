package dev.apksim;

import android.app.Activity;
import android.view.View;
import android.view.WindowManager;
import java.lang.ref.WeakReference;
import java.util.ArrayDeque;
import java.util.List;
import org.robolectric.shadows.ShadowToast;

/** Optional, instance-local history. Polling clients keep their own sequence number, never consume each other's events. */
final class AgentEvents {
  private record Event(long seq, long time, String kind, String detail) {}
  private final ArrayDeque<Event> history = new ArrayDeque<>();
  private static long sequence;  // stays monotonic across off/on
  private static volatile AgentEvents active;

  // Host only. Do not keep a stopped activity or a dismissed dialog alive.
  private WeakReference<Activity> top;
  private WeakReference<View> dialog;
  private boolean noActivity;
  private int toasts;

  static void note(String kind, String detail) {
    AgentEvents feed = active;
    if (feed != null) feed.append(kind, detail);
  }

  private synchronized void append(String kind, String detail) {
    if (active != this) return;
    if (detail != null && detail.length() > 200) detail = detail.substring(0, 200) + "…";
    if (history.size() == 128) history.removeFirst();
    history.addLast(new Event(++sequence, System.currentTimeMillis(), kind, detail));
  }

  // The roots and top activity Host already has. No tree walk, accessibility calls or extra frames.
  void sample(Activity activity, List<View> roots) {
    if (top == null || top.get() != activity || (activity == null) != noActivity) {
      noActivity = activity == null;
      top = new WeakReference<>(activity);
      append("activity", activity == null ? "none" : AwayActivity.className(activity));
    }
    View focus = Host.keyTarget(roots);
    if (focus != null && (activity == null || activity.getWindow().peekDecorView() == focus
        || !(focus.getLayoutParams() instanceof WindowManager.LayoutParams lp)
        || lp.type != WindowManager.LayoutParams.TYPE_APPLICATION)) focus = null;
    if (dialog != null && (focus == null || dialog.get() != focus)) {
      append("dialog", "dismissed");
      dialog = null;
    }
    if (focus != null && dialog == null) {
      dialog = new WeakReference<>(focus);
      append("dialog", "shown");
    }
    int n = ShadowToast.shownToastCount();
    if (n > toasts) {
      if (n > toasts + 1) append("toast", (n - toasts - 1) + " earlier in the same turn");
      append("toast", ShadowToast.getTextOfLatestToast());
    }
    toasts = n;
  }

  static AgentEvents current() {
    return active;
  }

  static String command(String[] a, Activity activity) {
    String arg = a.length == 1 ? "" : a[1];
    if (a.length <= 2) {
      if (arg.equals("off")) {
        active = null;
        dev.apksim.net.NetFailures.onFailure(null);
        return "ok";
      }
      if (arg.equals("on")) {
        if (active == null) {
          AgentEvents feed = new AgentEvents();
          feed.toasts = ShadowToast.shownToastCount();
          active = feed;
          dev.apksim.net.NetFailures.onFailure(() -> feed.append("network", "request failed"));
          feed.sample(activity, Host.rootViews());
        }
        return "ok";
      }
      try {
        long since = arg.isEmpty() ? 0 : Long.parseLong(arg);
        if (since >= 0) {
          if (active == null) return Answers.failed("error: event feed off (events on to start)");
          dev.apksim.net.NetFailures.settleElapsed();
          return active.read(since);
        }
      } catch (NumberFormatException ignored) {}
    }
    return Answers.failed("error: usage: events [on | off | SEQUENCE]");
  }

  private synchronized String read(long since) {
    long oldest = history.isEmpty() ? sequence + 1 : history.getFirst().seq;
    JsonOut j = new JsonOut(512).obj().kv("next", sequence).kv("missed", Math.max(0, oldest - 1 - since)).key("events").arr();
    for (Event e : history) {
      if (e.seq > since) j.obj().kv("seq", e.seq).kv("timeMs", e.time).kv("kind", e.kind).kv("detail", e.detail).endObj();
    }
    return j.endArr().endObj().b.toString();
  }
}
