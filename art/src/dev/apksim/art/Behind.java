package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.List;
import java.util.Set;

/**
 * The app behind the phone's home or lock screen: its activities are stopped, with their state saved, and the process stays. The phone is {@link #locked}
 * also while an activity of the app is over the lock screen ({@link #cover}), and the app is not {@link #away} then.
 */
final class Behind {
  private final Framework fw;
  private final List<Screen> visible = new ArrayList<>(); // what was started when the app left, top first
  boolean away, locked;
  boolean home; // on a locked phone: the home screen is over the app
  private Screen launcherBack;
  private final List<Runnable> held = new ArrayList<>(); // until the phone is unlocked
  private final List<Runnable> cancelled = new ArrayList<>(), dismissed = new ArrayList<>(); // who asked for the unlocking hears either

  void resumeScenario() {
    if (launcherBack != null && launcherBack == fw.stack.peek() && away && !locked
        && !launcherBack.started && !launcherBack.finishing) back();
  }

  Behind(Framework fw) { this.fw = fw; }

  /** The screen goes off, and on again with the lock screen: the app stops as it does behind the home screen, and may come back over the lock screen. */
  void lock() {
    launcherBack = null;
    home = locked ? home : away;
    locked = true;
    answer(cancelled);
    fw.cancelStreamInput(); // also when the launcher was on the screen
    fw.launcher.hideForLock();
    if (!away) leave(false, false);
    else if (fw.vm.processes != null) fw.vm.processes.processStateChanged();
    cover();
  }

  /** The user goes home, or the app moves its own task to the back. */
  void leave(boolean user) { leave(user, locked); }

  private void leave(boolean user, boolean underHome) {
    launcherBack = null;
    Screen top = fw.stack.peek();
    if (away) {
      if (user && !locked && fw.launcher.enabled()) fw.launcher.enter(true);
      return;
    }
    fw.cancelStreamInput();
    if (top == null) {
      if (fw.launcher.enabled()) {
        away = true;
        if (!locked) fw.launcher.enter(user);
      }
      return;
    }
    // No finger stays on what is no longer there. The app hears of it while it is still on the screen.
    fw.commands.cancelInput();
    fw.windows.cancelInput();
    away = true;
    home = underHome;
    if (user) top.leaving = true;
    fw.keyboard(false);
    visible.clear();
    for (Screen s : fw.stack) if (s.started) visible.add(s);
    fw.pause(top);
    for (Screen s : visible) fw.stop(s);
    for (Object to : fw.trimmed()) if (fw.vm.hasMethod(to, "onTrimMemory", "(I)V")) fw.vm.call(to, "onTrimMemory", "(I)V", 20); // TRIM_MEMORY_UI_HIDDEN
    if (!locked && fw.launcher.enabled()) fw.launcher.enter(user);
    if (fw.vm.processes != null) fw.vm.processes.processStateChanged();
  }

  /** The app comes back to the front as it was, and the phone is unlocked. */
  void back() { back(() -> {}); }

  /**
   * The same, and START places the activity that it comes back for. That runs while the app is
   * still stopped, as on a phone: one that START covers or finishes is not resumed first, and one that gets an intent
   * has it before its onResume.
   */
  void back(Runnable start) {
    launcherBack = null;
    if (!away && !locked) {
      start.run();
      return;
    }
    if (fw.stack.isEmpty() && fw.launcher.enabled()) {
      if (locked) {
        unlock();
        fw.launcher.showDefault();
      }
      start.run();
      return;
    }
    fw.launcher.leave();
    away = false;
    unlock();
    Screen before = fw.stack.peek();
    start.run();
    Screen top = fw.stack.peek();
    if (top == before || top != null && !fw.covers(top))
      for (int i = visible.size() - 1; i >= 0; i--) if (fw.stack.contains(visible.get(i)) && !visible.get(i).recreate) fw.restart(visible.get(i));
    if (top != null && !top.recreate && !top.resumed) { // otherwise a new one is made on the next turn
      fw.restart(top);
      fw.resume(top);
    }
    fw.dirty = true;
    if (fw.vm.processes != null) fw.vm.processes.processStateChanged();
  }

  /** On the app's word: its task comes up from behind the home screen, but the lock screen stays. */
  void front() {
    home = false;
    if (!locked) { back(); return; }
    cover();
    if (fw.vm.processes != null) fw.vm.processes.processStateChanged();
  }

  /** Every way out of the lock screen: what waits for it goes on with the next turn. */
  void unlock() {
    locked = false;
    answer(dismissed);
    for (Runnable r : held) fw.loopers.postMain(() -> unlocked(r));
    held.clear();
  }

  /** Now, or once the phone is unlocked. */
  void unlocked(Runnable task) {
    if (locked) held.add(task);
    else task.run();
  }

  /** On the user's word, who has just tapped or asked for something: if that starts an activity, the phone is unlocked for it. */
  void open() {
    if (locked && !fw.pending.isEmpty()) back();
    fw.tick(); // from behind the home screen the start itself brings the app back
  }

  /**
   * What a locked phone shows of the app, as AOSP 16's KeyguardController has it. The top activity decides (updateVisibility): one that may be over the
   * lock screen is, and with it each that it lets through and that may, too (checkKeyguardVisibility). The others are stopped behind the lock screen,
   * and come up with the unlocking. One that the app starts has resumed by now, as one that is launched to be stopped does there.
   * After each start and end, and on every turn of a locked phone, as a flag may have changed.
   */
  void cover() {
    if (!locked || !fw.stack.isEmpty() && fw.stack.peek().finishing) return; // its end comes here
    List<Screen> seen = new ArrayList<>(); // on an unlocked phone, top first
    for (Screen s : fw.stack) {
      if (s.finishing) continue;
      seen.add(s);
      if (fw.covers(s)) break;
    }
    Screen top = seen.isEmpty() ? null : seen.get(0);
    boolean over = top != null && !home && overLock(top), same = over != away && (!over || top.resumed || top.recreate);
    for (Screen s : seen) same &= s.recreate || s.started == (over && overLock(s));
    visible.clear();
    visible.addAll(seen);
    if (same) return;
    if (!over && !away) {
      fw.cancelStreamInput();
      fw.commands.cancelInput();
      fw.windows.cancelInput();
      fw.keyboard(false);
    }
    away = !over;
    for (Screen s : seen) if (!over || !overLock(s)) {
      fw.pause(s);
      fw.stop(s);
    }
    if (over) {
      for (int i = seen.size() - 1; i >= 0; i--) if (!seen.get(i).recreate && overLock(seen.get(i))) fw.restart(seen.get(i));
      if (!top.recreate && !top.resumed) fw.resume(top);
    }
    fw.dirty = true;
    if (fw.vm.processes != null) fw.vm.processes.processStateChanged();
  }

  /** ActivityRecord.canShowWhenLocked, or FLAG_DISMISS_KEYGUARD on a phone without a PIN (canShowWhileOccluded). */
  private boolean overLock(Screen s) {
    if (s.showsWhenLocked() || s.asks(0x00400000) && !Biometrics.of(fw.vm).secure()) return true;
    if (!s.inheritsShowWhenLocked()) return false;
    boolean next = false;
    for (Screen below : fw.stack) {
      if (next) return below.showsWhenLocked();
      next = below == s;
    }
    return false;
  }

  /** KeyguardManager.requestDismissKeyguard, as KeyguardController.dismissKeyguard: at once without a PIN, else once the user unlocks the phone. */
  void dismiss(Obj activity, Obj callback) {
    fw.loopers.postMain(() -> {
      Screen from = Launches.screen(activity);
      boolean seen = false;
      if (locked && !home) for (Screen s : fw.stack) {
        if (s.finishing) continue;
        seen = s == from;
        if (seen || !s.translucent()) break;
      }
      if (!seen) tell(from, callback, "onDismissError");
      else {
        dismissed.add(() -> tell(from, callback, "onDismissSucceeded"));
        cancelled.add(() -> tell(from, callback, "onDismissCancelled"));
        if (!Biometrics.of(fw.vm).secure()) back();
      }
    });
  }

  private void tell(Screen from, Obj callback, String how) {
    if (callback != null && fw.stack.contains(from) && fw.vm.hasMethod(callback, how, "()V")) fw.vm.call(callback, how, "()V");
  }

  private void answer(List<Runnable> answers) {
    for (Runnable r : answers) fw.loopers.postMain(r);
    dismissed.clear();
    cancelled.clear();
  }

  /** Back leaves the first screen of an app that the launcher opened alive, and shows the launcher (Android 12 and later). */
  boolean backed(Screen caller) {
    Screen s = caller.now();
    Intents i = Intents.of(s.intent);
    if (away || fw.stack.size() != 1 || fw.stack.peek() != s || !"android.intent.action.MAIN".equals(i.action)
        || i.categories == null || !i.categories.contains("android.intent.category.LAUNCHER")) return false; // a LEANBACK_LAUNCHER one finishes
    // Out of the key's dispatch, and only if nothing has happened to the activity since.
    fw.loopers.postMain(() -> {
      if (!away && fw.stack.size() == 1 && fw.stack.peek() == s && !s.finishing) {
        leave(false);
        launcherBack = s;
      }
    });
    return true;
  }

  /** Commands that say or change something while the app is not on the screen. */
  private static final Set<String> ANYTIME = Set.of("config", "display", "frames", "fps", "renderer", "resume", "home", "lock", "unlock",
      "activity", "stack", "open", "logcat", "stats", "permission", "process-death", "shot", "redraw", "nodes", "ping",
      "jobs", "services", "alarms", "clipboard", "memory", "tasks", "windows", "network", "biometrics", "camera", "sensor", "thermal", "battery", "debug", "appearance", "locale", "fontscale", "timezone",
      "animscale", "clock", "sysbars", "system", "tabshell", "settings", "device", "rotate", "launcher", "notifications", "tile",
      "watchface", "complication", "widget", "ambient", "restart", "autofill", "push", "data");
  private static final Set<String> LAUNCHER_INPUT = Set.of("tap", "tap-text", "swipe", "drag", "touch", "rotary", "wheel",
      "back", "key", "type", "type64");
  boolean refuses(String verb) {
    if (!away) return false;
    if (ANYTIME.contains(verb)) return false;
    return !(fw.launcher.isShown() && LAUNCHER_INPUT.contains(verb));
  }
}
