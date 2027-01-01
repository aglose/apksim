package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.nio.file.Path;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.FutureTask;
import java.util.concurrent.TimeUnit;

/** One frame per refresh of the display however often the app asks, and none for a value set to what it already is. */
public final class FramePacingTest {
  private static final String DRAWABLES = "Landroid/graphics/drawable/", DRAWABLE = DRAWABLES + "Drawable;", CONTEXT = "Landroid/content/Context;";
  private static long now = 5000;

  private static void check(boolean ok, String what) { if (!ok) throw new AssertionError(what); }

  private static void pace() {
    FramePace pace = new FramePace();
    long ms = 1_000_000, period = 8_333_333, at = 0;
    check(pace.read(period).equals("no frames in a row"), "frames before any");
    for (int i = 0; i <= 98; i++, at += period) pace.turn(at, at + 2 * ms, true);
    pace.turn(at, at + 3 * ms, false); // a message before the next frame is that frame's work
    pace.turn(at + 25 * ms, at + 32 * ms, true); // one frame is late, and took 10 ms in all
    pace.idle();
    pace.turn(at + 900 * ms, at + 902 * ms, true); // the first after a pause is not late
    String said = pace.read(period);
    check(said.startsWith("in a row 99: ") && said.contains("p50=8.3ms p95=8.3ms p99=33.3ms max=33.3ms, on 120 Hz pace: 98%")
        && said.contains("work p50=2.0ms p95=2.0ms p99=10.0ms, within a frame: 98%"), said);
    check(pace.read(period).equals("no frames in a row"), "the count starts again");
  }

  private static void pacing(Framework app) throws Exception {
    app.turn();
    now += 500;
    int before = app.frames();
    app.invalidate();
    check(app.nextDelay() == 0, "a frame after a pause is due at once, not in " + app.nextDelay() + " ms");
    app.turn();
    check(app.frames() == before + 1, "the frame after a pause was not drawn");
    // Default 120 Hz: what a view does that changes something of its own in every draw.
    long end = now + 1000;
    int turns = 0;
    while (now < end) {
      app.invalidate();
      int drawn = app.frames();
      app.turn();
      if (app.frames() == drawn) {
        long wait = app.nextDelay();
        check(wait > 0 && wait <= 9, "waits " + wait + " ms for the next 120 Hz frame");
        now += wait;
      }
      check(++turns < 1000, "the loop spins");
    }
    int shown = app.frames() - before;
    check(shown >= 119 && shown <= 122, shown + " frames in a second at 120 Hz");
    // Dynamic maxfps control command caps pacing without changing display refresh rate.
    check("maxfps 60".equals(app.command("maxfps 60")), "maxfps 60 command");
    check("maxfps 60".equals(app.command("maxfps")), "maxfps query");
    check(app.command("maxfps 0").startsWith("error:"), "maxfps 0 rejected");
    check(app.command("maxfps 121").startsWith("error:"), "maxfps 121 rejected");
    check(app.command("display").contains("refreshHz=120"), "display stays 120 Hz");
    now += 500;
    app.invalidate();
    app.turn();
    int before60 = app.frames();
    long end60 = now + 1000;
    turns = 0;
    while (now < end60) {
      app.invalidate();
      int drawn = app.frames();
      app.turn();
      if (app.frames() == drawn) {
        long wait = app.nextDelay();
        check(wait > 0 && wait <= 17, "waits " + wait + " ms for the next 60 Hz frame");
        now += wait;
      }
      check(++turns < 1000, "the 60 Hz loop spins");
    }
    int shown60 = app.frames() - before60;
    check(shown60 >= 59 && shown60 <= 62, shown60 + " frames in a second at 60 Hz");
    check("maxfps 120".equals(app.command("maxfps 120")), "restore maxfps 120");
    // A command's answer includes its effect, so its turn draws at once.
    app.invalidate();
    int drawn = app.frames();
    app.tick();
    app.invalidate();
    app.tick();
    check(app.frames() == drawn + 2, "a command waited for the display");
    check(!app.dirty && app.nextDelay() > 17, "an unchanged screen is drawn again");
  }

  private static void order(Framework app) {
    Vm vm = app.vm;
    app.setMaxFps(30);
    // Start just before a vsync. A draw measured from now would miss the next callback's frame.
    now = 10_031;
    app.invalidate();
    app.tick();
    int before = app.frames();
    Obj callback = new Obj("Landroid/view/Choreographer$FrameCallback;");
    int[] message = {-1};
    callback.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.equals("doFrame(J)V"); }
      public Object call(Vm ignored, String key, Object[] words) {
        app.invalidate();
        app.loopers.postMain(() -> message[0] = app.frames());
        return null;
      }
    };
    Object clock = vm.callStatic(FrameCallbacks.CHOREOGRAPHER, "getInstance", "()" + FrameCallbacks.CHOREOGRAPHER);
    vm.call(clock, "postFrameCallback", "(" + callback.type + ")V", callback);
    now = 10_034;
    app.turn();
    app.turn();
    check(message[0] == before + 1, "message posted in the frame ran before traversal");
    // A test that waits for idle during an animation must not force a second traversal on that line.
    app.invalidate();
    InstrumentationApi.idle(vm);
    check(app.frames() == before + 1, "waitForIdleSync drew twice in one frame");
    now = 10_067;
    app.turn();
    check(app.frames() == before + 2, "lost the pending traversal");
  }

  /** A draw that came after the next vsync leaves that vsync its frame: callbacks, then a draw. */
  private static void late(Framework app) {
    Vm vm = app.vm;
    now = 20_031;
    app.invalidate();
    app.tick();
    Object clock = vm.callStatic(FrameCallbacks.CHOREOGRAPHER, "getInstance", "()" + FrameCallbacks.CHOREOGRAPHER);
    Obj callback = new Obj("Landroid/view/Choreographer$FrameCallback;");
    int[] called = {0};
    callback.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.equals("doFrame(J)V"); }
      public Object call(Vm ignored, String key, Object[] words) {
        if (called[0]++ > 0) {
          app.invalidate();
          return null;
        }
        vm.call(clock, "postFrameCallback", "(" + callback.type + ")V", callback);
        app.loopers.postMain(() -> {
          now = 20_068;
          app.invalidate();
        });
        return null;
      }
    };
    vm.call(clock, "postFrameCallback", "(" + callback.type + ")V", callback);
    now = 20_034;
    int before = app.frames();
    app.turn();
    check(called[0] == 1 && app.frames() == before + 1, "the late frame was not drawn");
    app.turn();
    check(called[0] == 2, "the frame after a late one did not run");
    check(app.frames() == before + 2, "the frame after a late one was not drawn");
  }

  /** Setting the value a second time must not ask for a frame, and a new value must. */
  private static void once(Framework app, Obj target, String name, String type, Object value, Object other) {
    Vm vm = app.vm;
    vm.call(target, name, type, value);
    app.dirty = false;
    vm.call(target, name, type, value);
    check(!app.dirty, target.type + name + " redraws for the value it has");
    vm.call(target, name, type, other);
    check(app.dirty, target.type + name + " does not redraw for a new value");
  }

  private static void unchanged(Framework app) {
    Vm vm = app.vm;
    Obj color = vm.construct(DRAWABLES + "ColorDrawable;", "(I)V", 0xff336699);
    once(app, color, "setColor", "(I)V", 0xff112233, 0xff445566);
    once(app, color, "setAlpha", "(I)V", 0, 255);
    // The color set anew also undoes the alpha, although the base color is the same.
    vm.call(color, "setAlpha", "(I)V", 10);
    app.dirty = false;
    vm.call(color, "setColor", "(I)V", 0xff445566);
    check(app.dirty && (int) vm.call(color, "getColor", "()I") == 0xff445566, "setColor after setAlpha");
    Obj rotate = vm.construct(DRAWABLES + "RotateDrawable;");
    once(app, rotate, "setToDegrees", "(F)V", Gfx.bits(90), Gfx.bits(180));
    once(app, rotate, "setPivotXRelative", "(Z)V", 0, 1);
    Obj context = vm.construct("Landroid/view/ContextThemeWrapper;", "(" + CONTEXT + "I)V", vm.allocate(CONTEXT), 0x01030237); // Theme.Material.Light
    Obj image = vm.construct("Landroid/widget/ImageView;", "(" + CONTEXT + ")V", context);
    once(app, image, "setBackgroundColor", "(I)V", 0xff112233, 0xff445566);
    once(app, image, "setImageAlpha", "(I)V", 40, 41);
    once(app, image, "setCropToPadding", "(Z)V", 1, 0);
    once(app, image, "setClipToOutline", "(Z)V", 1, 0);
    once(app, image, "setPivotX", "(F)V", Gfx.bits(3), Gfx.bits(4));
    once(app, image, "setLeft", "(I)V", 3, 4);
    Obj a = vm.construct("Landroid/graphics/Matrix;"), b = vm.construct("Landroid/graphics/Matrix;");
    vm.call(b, "setTranslate", "(FF)V", Gfx.bits(5), Gfx.bits(6));
    once(app, image, "setImageMatrix", "(Landroid/graphics/Matrix;)V", a, b);
    String rect = "Landroid/graphics/Rect;";
    once(app, image, "setClipBounds", "(" + rect + ")V", vm.construct(rect, "(IIII)V", 0, 0, 5, 5), vm.construct(rect, "(IIII)V", 0, 0, 5, 6));
    Obj text = vm.construct("Landroid/widget/TextView;", "(" + CONTEXT + ")V", context);
    once(app, text, "setHighlightColor", "(I)V", 1, 2);
    once(app, text, "setCursorVisible", "(Z)V", 0, 1);
    Obj frame = vm.construct("Landroid/widget/FrameLayout;", "(" + CONTEXT + ")V", context);
    once(app, frame, "setClipChildren", "(Z)V", 0, 1);
    once(app, frame, "setClipToPadding", "(Z)V", 0, 1);
  }

  /** A post at the end of layout requests a second traversal, even on the clock that skips idle time. */
  private static void postedLayouts(Path file) throws Exception {
    Apk apk = Apk.read(file);
    Vm vm = new Vm(apk.files(), apk.manifest().packageName());
    vm.framework.manifest = apk.manifest();
    vm.resources.configure(file, "en-US");
    vm.instrumentation = new InstrumentationApi(vm, file, "en-US", apk.manifest(), java.util.Map.of());
    vm.framework.skipsIdle = true;
    vm.framework.launch("Landroid/app/Activity;");
    Obj activity = vm.framework.stack.element().activity;
    Obj peer = vm.allocate("Landroid/view/View;");
    int[] layouts = {0};
    Widget view = new Widget(vm, peer) {
      @Override void onLayout(boolean changed, int l, int t, int r, int b) {
        if (++layouts[0] < 4) vm.framework.loopers.postMain(this::requestLayout);
      }
    };
    peer.data = view;
    view.init(activity);
    vm.call(activity, "setContentView", "(Landroid/view/View;)V", peer);
    vm.call(vm.construct("Landroid/app/Instrumentation;"), "waitForIdleSync", "()V");
    check(layouts[0] == 4, "idle ended after " + layouts[0] + " layouts");
  }

  /** A spinner must keep turning without a window, screenshot or movie to draw its pixels. */
  private static void spinner(Framework app) {
    Vm vm = app.vm;
    Obj activity = app.stack.element().activity;
    Obj context = vm.construct("Landroid/view/ContextThemeWrapper;", "(" + CONTEXT + "I)V", activity, 0x01030237);
    Obj bar = vm.construct("Landroid/widget/ProgressBar;", "(" + CONTEXT + ")V", context);
    vm.call(bar, "setIndeterminate", "(Z)V", 1);
    vm.call(activity, "setContentView", "(Landroid/view/View;)V", bar);
    spinning(app, bar, 100);

    Obj image = vm.construct("Landroid/widget/ImageView;", "(" + CONTEXT + ")V", context);
    vm.call(activity, "setContentView", "(Landroid/view/View;)V", image);
    var layers = new LayerDrawables();
    Obj group = Drawables.wrap(vm, "LayerDrawable", layers);
    var inset = new WrapperDrawables.Inset();
    layers.add(Drawables.wrap(vm, "InsetDrawable", inset));
    var frame = new Images.Shown(new Bitmaps.Pixels(1, 1), 40);
    Obj movie = Drawables.movie(vm, new Images.Movie(java.util.List.of(frame, frame), 0, "image/gif"), 1, 1);
    inset.inner(movie);
    vm.call(image, "setImageDrawable", "(" + Drawables.BASE + ")V", group);
    vm.call(movie, "start", "()V");
    spinning(app, image, 100);
    vm.call(movie, "stop", "()V");
    var spin = new WrapperDrawables.Spin();
    Obj rotate = Drawables.wrap(vm, "RotateDrawable", spin);
    spin.inner(Drawables.vmColor(vm, -1));
    vm.call(image, "setImageDrawable", "(" + Drawables.BASE + ")V", rotate);
    spinning(app, image, 200);
  }

  private static void spinning(Framework app, Obj bar, int step) {
    Vm vm = app.vm;
    for (int visibility : new int[]{0, 8, 0}) {
      vm.call(bar, "setVisibility", "(I)V", visibility);
      // Let a final callback after hiding run before testing for quiet.
      for (int i = 0; i < 3; i++) { now += step; app.turn(); }
      int before = app.frames();
      for (int i = 0; i < 5; i++) {
        Control.Request request = new Control.Request("settle 0 0");
        Settle wait = new Settle(request, false, request.line(), app.frames());
        check(wait.done(app) && request.answer().join().startsWith(visibility == 0 ? "error: not settled" : "settled"),
            "spinner visibility " + visibility + ": " + request.answer().getNow(""));
        now += step;
        app.turn();
      }
      check(app.frames() - before == (visibility == 0 ? 5 : 0), "spinner frames at visibility " + visibility);
    }
  }

  /** Check the notification itself without racing a frame's millisecond deadline. */
  private static void windowsWake(Control control, boolean put) throws Exception {
    var ready = new CountDownLatch(1);
    var waiter = new FutureTask<Void>(() -> {
      synchronized (control.requests) {
        ready.countDown();
        while (control.requests.isEmpty()) control.requests.wait();
      }
      return null;
    });
    Thread thread = new Thread(waiter, "apksim-frame-wake-test");
    thread.setDaemon(true);
    thread.start();
    check(ready.await(5, TimeUnit.SECONDS), "frame waiter did not start");
    // Acquiring the monitor after the latch guarantees the waiter has released it in wait().
    synchronized (control.requests) { }
    var input = new Control.Request("ping");
    if (put) control.requests.put(input);
    else check(control.requests.offer(input), "offer failed");
    waiter.get(5, TimeUnit.SECONDS);
    check(control.poll(0) == input, "missing input after wake");
    input.answer().complete("pong");
  }

  public static void main(String[] args) throws Exception {
    pace();
    try (Control control = new Control(-1, null)) {
      if (Pacing.COARSE_TIMER) {
        windowsWake(control, true);
        windowsWake(control, false);
      }
      long frame = 8_333_333L, start = System.nanoTime();
      check(control.poll(frame) == null && System.nanoTime() - start >= frame, "early frame");
      var input = new Control.Request("ping");
      control.requests.add(input);
      check(control.poll(frame) == input, "input lost during a frame wait");
      input.answer().complete("pong");
      Thread.currentThread().interrupt();
      Pacing.park(frame);
      check(Thread.interrupted(), "frame wait swallowed an interrupt");
    }
    Path file = Path.of("testapks/graphics-fixture/graphics-fixture.apk");
    postedLayouts(file);
    var apk = Apk.read(file);
    Vm vm = new Vm(apk.files(), apk.manifest().packageName());
    vm.resources.configure(file, "en-US");
    vm.framework.manifest = apk.manifest();
    vm.framework.clock = () -> now;
    vm.framework.launch("Landroid/app/Activity;");
    pacing(vm.framework);
    order(vm.framework);
    late(vm.framework);
    unchanged(vm.framework);
    spinner(vm.framework);
    System.out.println("frame pacing checks passed");
    // A real-time benchmark is informative locally, but cannot gate CI on host load.
    if (!Boolean.getBoolean("apksim.art.benchFrames")) return;
    Vm live = new Vm(apk.files(), apk.manifest().packageName());
    live.resources.configure(file, "en-US");
    live.framework.manifest = apk.manifest();
    live.framework.launch("Landroid/app/Activity;");
    try (Control control = new Control(-1, null)) { benchmark(live, control); }
  }

  private static void benchmark(Vm live, Control control) throws InterruptedException {
    int startFrames = live.framework.frames();
    long t0 = System.nanoTime(), tEnd = t0 + 500_000_000L;
    int wakes = 0;
    while (System.nanoTime() < tEnd) {
      live.framework.invalidate();
      live.framework.turn();
      live.framework.invalidate(); // simulates a view requesting the next frame during draw
      long waitNs = live.framework.nextDelayNanos();
      if (waitNs > 0) control.poll(waitNs);
      wakes++;
    }
    int liveFrames = live.framework.frames() - startFrames;
    double liveFps = liveFrames * 1e9 / (System.nanoTime() - t0);
    System.out.printf("wall-clock fps=%.1f (frames=%d, wakes=%d)%n", liveFps, liveFrames, wakes);
  }
}
