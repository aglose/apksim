package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** Deliver input from an instrumentation thread through the activity's own focused windows. */
final class TestInput {
  static final String MANAGER = "Landroid/hardware/input/InputManager;";

  /** Espresso injects from a worker while the UI thread runs a nested Looper. The
   * event must go through that queue, not wait for the outer instrumentation pump. */
  static int manager(Vm vm, Obj event, int mode) {
    if (event == null || mode < 0 || mode > 2) throw new Vm.Thrown(new IllegalArgumentException("invalid event or mode"));
    if (vm.instrumentation == null) throw new Vm.Thrown(new SecurityException("input injection requires instrumentation"));
    Framework app = vm.framework;
    if (mode == 0) {
      Obj copy;
      if (event.data instanceof Keys k) copy = Keys.changeFlags(vm, k, k.flags).peer;
      else if (event.data instanceof Motion m) copy = Motion.obtain(vm, m).peer;
      else throw new Vm.Thrown(new IllegalArgumentException("expected an input event"));
      app.loopers.postMain(() -> inject(app, copy, false));
      return 1;
    }
    if (vm.threads.isMain()) return Framework.bit(inject(app, event, false));
    var task = new java.util.concurrent.FutureTask<Object>(() -> Framework.bit(inject(app, event, false)));
    app.loopers.postMain(task);
    return (int) InstrumentationApi.await(task);
  }

  static Object send(Vm vm, String method, Object arg) {
    if (vm.threads.isMain())
      throw new Vm.Thrown(new RuntimeException("This method can not be called from the main application thread"));
    return InstrumentationApi.main(vm, () -> {
      InstrumentationApi.idle(vm);
      Framework app = vm.framework;
      switch (method) {
        case "sendCharacterSync", "sendKeyDownUpSync" -> {
          int code = (int) arg;
          for (int action = 0; action < 2; action++) key(app, Keys.make(vm, action, code, 0));
        }
        case "sendStringSync" -> {
          if (arg == null) return null;
          Object events = KeyMap.load(vm, -1).getEvents(((String) arg).toCharArray());
          // Android's virtual keyboard cannot type characters absent from its key map.
          if (events != null) for (int i = 0; i < Interpreter.length(events); i++)
            key(app, (Keys) ((Obj) Interpreter.arrayGet(events, i)).data);
        }
        case "sendKeySync", "sendPointerSync", "sendTrackballEventSync" ->
            inject(app, (Obj) arg, method.equals("sendTrackballEventSync"));
        default -> throw new UnsupportedOperationException(method);
      }
      InstrumentationApi.idle(vm);
      return null;
    });
  }

  static boolean inject(Framework app, Obj event, boolean trackball) {
    if (event == null) throw new Vm.Thrown(new NullPointerException("event"));
    if (app.finished()) return false;
    if (event.data instanceof Keys k) return key(app, Keys.changeFlags(app.vm, k, k.flags | 8));
    if (!(event.data instanceof Motion m)) throw new Vm.Thrown(new IllegalArgumentException("expected an input event"));
    if (m.masked() == 8) return app.windows.wheel(m.getX(0), m.getY(0), m.scrollX, m.scrollY);
    if (trackball || (m.source & 4) != 0) {
      Win top = app.windows.top();
      if (top == null) return false;
      Motion copy = Motion.obtain(app.vm, m);
      copy.source = 0x10004;
      Widget target = top.focus instanceof Widget focused ? focused : top.root;
      app.vm.call(target.peer, "dispatchTrackballEvent", Widget.MOTION, copy.peer);
      return true;
    }
    float[] x = new float[m.ids.length], y = new float[m.ids.length];
    for (int i = 0; i < x.length; i++) {
      x[i] = m.getX(i);
      y[i] = m.getY(i);
    }
    app.windows.touch(m.action, m.down, m.when, m.ids, x, y);
    return true;
  }

  private static boolean key(Framework app, Keys k) {
    Win window = app.windows.top();
    if (window == null || app.finished()) return false;
    if (k.code == 4) {
      if (k.action == 1 && (k.flags & 32) == 0) app.commands.back();
      return true;
    }
    if (k.action == 0 && (k.isPrintingKey() || Keys.isConfirmKey(k.code) || k.code >= 19 && k.code <= 22 || k.code == 61 || k.code == 67))
      app.windows.touchMode(false);
    app.windows.keyEvent(window, k);
    return true;
  }
}
