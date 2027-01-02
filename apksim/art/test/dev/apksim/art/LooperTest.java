package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;

/** The order of messages, frames and idle work on a looper, and the nodes an app makes up for accessibility. */
public final class LooperTest {
  private static final String RUNNABLE = "Ljava/lang/Runnable;", ANY = "Ljava/lang/Object;";
  private static long now = 1000;

  private static void expect(Object want, Object got) {
    if (!Objects.equals(want, got)) throw new AssertionError("expected " + want + ", got " + got);
  }

  private static Obj answer(String type, java.util.function.BiFunction<String, Object[], Object> body) {
    Obj made = new Obj(type);
    made.data = new Dynamic.Target() {
      public boolean matches(String key) { return !key.startsWith("getClass(") && !key.startsWith("hashCode(") && !key.startsWith("equals("); }
      public Object call(Vm vm, String key, Object[] words) { return body.apply(key, words); }
    };
    return made;
  }

  private static void drain(Vm vm) { while (vm.framework.loopers.dispatch(now)) { /* until nothing is due */ } }

  private static void order(Vm vm) {
    Obj handler = vm.construct(Loopers.HANDLER);
    StringBuilder ran = new StringBuilder();
    java.util.function.Function<String, Obj> say = text -> Loopers.task(() -> ran.append(text));
    Obj token = new Obj(ANY), dropped = say.apply("X");
    vm.call(handler, "postDelayed", "(" + RUNNABLE + "J)Z", say.apply("d"), 5L);
    vm.call(handler, "post", "(" + RUNNABLE + ")Z", say.apply("b"));
    vm.call(handler, "postAtTime", "(" + RUNNABLE + "J)Z", say.apply("e"), now + 6);
    vm.call(handler, "postAtFrontOfQueue", "(" + RUNNABLE + ")Z", say.apply("a"));
    vm.call(handler, "postAtFrontOfQueue", "(" + RUNNABLE + ")Z", say.apply("0"));
    vm.call(handler, "post", "(" + RUNNABLE + ")Z", dropped);
    vm.call(handler, "postAtTime", "(" + RUNNABLE + ANY + "J)Z", say.apply("Y"), token, now);
    expect(1, vm.call(handler, "hasCallbacks", "(" + RUNNABLE + ")Z", dropped));
    vm.call(handler, "removeCallbacks", "(" + RUNNABLE + ")V", dropped);
    vm.call(handler, "removeCallbacksAndMessages", "(" + ANY + ")V", token);
    vm.call(handler, "post", "(" + RUNNABLE + ")Z", say.apply("c"));
    drain(vm);
    expect("0abc", ran.toString());
    now += 6;
    drain(vm);
    expect("0abcde", ran.toString());
  }

  private static void managed(Vm vm) {
    Obj main = (Obj) vm.callStatic(Loopers.LOOPER, "getMainLooper", "()" + Loopers.LOOPER);
    Obj manager = vm.framework.loopers.acquire(main);
    try {
      vm.framework.loopers.acquire(main);
      throw new AssertionError("a second manager took the queue");
    } catch (Vm.Thrown expected) {
      if (!(expected.value instanceof RuntimeException)) throw expected;
    }
    int[] ran = {0};
    vm.framework.loopers.postMain(() -> ran[0]++);
    drain(vm);
    expect(0, ran[0]);
    Object next = vm.call(manager, "next", "()" + Loopers.MESSAGE);
    vm.call(manager, "execute", "(" + Loopers.MESSAGE + ")V", next);
    expect(1, ran[0]);
    vm.call(manager, "recycle", "(" + Loopers.MESSAGE + ")V", next);
    vm.framework.loopers.postMain(() -> ran[0]++);
    vm.call(manager, "release", "()V");
    drain(vm);
    expect(2, ran[0]);
  }

  private static void idle(Vm vm) {
    int[] turns = {0};
    Object queue = vm.callStatic(Loopers.LOOPER, "myQueue", "()" + Loopers.QUEUE);
    Obj idler = answer("Landroid/os/MessageQueue$IdleHandler;", (key, words) -> ++turns[0] < 2 ? 1 : 0);
    vm.call(queue, "addIdleHandler", "(" + idler.type + ")V", idler);
    expect(0L, vm.framework.loopers.delay(now));
    drain(vm);
    drain(vm);
    expect(1, turns[0]); // Once for each time the queue runs dry.
    for (int i = 0; i < 2; i++) {
      vm.framework.loopers.postMain(() -> {});
      drain(vm);
    }
    expect(2, turns[0]); // It asked to be removed.
  }

  private static void frames(Vm vm) {
    List<Long> times = new ArrayList<>();
    String type = "Landroid/view/Choreographer$FrameCallback;", post = "(" + type + ")V";
    Object choreographer = vm.callStatic(FrameCallbacks.CHOREOGRAPHER, "getInstance", "()" + FrameCallbacks.CHOREOGRAPHER);
    expect(choreographer, vm.callStatic(FrameCallbacks.CHOREOGRAPHER, "getInstance", "()" + FrameCallbacks.CHOREOGRAPHER));
    Obj[] again = new Obj[1];
    Obj first = answer(type, (key, words) -> {
      times.add((Long) words[1]);
      if (times.size() == 1) vm.call(choreographer, "postFrameCallback", post, again[0]);
      return null;
    });
    again[0] = first;
    Obj second = answer(type, (key, words) -> times.add((Long) words[1])), never = answer(type, (key, words) -> times.add(-1L));
    for (Obj callback : new Obj[]{first, never, second}) vm.call(choreographer, "postFrameCallback", post, callback);
    vm.call(choreographer, "removeFrameCallback", post, never);
    now += 17;
    drain(vm);
    expect(2, times.size());
    expect(times.get(0), times.get(1)); // One frame has one time.
    now += 17;
    drain(vm);
    expect(3, times.size());
    long step = times.get(2) - times.get(1);
    expect(2 * vm.framework.frameNanos(), step); // A late callback skips a refresh.
    vm.framework.setMaxFps(1);
    vm.call(choreographer, "postFrameCallback", post, second);
    now += 20;
    drain(vm);
    expect(3, times.size());
    vm.framework.setMaxFps(120);
    now += 9;
    drain(vm);
    expect(4, times.size()); // The previous one-second wait was replaced.
    vm.call(choreographer, "postFrameCallbackDelayed", "(" + type + "J)V", never, Long.MAX_VALUE);
    now += 20;
    drain(vm);
    expect(4, times.size());
    vm.call(choreographer, "removeFrameCallback", post, never);
  }

  /** A view that describes three nodes of its own, as a toolkit that draws everything itself does. */
  private static void nodes(Vm vm) {
    String view = "Landroid/view/View;", info = AccessNodes.INFO;
    Obj host = vm.allocate(view), rect = vm.allocate("Landroid/graphics/Rect;");
    vm.call(rect, "<init>", "(IIII)V", 10, 20, 110, 60);
    List<Object> performed = new ArrayList<>();
    Obj provider = answer(AccessNodes.PROVIDER, (key, words) -> {
      if (key.startsWith("performAction(")) { performed.add(words[1] + ":" + words[2]); return 1; }
      int id = (int) words[1];
      Obj node = (Obj) vm.callStatic(info, "obtain", "(" + view + "I)" + info, host, id);
      vm.call(node, "setBoundsInScreen", "(Landroid/graphics/Rect;)V", rect);
      if (id == -1) { vm.call(node, "addChild", "(" + view + "I)V", host, 7); return node; }
      vm.call(node, "setText", "(Ljava/lang/CharSequence;)V", "Save");
      vm.call(node, "setClassName", "(Ljava/lang/CharSequence;)V", "android.widget.Button");
      vm.call(node, "setEnabled", "(Z)V", 1);
      vm.call(node, "setVisibleToUser", "(Z)V", 1);
      vm.call(node, "addAction", "(" + AccessNodes.ACTION + ")V",
          vm.get(new dev.apksim.dex.DexFile.FieldRef(AccessNodes.ACTION, AccessNodes.ACTION, "ACTION_CLICK"), null));
      expect(16, vm.call(node, "getActions", "()I"));
      return node;
    });
    List<AccessNodes.Node> read = AccessNodes.read(vm, host, provider);
    expect(1, read.size());
    AccessNodes.Node save = read.get(0);
    expect("Save", save.text());
    expect("Button", save.role());
    expect(true, save.clickable() && save.enabled() && !save.editable());
    expect(new java.awt.Rectangle(10, 20, 100, 40), save.bounds());
    save.perform(vm, AccessNodes.CLICK);
    expect(List.of("7:16"), performed);
    // A provider can report a visible node even after it moves past the display edge.
    Rects.set(rect, -20, 10, 1, 30);
    expect(true, AccessNodes.read(vm, host, provider).get(0).visible());
    Rects.set(rect, -20, 10, 0, 30);
    expect(false, AccessNodes.read(vm, host, provider).get(0).visible());
    Rects.set(rect, 20, 10, 10, 30);
    AccessNodes.Node inverted = AccessNodes.read(vm, host, provider).get(0);
    expect(new java.awt.Rectangle(), inverted.bounds());
    expect(false, inverted.visible());
  }

  public static void main(String[] args) {
    Vm vm = new Vm(List.of(), "fixture");
    vm.framework.clock = () -> now;
    order(vm);
    managed(vm);
    idle(vm);
    frames(vm);
    nodes(vm);
    Obj made = vm.construct("Ljava/lang/String;", "(Ljava/lang/String;)V", "/data/made");
    expect("made", vm.call(vm.construct("Ljava/io/File;", "(Ljava/lang/String;)V", made), "getName", "()Ljava/lang/String;"));
    // A thread without a handler of its own answers its group, which passes a failure on.
    if (vm.call(vm.construct("Ljava/lang/Thread;"), "getUncaughtExceptionHandler", "()Ljava/lang/Thread$UncaughtExceptionHandler;") == null)
      throw new AssertionError("no uncaught exception handler");
    // A StrictMode policy exists as an object of its own, whatever it was asked to detect.
    dev.apksim.art.Vm.Obj policy = vm.construct("Landroid/os/StrictMode$ThreadPolicy$Builder;");
    String policyBuilder = "()Landroid/os/StrictMode$ThreadPolicy$Builder;";
    if (vm.call(policy, "detectAll", policyBuilder) != policy || vm.call(policy, "penaltyLog", policyBuilder) != policy
        || vm.call(policy, "build", "()Landroid/os/StrictMode$ThreadPolicy;") == null) throw new AssertionError("strict mode policy");
    System.out.println("looper checks passed");
  }
}
