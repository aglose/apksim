package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/**
 * The back swipe of the control command {@code backgesture}. An app that opted in to platform back hears the finger
 * through its OnBackAnimationCallback, and any other Back takes effect when the swipe is committed.
 */
final class BackGesture {
  private static final String ANIMATED = "Landroid/window/OnBackAnimationCallback;", EVENT = "Landroid/window/BackEvent;";
  static final String USAGE = "error: usage: backgesture start X Y left|right | progress X Y P | cancel | commit";
  private final Framework fw;
  private Object callback;
  private int edge;

  BackGesture(Framework fw) { this.fw = fw; }

  private void event(String name, float x, float y, float progress) {
    fw.vm.call(callback, name, "(" + EVENT + ")V", fw.vm.construct(EVENT, "(FFFI)V", Float.floatToRawIntBits(x), Float.floatToRawIntBits(y), Float.floatToRawIntBits(progress), edge));
  }

  /** What takes Back now: null when it is something of the system's that shows no progress. */
  private Object first(Screen s, Win top) {
    if (!s.platformBack() || fw.ime || top == null || top.mode != null) return null;
    Obj dispatcher;
    if (top.phone != null && top.phone.dialog != null) dispatcher = top.phone.dialog.backs();
    else if (top == s.window.win) dispatcher = s.backDispatcher;
    else return null;
    return dispatcher == null ? null : ((Backs) dispatcher.data).first();
  }

  /** app: the app decides. activity: the one under this appears. home: the launcher does. */
  private String target(Screen s, Win top) {
    boolean self = fw.ime || top != s.window.win || callback != null || first(s, top) != null || s.lifecycle.backs()
        || !s.platformBack() && fw.vm.hasMethod(s.activity, "onBackPressed", "()V");
    return self ? "app" : fw.stack.size() == 1 ? "home" : "activity";
  }

  String command(String arg) {
    String[] a = arg.trim().split("\\s+");
    float[] at = new float[3];
    try {
      for (int i = 0; i < (a[0].equals("start") ? 2 : a[0].equals("progress") ? 3 : 0); i++) {
        at[i] = Float.parseFloat(a[i + 1]);
        if (!Float.isFinite(at[i])) return USAGE;
      }
    } catch (NumberFormatException | ArrayIndexOutOfBoundsException e) { return USAGE; }
    switch (a[0]) {
      case "start" -> {
        if (a.length != 4 || !a[3].equals("left") && !a[3].equals("right")) return USAGE;
        cancel(); // the last one never came to its end
        Screen s = fw.stack.element();
        Win top = fw.windows.top();
        edge = a[3].equals("right") ? 1 : 0;
        Object first = first(s, top);
        if (first != null && fw.vm.isInstance(first, ANIMATED)) {
          callback = first;
          event("onBackStarted", at[0], at[1], 0);
        }
        return "target=" + target(s, top) + " animated=" + (callback == null ? 0 : 1);
      }
      case "progress" -> {
        if (a.length != 4) return USAGE;
        if (callback != null) event("onBackProgressed", at[0], at[1], Math.max(0, Math.min(1, at[2])));
      }
      case "cancel" -> cancel();
      case "commit" -> {
        Object to = callback;
        callback = null;
        if (to != null) fw.vm.call(to, "onBackInvoked", "()V"); else fw.commands.back();
      }
      default -> { return USAGE; }
    }
    return "ok";
  }

  void handoff() {
    if (callback != null && fw.vm.recorder != null) fw.vm.recorder.recordCommand("backgesture", "cancel");
    cancel();
  }

  private void cancel() {
    Object to = callback;
    callback = null;
    if (to != null) fw.vm.call(to, "onBackCancelled", "()V");
  }
}
