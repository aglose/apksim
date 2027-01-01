package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** A host action as a guest java.lang.Runnable, to post on a guest queue. */
final class Tasks {
  private Tasks() {}

  static Obj of(Runnable action) {
    Obj task = new Obj("Ljava/lang/Runnable;");
    task.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.equals("run()V"); }
      public Object call(Vm vm, String key, Object[] words) { action.run(); return null; }
    };
    return task;
  }

  /** On a handler's queue, or on the main one for a null handler. */
  static void post(Vm vm, Object handler, Runnable action) {
    if (handler == null) vm.framework.loopers.postMain(action);
    else vm.framework.loopers.post((Obj) handler, of(action), 0);
  }

  /** On an executor, or on the main queue for a null one. */
  static void execute(Vm vm, Object executor, Runnable action) {
    if (executor == null) vm.framework.loopers.postMain(action);
    else vm.call(executor, "execute", "(Ljava/lang/Runnable;)V", of(action));
  }
}
