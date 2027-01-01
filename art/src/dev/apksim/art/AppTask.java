package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.List;

/** A task outlives a recreation. Its handles never refer to a subsequent launch. */
final class AppTask {
  final int id;
  /** What its first screen was started with, which may be gone. Of the app's screens: not the widgets' home screen ({@link ArtWidgets#joined}). */
  Obj base;
  private volatile boolean removed;

  private AppTask(int id, Obj intent) {
    this.id = id;
    base = Intents.copy(intent);
  }

  static AppTask current(Framework fw) {
    Screen top = fw.stack.peek();
    return top == null || top.task == null || top.task.removed ? null : top.task;
  }

  /**
   * The task that a start goes to if no screen is left when it is made, settled as the app asks for it, as AOSP 16's ActivityStarter does:
   * the one of a screen that is not finishing; else, without NEW_TASK, the caller's own, although it finishes (computeTargetTask); else a new one, null.
   */
  static AppTask asked(Framework fw, Screen from, int flags) {
    while (from != null && from.parent != null) from = from.parent;
    if (from != null && !fw.stack.contains(from)) from = null;
    if (from != null && (!from.finishing || (flags & Launches.NEW_TASK) == 0)) return from.task;
    return alive(fw);
  }

  /** The one of the top screen that is not finishing, or null. */
  private static AppTask alive(Framework fw) {
    for (Screen s : fw.stack) if (!s.finishing && !s.task.removed) return s.task;
    return null;
  }

  static AppTask join(Framework fw, Screen screen, AppTask asked) {
    AppTask task = alive(fw);
    if (task == null) task = asked;
    if (task == null || task.removed) return new AppTask(++fw.lastTaskId, screen.launched);
    ArtWidgets.joined(fw, task, screen);
    return task;
  }

  static List<Obj> handles(Vm vm) {
    var result = new ArrayList<Obj>();
    AppTask task = current(vm.framework);
    if (task != null) {
      Obj handle = vm.allocate("Landroid/app/ActivityManager$AppTask;");
      handle.data = task;
      result.add(handle);
    }
    return result;
  }

  void exclude(boolean value) {
    if (value) Intents.of(base).flags |= 0x00800000;
    else Intents.of(base).flags &= ~0x00800000;
  }

  void remove(Framework fw) {
    removed = true;
    Runnable close = () -> {
      for (Screen s : List.copyOf(fw.stack)) if (s.task == this) s.finish();
    };
    if (fw.vm.threads.isMain()) close.run();
    else fw.loopers.postMain(close);
  }
}
