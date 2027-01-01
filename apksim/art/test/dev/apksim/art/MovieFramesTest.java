package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.awt.Rectangle;
import java.awt.image.BufferedImage;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;

/** Repeated capture and partial invalidations must leave the headless traversal alone. */
public final class MovieFramesTest {
  private static final int RED = 0xffff0000, BLUE = 0xff0000ff, GREEN = 0xff00ff00;

  private static final class Probe extends Widget {
    final List<String> seen;
    int color = RED;
    boolean overflow, scrolling;

    Probe(Vm vm, Obj context, List<String> seen) {
      super(vm, vm.allocate(Framework.VIEW));
      init(context);
      this.seen = seen;
    }
    @Override void computeScroll() {
      seen.add("scroll");
      if (scrolling) invalidate();
    }
    @Override void onDraw(Obj canvas) {
      GuestCanvas c = (GuestCanvas) canvas.data;
      seen.add("draw " + c.width + "x" + c.height + " " + c.saveCount() + " " + c.deviceClip());
      GuestCanvas.Ink ink = new GuestCanvas.Ink(color);
      c.draw(new Rectangle(0, 0, width, height), ink);
      if (overflow) for (int i = 0; i < 65_536; i++) c.cover(ink);
    }
  }

  private static void check(boolean ok, String message) {
    if (!ok) throw new AssertionError(message);
  }

  private static void pixel(BufferedImage image, int x, int y, int expected) {
    check(image != null, "missing movie frame");
    int actual = image.getRGB(x, y);
    check(actual == expected, x + "," + y + " got " + Integer.toHexString(actual) + " expected " + Integer.toHexString(expected));
  }

  private static List<String> run(boolean record) {
    Vm vm = new Vm(List.of(), "fixture");
    vm.networkAllowed = vm.network = false;
    Framework fw = vm.framework;
    Windows windows = fw.windows;
    fw.launch("Landroid/app/Activity;");
    Screen screen = fw.stack.element();
    screen.window.win.root.setBackgroundColor(BLUE);
    List<String> seen = new ArrayList<>();
    Group panel = Views.make(vm, "Landroid/widget/FrameLayout;", screen.activity, Group.class);
    panel.setBackgroundColor(GREEN);
    Probe view = new Probe(vm, screen.activity, seen);
    view.setTranslationX(12);
    panel.addView(view, Views.frame(vm, 24, 24));
    Lp.Window params = Lp.make(vm, "Landroid/view/WindowManager$LayoutParams;", Lp.Window.class);
    params.init(96, 56, 20, 500, 1000, 8, -3);
    Win win = windows.add(panel, params, screen);
    // Drive the traversal itself so the encoder never runs.
    if (record) vm.movies = new TestMovies(new TestMovies.Config(Path.of("."), false, 96, 56, 10), "Fixture", "probe");
    check(windows.movieFrame() == null, "no draw yet");
    view.animation = new Animations.View(vm, new Obj("Landroid/view/animation/Animation;")) {
      @Override boolean getTransformation(long now, Animations.Transform out) {
        seen.add("step");
        out.matrix.translate(4, 0);
        return true;
      }
    };
    view.animation.initialized = true;
    windows.frame();
    int x = win.x, y = win.y + 8;
    BufferedImage first = windows.movieFrame();
    if (record) {
      pixel(first, x - 1, y, BLUE);
      pixel(first, x + 14, y, GREEN);
      pixel(first, x + 17, y, RED);
      pixel(windows.movieFrame(), x + 17, y, RED);
    } else check(first == null && windows.movie == null, "retained when off");
    if (record) {
      vm.movies.finish(false);
      vm.movies = new TestMovies(new TestMovies.Config(Path.of("."), false, 96, 56, 10), "Fixture", "next");
    }
    view.animation = null;
    view.color = BLUE;
    view.invalidate();
    fw.drawingEnabled = false;
    windows.frame();
    check(windows.movieFrame() == null && view.drawDirty, "drawing disabled");
    fw.drawingEnabled = true;
    windows.frame(); // only the child is dirty
    if (record) {
      pixel(windows.movieFrame(), x + 14, y, BLUE);
      pixel(first, x + 17, y, RED);
    }
    panel.invalidate();
    windows.frame(); // clean child linked from a new parent display list
    if (record) pixel(windows.movieFrame(), x + 14, y, BLUE);
    view.setTranslationX(50);
    windows.frame(); // property move without onDraw
    if (record) {
      BufferedImage moved = windows.movieFrame();
      pixel(moved, x + 14, y, GREEN);
      pixel(moved, x + 54, y, BLUE);
    }
    params.flags |= 0x2000;
    check(windows.movieFrame() == null, "secure window captured");
    params.flags &= ~0x2000;
    view.overflow = true;
    view.invalidate();
    windows.frame();
    if (record) pixel(windows.movieFrame(), x + 54, y, GREEN); // dropped the entire oversized list
    view.overflow = false;
    view.invalidate();
    windows.frame();
    if (record) pixel(windows.movieFrame(), x + 54, y, BLUE);
    // The draw following computeScroll must leave its request for another frame intact,
    // both when drawing the panel and when only the child has asked to draw.
    panel.invalidate();
    view.scrolling = true;
    view.invalidate();
    windows.frame();
    check(view.drawDirty && panel.childDirty, "lost scroll request while drawing the panel");
    windows.frame();
    check(view.drawDirty && panel.childDirty, "lost scroll request while drawing the child");
    view.scrolling = false;
    view.color = RED;
    windows.frame();
    if (record) pixel(windows.movieFrame(), x + 54, y, RED);
    check(!view.drawDirty && !panel.childDirty, "scroll did not settle");
    windows.remove(win);
    if (record) check(windows.movie.get(view) == null && windows.movie.get(panel) == null, "detached lists retained");
    if (record) vm.movies.finish(false);
    vm.movies = null;
    windows.frame();
    check(windows.movie == null, "retained after recording");
    return seen;
  }

  // Enter the same retained callback as a guest onDraw override. Only draw visible rows.
  private static final class Chart extends Box.Frame implements Dynamic.Target {
    int draws;
    Chart(Vm vm, Obj context) {
      super(vm, vm.allocate("Landroid/widget/FrameLayout;"));
      init(context);
      setWillNotDraw(false);
    }
    @Override void onDraw(Obj canvas) { ((GuestCanvas) canvas.data).onDraw(this); }
    @Override public boolean matches(String key) { return key.equals("onDraw" + CANVAS); }
    @Override public Object call(Vm vm, String key, Object[] words) {
      GuestCanvas c = (GuestCanvas) ((Obj) words[1]).data;
      draws++;
      Rectangle clip = c.clipBounds();
      for (int y = clip.y; y < clip.y + clip.height; y += 20) {
        Rectangle row = new Rectangle(0, y, width, 20);
        if (!c.rejects(row)) c.draw(row, new GuestCanvas.Ink(y < 60 ? RED : BLUE));
      }
      return null;
    }
  }

  private static void retainedScroll() {
    Vm vm = new Vm(List.of(), "fixture");
    vm.networkAllowed = vm.network = false;
    Framework fw = vm.framework;
    fw.launch("Landroid/app/Activity;");
    Screen screen = fw.stack.element();
    Group panel = Views.make(vm, "Landroid/widget/FrameLayout;", screen.activity, Group.class);
    panel.setBackgroundColor(GREEN);
    Chart chart = new Chart(vm, screen.activity);
    chart.scrollTo(0, 20);
    panel.addView(chart, Views.frame(vm, 40, 100));
    Chart below = new Chart(vm, screen.activity);
    Lp.Frame lp = Views.frame(vm, 40, 40);
    lp.topMargin = 100;
    panel.addView(below, lp);
    Lp.Window params = Lp.make(vm, "Landroid/view/WindowManager$LayoutParams;", Lp.Window.class);
    params.init(40, 40, 20, 500, 1000, 8, -3);
    Win win = fw.windows.add(panel, params, screen);
    fw.windows.frame();
    BufferedImage before = fw.render();
    pixel(before, win.x + 10, win.y + 10, RED);
    panel.scrollTo(0, 60);
    fw.windows.frame();
    BufferedImage after = fw.render();
    pixel(after, win.x + 10, win.y + 30, BLUE);
    pixel(after, win.x + 10, win.y + 41, before.getRGB(win.x + 10, win.y + 41));
    panel.scrollTo(0, 100);
    fw.windows.frame();
    pixel(fw.render(), win.x + 10, win.y + 10, RED);
    check(chart.draws == 1 && below.draws == 1, "scroll redrew a clean chart");
    fw.windows.remove(win);
  }

  private static void recordedAlpha() {
    Vm vm = new Vm(List.of(), "fixture");
    vm.networkAllowed = vm.network = false;
    vm.framework.launch("Landroid/app/Activity;");
    Obj activity = vm.framework.stack.element().activity;
    Group panel = Views.make(vm, "Landroid/widget/FrameLayout;", activity, Group.class);
    panel.setBackgroundColor(0xffffffff);
    Group faded = Views.make(vm, "Landroid/widget/FrameLayout;", activity, Group.class);
    faded.forceHasOverlappingRendering(false);
    faded.setAlpha(.5f);
    faded.setBackgroundColor(RED);
    Widget front = Views.make(vm, Framework.VIEW, activity, Widget.class);
    front.setBackgroundColor(BLUE);
    faded.addView(front, Views.frame(vm, 20, 20));
    panel.addView(faded, Views.frame(vm, 40, 20));
    Widget sibling = Views.make(vm, Framework.VIEW, activity, Widget.class);
    sibling.setBackgroundColor(GREEN);
    panel.addView(sibling, Views.frame(vm, 20, 20, 5));
    panel.measure(Widget.EXACTLY | 60, Widget.EXACTLY | 20);
    panel.layout(0, 0, 60, 20);
    Obj picture = vm.construct(RenderNodes.PICTURE);
    Obj canvas = (Obj) vm.call(picture, "beginRecording", "(II)" + GuestCanvas.TYPE, 60, 20);
    panel.draw(canvas);
    vm.call(picture, "endRecording", "()V");
    Obj node = vm.construct(RenderNodes.NODE, "(Ljava/lang/String;)V", "panel");
    vm.call(node, "setPosition", "(IIII)Z", 0, 0, 60, 20);
    panel.draw((Obj) vm.call(node, "beginRecording", "()" + RenderNodes.CANVAS));
    vm.call(node, "endRecording", "()V");
    BufferedImage image = GuestCanvas.buffer(60, 20);
    try (GuestCanvas c = GuestCanvas.window(image)) { c.node((RenderNodes.Node) node.data); }
    for (BufferedImage result : List.of(RenderNodes.render(vm, picture, 60, 20), image)) {
      pixel(result, 30, 10, 0xffff7f7f);
      pixel(result, 10, 10, 0xff7f3fbf); // both draws fade, including where they overlap
      pixel(result, 50, 10, GREEN); // the sibling is opaque
    }
  }

  public static void main(String[] args) {
    retainedScroll();
    recordedAlpha();
    var plain = run(false);
    var recorded = run(true);
    check(plain.contains("step") && plain.contains("scroll") && plain.equals(recorded), plain + " vs " + recorded);
    System.out.println("movie frame pixels and traversal callbacks passed");
  }
}
