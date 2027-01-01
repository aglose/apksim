package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.List;

/** A task outlives a recreation. Its handles never refer to a subsequent launch. */
final class AppTask {
  final int id;
  final Obj intent;
  /** What its first app's screen was started with, which may be gone: {@link #intent}, but where that is the widgets' home screen's. */
  Obj base;
  private volatile boolean removed;

  private AppTask(int id, Obj intent) {
    this.id = id;
    this.intent = Intents.copy(intent);
    base = this.intent;
  }

  static AppTask current(Framework fw) {
    Screen top = fw.stack.peek();
    return top == null || top.task == null || top.task.removed ? null : top.task;
  }

  static AppTask join(Framework fw, Screen screen) {
    for (Screen s : fw.stack) if (!s.finishing && !s.task.removed) {
      ArtWidgets.joined(fw, s.task, screen);
      return s.task;
    }
    return new AppTask(++fw.lastTaskId, screen.launched);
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
    if (value) Intents.of(intent).flags |= 0x00800000;
    else Intents.of(intent).flags &= ~0x00800000;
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
