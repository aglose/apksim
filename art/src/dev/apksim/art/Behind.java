package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.List;
import java.util.Set;

/** The app behind the phone's home screen: its activities are stopped, with their state saved, and the process stays. */
final class Behind {
  private final Framework fw;
  private final List<Screen> visible = new ArrayList<>(); // what was started when the app left, top first
  boolean away, locked;
  private Screen launcherBack;

  void resumeScenario() {
    if (launcherBack != null && launcherBack == fw.stack.peek() && away && !locked
        && !launcherBack.started && !launcherBack.finishing) back();
  }

  Behind(Framework fw) { this.fw = fw; }

  /** The screen goes off behind the lock screen: the app stops as it does behind the home screen. */
  void lock() {
    launcherBack = null;
    locked = true;
    fw.cancelStreamInput(); // also when the launcher was on the screen
    fw.launcher.hideForLock();
    if (!away) leave(false);
    else if (fw.vm.processes != null) fw.vm.processes.processStateChanged();
  }

  /** The user goes home, or the app moves its own task to the back. */
  void leave(boolean user) {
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

  /** The app comes back to the front as it was. */
  void back() {
    launcherBack = null;
    if (!away) return;
    if (fw.stack.isEmpty() && fw.launcher.enabled()) {
      if (locked) {
        locked = false;
        fw.launcher.showDefault();
      }
      return;
    }
    fw.launcher.leave();
    away = locked = false;
    for (int i = visible.size() - 1; i >= 0; i--) if (fw.stack.contains(visible.get(i)) && !visible.get(i).recreate) fw.restart(visible.get(i));
    Screen top = fw.stack.peek();
    if (top != null && !top.recreate) { // otherwise a new one is made on the next turn
      fw.restart(top);
      fw.resume(top);
    }
    fw.dirty = true;
    if (fw.vm.processes != null) fw.vm.processes.processStateChanged();
  }

  /** Back leaves the first screen of an app that the launcher opened alive, and shows the launcher (Android 12 and later). */
  boolean backed(Screen s) {
    Intents i = Intents.of(s.intent);
    if (away || fw.stack.size() != 1 || fw.stack.peek() != s || !"android.intent.action.MAIN".equals(i.action)
        || i.categories == null || !i.categories.contains("android.intent.category.LAUNCHER")) return false;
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
      "jobs", "services", "alarms", "clipboard", "memory", "tasks", "windows", "network", "biometrics", "camera", "sensor", "appearance", "locale", "fontscale", "timezone",
      "animscale", "clock", "sysbars", "system", "tabshell", "settings", "device", "rotate", "launcher", "notifications", "tile",
      "watchface", "complication", "widget", "ambient", "restart", "autofill");
  private static final Set<String> LAUNCHER_INPUT = Set.of("tap", "tap-text", "swipe", "drag", "touch", "rotary", "wheel",
      "back", "key", "type", "type64");
  boolean refuses(String verb) {
    if (!away) return false;
    if (ANYTIME.contains(verb)) return false;
    return !(fw.launcher.isShown() && LAUNCHER_INPUT.contains(verb));
  }
}
