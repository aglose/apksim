package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.awt.image.BufferedImage;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

/** Every window of the app in the order they were shown, with input routing between them. */
final class Windows {
  private final Framework fw;
  private final Vm vm;
  final List<Win> all = new java.util.concurrent.CopyOnWriteArrayList<>(); // another looper's thread may show a dialog
  boolean touchMode;
  private Obj handler;
  private Win touched;
  Win active;
  Drags drag;
  final Selections selections;
  final List<Magnifiers> magnifiers = new ArrayList<>();
  float[] pointer; // where the first finger that is down is, on the screen
  private int activeCount; // fingers that are down, without one that is just lifting
  boolean hasActiveTouch() { return activeCount > 0; }
  private int singleId; // the only one: a move of one finger needs no arrays of its own
  private float singleX, singleY;
  private int[] activeIds; // the first activeCount are all of them when there are more: kept and reused, so often longer
  private float[] activeXs, activeYs;

  Windows(Framework fw) {
    this.fw = fw;
    vm = fw.vm;
    selections = new Selections(fw);
    touchMode = true;
  }

  Obj handler() {
    if (handler == null) {
      handler = vm.allocate("Landroid/os/Handler;");
      vm.call(handler, "<init>", "(Landroid/os/Looper;)V", fw.loopers.mainLooper());
    }
    return handler;
  }

  private static int sublayer(int type) {
    return switch (type) {
      case 1001 -> -2; // application media
      case 1004 -> -1; // media overlay
      case 1000, 1003 -> 1; // panel, attached dialog
      case 1002 -> 2; // sub panel
      case 1005 -> 3; // above sub panel
      default -> 0;
    };
  }

  Win add(Widget root, Lp.Window params, Screen owner) {
    Win win = new Win(fw, root, params, owner);
    int at = all.size();
    // Toasts and other system windows stay above the app's.
    if (params.type < 2000) while (at > 0 && all.get(at - 1).params.type >= 2000) at--;
    // A subwindow stays with its parent, even if another dialog was already open above it.
    int layer = sublayer(params.type);
    if (layer != 0 && params.token instanceof Obj token && token.data instanceof Win parent) {
      int index = all.indexOf(parent);
      if (index >= 0) {
        if (layer < 0) {
          at = index;
          while (at > 0 && all.get(at - 1).params.token == token && sublayer(all.get(at - 1).params.type) > layer) at--;
        } else {
          at = index + 1;
          while (at < all.size() && all.get(at).params.token == token && sublayer(all.get(at).params.type) <= layer) at++;
        }
      }
    }
    // An activity's own window lies under every other window of the activity: a dialog can be shown from onStart, before it.
    if (owner != null && owner.window.params == params) for (int i = 0; i < at; i++) if (all.get(i).owner == owner) at = i;
    all.add(at, win);
    fw.modalAttached = true;
    fw.invalidate();
    vm.wakeMain();
    return win;
  }

  void remove(Win win) {
    if (win == null || !all.remove(win)) return;
    flushMovie();
    win.close();
    if (touched == win) {
      touched = null;
      forgetPointers();
    }
    if (active == win) active = null;
    refocus();
    fw.invalidate();
  }

  List<Win> of(Screen screen) {
    List<Win> out = new ArrayList<>();
    for (Win w : all) if (w.owner == screen) out.add(w);
    return out;
  }

  Win of(Object view) {
    for (Win w : all) if (w.root.peer == view) return w;
    return null;
  }

  /** Windows on the screen, from back to front. */
  List<Win> shown() {
    List<Win> out = new ArrayList<>();
    if (fw.stack.isEmpty()) return out;
    List<Screen> screens = new ArrayList<>();
    for (Screen s : fw.stack) { screens.add(0, s); if (!s.translucent()) break; }
    for (Screen s : screens) for (Win w : all) if (w.owner == s && w.visible) out.add(w);
    return out;
  }

  Win top() {
    Screen s = fw.stack.peek();
    for (int i = all.size() - 1; i >= 0; i--) if (all.get(i).owner == s && all.get(i).focusable()) return all.get(i);
    return null;
  }

  /** Give window focus to the front window of a resumed activity. */
  void refocus() {
    Screen s = fw.stack.peek();
    Win next = s == null || !s.resumed || !s.wantsFocus ? null : top();
    if (next == active || next != null && next.first) return; // focus follows the first frame
    Win old = active;
    active = next;
    if (old != null) old.focused(false);
    if (active == next && next != null) next.focused(true);
  }

  void flushMovie() {
    TestMovies recording = vm.movies;
    if (recording != null && vm.threads.isMain()) recording.flush(this);
  }

  // Committed onDraw commands have their own budget, independent of test recording.
  final MovieFrames content = new MovieFrames(null);
  volatile MovieFrames movie;
  boolean captureChild;
  private Screen remoteTouch;

  void frame() {
    TestMovies recording = vm.movies;
    if (recording == null && !captureChild) movie = null;
    else if (movie == null) movie = new MovieFrames(recording);
    else movie.owner = recording; // shared fixtures can invalidate only a child in the next method
    List<Win> shown = shown();
    for (Win w : shown) if (!w.removed) w.traverse(movie);
    // Keep the traversal's order. Computing it again would query the activities' themes.
    if (movie != null) movie.windows = shown;
    refocus();
  }

  /** The screen as it is now. The caller may hand the image to Scratch.done when nothing shows it any more. */
  BufferedImage render() {
    return composeScreens(shown(), null);
  }

  // A child returns just one activity's windows, including its dim layer, on transparent pixels.
  BufferedImage layer(Screen screen, boolean recording) {
    if (recording && movie == null) return null;
    var list = (recording ? movie.windows : shown()).stream().filter(w -> w.owner == screen).toList();
    if (recording && list.stream().anyMatch(w -> (w.params.flags & 0x2000) != 0)) return null;
    return composite(list, recording ? movie : null, true);
  }

  private BufferedImage composeScreens(List<Win> shown, MovieFrames capture) {
    if (vm.processes == null || vm.processes.isOther() || fw.stack.stream().noneMatch(s -> s.remote != null))
      return composite(shown, capture, false);
    List<Screen> order = new ArrayList<>();
    for (Screen screen : fw.stack) {
      order.add(0, screen);
      if (!screen.translucent()) break;
    }
    BufferedImage image = Scratch.image(fw.width, fw.height);
    var g = image.createGraphics();
    try {
      g.setColor(java.awt.Color.WHITE);
      g.fillRect(0, 0, fw.width, fw.height);
      for (Screen s : order) {
        if (s.remoteEnded) continue;
        BufferedImage layer = s.remote == null ? layer(s, capture != null) : vm.processes.picture(s, capture != null);
        if (layer == null) {
          if (capture != null) { Scratch.done(image); return null; }
          continue;
        }
        try { g.drawImage(layer, 0, 0, null); }
        finally { Scratch.done(layer); }
      }
    } finally { g.dispose(); }
    return image;
  }

  /** Main looper, after traversal. Only the caller owns the returned pixels. */
  BufferedImage movieFrame() {
    if (movie == null || movie.owner != vm.movies || !fw.drawingEnabled) return null;
    boolean drawn = false;
    for (Win w : movie.windows) {
      if ((w.params.flags & 0x2000) != 0) return null; // FLAG_SECURE
      if (!w.removed && w.visible && w.root.visibility == 0 && movie.get(w.root) != null) drawn = true;
    }
    return drawn || fw.stack.stream().anyMatch(s -> s.remote != null) ? composeScreens(movie.windows, movie) : null;
  }

  private BufferedImage composite(List<Win> shown, MovieFrames movie, boolean layer) {
    BufferedImage image = Scratch.image(fw.width, fw.height);
    long start = System.nanoTime();
    boolean bare = shown.isEmpty() || shown.get(0).phone != null && shown.get(0).phone.floating;
    GuestCanvas.window(image, c -> {
      if (!layer) c.draw(new java.awt.Rectangle(0, 0, fw.width, fw.height), new GuestCanvas.Ink(bare ? 0xff404040 : 0xffffffff));
      for (Win w : shown) if (movie == null || !w.removed && movie.get(w.root) != null) w.draw(c, movie);
      if (movie == null) {
        if (!magnifiers.isEmpty()) Magnifiers.draw(magnifiers, c.current(), c);
        selections.draw(c);
        if (drag != null) drag.draw(c);
      }
    });
    if (movie == null) Gpu.took((System.nanoTime() - start) / 1e6);
    return image;
  }

  /** What a screen reader could reach: the window in front and those over it. */
  List<Win> read() {
    List<Win> shown = shown();
    Win top = top();
    return top == null || !shown.contains(top) ? shown : shown.subList(shown.indexOf(top), shown.size());
  }

  String nodes() {
    StringBuilder out = new StringBuilder();
    for (Win w : read()) for (AccessNodes.Node n : Nodes.read(w.root)) View.node(out, n);
    return out.toString();
  }

  /** The center of the node that shows a text, whole before one line of it, and a hint last. */
  int[] match(String query) {
    List<Win> read = new ArrayList<>(read());
    java.util.Collections.reverse(read);
    for (Win w : read) {
      int[] at = View.match(Nodes.read(w.root), query);
      if (at != null) return at;
    }
    return null;
  }

  /** Every shown view of the windows that take input. */
  List<Widget> views() {
    List<Widget> out = new ArrayList<>();
    for (Win w : read()) Nodes.visible(w.root, out);
    return out;
  }

  // ---- input ----

  void touchMode(boolean on) {
    if (touchMode == on) return;
    touchMode = on;
    for (Win w : all) {
      if (w.removed) continue;
      w.observers().touchMode(on);
      if (on && w.focus instanceof Widget f && !f.focusInTouch) w.clearFocus();
      if (!on && w.focus == null && w.visible) w.root.restoreDefaultFocus();
    }
  }

  Win at(double x, double y) { return at(x, y, false); }

  private Win at(double x, double y, boolean down) {
    return at(x, y, down, null);
  }

  private Win at(double x, double y, boolean down, Screen only) {
    List<Win> shown = shown();
    for (int i = shown.size() - 1; i >= 0; i--) {
      Win w = shown.get(i);
      if (only != null && w.owner != only) continue;
      if (w.root.visibility != 0 || (w.params.flags & 16) != 0) continue; // not touchable
      boolean modal = (w.params.flags & (8 | 32)) == 0;
      boolean inRegion = w.touchable == null || w.touchable.contains(x - w.x, y - w.y);
      if (inRegion && (modal || w.contains(x, y))) return w;
      // WATCH_OUTSIDE_TOUCH sees just the initial down, including a hole in the touch region.
      if (down && !modal && (w.params.flags & 0x40000) != 0) {
        Motion m = Motion.make(vm, 4, fw.now(), fw.now(), (float) x - w.x, (float) y - w.y);
        m.rawX = w.x;
        m.rawY = w.y;
        w.root.vTouch(m);
      }
    }
    return null;
  }

  /** Send a pointer event given in screen coordinates. */
  boolean touch(int action, long down, long at, int[] ids, float[] xs, float[] ys) {
    if ((action & 255) == 0) lastAt = Math.round(xs[0]) + "," + Math.round(ys[0]);
    if (vm.processes != null && !vm.processes.isOther()) {
      if ((action & 255) == 0) {
        remoteTouch = null;
        touched = null;
        for (Screen s : List.copyOf(fw.stack)) {
          if (s.remoteEnded) continue;
          if (s.remote != null) {
            if (vm.processes.pointer(s, action, down, at, ids, xs, ys)) { remoteTouch = s; return true; }
          } else if (pointerTo(s, action, down, at, ids, xs, ys)) return true;
          if (!s.translucent()) break;
        }
        return false;
      }
      if (remoteTouch != null) {
        Screen s = remoteTouch;
        if ((action & 255) == 1 || (action & 255) == 3) remoteTouch = null;
        return !s.remoteEnded && vm.processes.pointer(s, action, down, at, ids, xs, ys);
      }
    }
    return pointerTo(null, action, down, at, ids, xs, ys);
  }

  boolean pointerTo(Screen only, int action, long down, long at, int[] ids, float[] xs, float[] ys) {
    fw.vm.jit.used();
    track(action, ids, xs, ys);
    if (drag != null) {
      int masked = action & 255, held = 0;
      for (int i = 0; i < ids.length; i++) if (ids[i] == drag.finger) held = i;
      boolean lifts = masked == 1 || masked == 6 && ids[action >> 8 & 255] == drag.finger;
      if (lifts) drag.drop(xs[held], ys[held]); else if (masked == 3) drag.end(false); else drag.move(xs[held], ys[held]);
      return true;
    }
    if (selections.touch(action & 255, xs[0], ys[0])) return true;
    lastDown = down;
    if ((action & 255) == 0) {
      touchMode(true);
      touched = at(xs[0], ys[0], true, only);
    }
    Win win = touched;
    if (win == null || win.removed) return false;
    float[] wx = xs.clone(), wy = ys.clone();
    for (int i = 0; i < wx.length; i++) { wx[i] -= win.x; wy[i] -= win.y; }
    Motion m = Motion.make(vm, action, down, at, ids.clone(), wx, wy);
    m.rawX = win.x;
    m.rawY = win.y;
    boolean handled = win.root.vTouch(m);
    if (!handled && (action & 255) == 0 && !win.contains(xs[0], ys[0]) && win.outside != null) {
      win.outside.run();
      touched = null;
      return true;
    }
    if ((action & 255) == 1 || (action & 255) == 3) touched = null;
    return handled || only != null;
  }

  /** Keep the fingers that stay down after this event. */
  private void track(int action, int[] ids, float[] xs, float[] ys) {
    int masked = action & 255, n = ids.length;
    if (masked == 1 || masked == 3) { forgetPointers(); return; }
    int lifted = masked == 6 && n > 1 ? action >> 8 & 255 : n; // n: none
    activeCount = lifted < n ? n - 1 : n;
    int first = lifted == 0 ? 1 : 0;
    if (activeCount == 1) {
      singleId = ids[first];
      singleX = xs[first];
      singleY = ys[first];
    } else {
      if (activeIds == null || activeIds.length < activeCount) {
        int room = Math.max(activeCount, 4);
        activeIds = new int[room];
        activeXs = new float[room];
        activeYs = new float[room];
      }
      for (int i = 0; i < activeCount; i++) {
        int from = i < lifted ? i : i + 1;
        activeIds[i] = ids[from];
        activeXs[i] = xs[from];
        activeYs[i] = ys[from];
      }
    }
    if (pointer == null) pointer = new float[2];
    pointer[0] = xs[first];
    pointer[1] = ys[first];
  }

  private void forgetPointers() {
    activeCount = 0;
    pointer = null;
  }

  /** The pointer id of the finger that {@link #pointer} is about. */
  int firstFinger() { return activeCount > 1 ? activeIds[0] : singleId; }

  private long lastDown;
  /** Where the last touch went down, in the display's pixels: `stats` tells what a click reached. */
  String lastAt = "none";
  /** What is touched hears that the gesture is no longer its own. */
  void cancelTouch() {
    Win win = touched;
    touched = null;
    if (win == null || win.removed || activeCount == 0) return;
    boolean one = activeCount == 1;
    // The event keeps its arrays, and their length is its number of fingers.
    int[] ids = one ? new int[] {singleId} : Arrays.copyOf(activeIds, activeCount);
    float[] wx = one ? new float[] {singleX} : Arrays.copyOf(activeXs, activeCount);
    float[] wy = one ? new float[] {singleY} : Arrays.copyOf(activeYs, activeCount);
    forgetPointers();
    for (int i = 0; i < wx.length; i++) { wx[i] -= win.x; wy[i] -= win.y; }
    Motion m = Motion.make(vm, 3, lastDown, fw.now(), ids, wx, wy);
    m.rawX = win.x;
    m.rawY = win.y;
    win.root.vTouch(m);
  }

  /** Nothing is held any more: the screen under the fingers goes away. A drag ends without a drop. */
  void cancelInput() {
    if (drag != null) drag.end(false);
    cancelTouch();
    touched = null;
    remoteTouch = null;
    forgetPointers();
  }

  private Win hovered;
  /** The mouse moves over the screen with no button down. */
  boolean hover(float x, float y) {
    Win win = at(x, y);
    if (win != null && !win.contains(x, y)) win = null;
    boolean used = false;
    if (hovered != null && hovered != win && !hovered.removed) used = hover(hovered, 10, x, y);
    if (win != null) {
      if (hovered != win) used |= hover(win, 9, x, y);
      used |= hover(win, 7, x, y);
    }
    hovered = win;
    return used;
  }
  private boolean hover(Win win, int action, float x, float y) {
    Motion m = Motion.make(vm, action, fw.now(), fw.now(), x - win.x, y - win.y);
    m.source = 0x2002;
    m.tool = 3;
    m.rawX = win.x;
    m.rawY = win.y;
    return win.root.vGeneric(m);
  }

  boolean wheel(float x, float y, float h, float v) {
    if (vm.processes != null && !vm.processes.isOther()) {
      for (Screen s : List.copyOf(fw.stack)) {
        if (s.remoteEnded) continue;
        if (s.remote == null ? wheelTo(s, x, y, h, v) : vm.processes.wheel(s, x, y, h, v)) return true;
        if (!s.translucent()) break;
      }
      return false;
    }
    return wheelTo(null, x, y, h, v);
  }

  boolean wheelTo(Screen only, float x, float y, float h, float v) {
    Win win = at(x, y, false, only);
    if (win == null) return false;
    Motion m = Motion.make(vm, 8, fw.now(), fw.now(), x - win.x, y - win.y);
    m.source = 0x2002;
    m.scrollX = h;
    m.scrollY = v;
    m.rawX = win.x;
    m.rawY = win.y;
    m.tool = 3;
    return win.root.vGeneric(m) || only != null;
  }

  /** Deliver a key press to the window with focus, then move focus if nothing used it. */
  boolean key(int code, int meta) {
    fw.vm.jit.used();
    Win win = top();
    if (win == null) return false;
    boolean down = keyEvent(win, Keys.make(vm, 0, code, meta));
    return keyEvent(win, Keys.make(vm, 1, code, meta)) || down;
  }

  boolean keyEvent(Win win, Keys k) {
    if (win.focus instanceof Widget && win.root.dispatchKeyEventPreIme(k)) return true;
    if (win.root.vKey(k)) return true;
    if (k.action != 0) return false;
    if ((k.meta & 0x1000) != 0 && !Keys.isModifierKey(k.code) && win.root.vShortcut(k)) return true;
    return navigate(win, k.code, k.meta);
  }

  private boolean navigate(Win win, int code, int meta) {
    int direction = switch (code) {
      case 19 -> 33; case 20 -> 130; case 21 -> 17; case 22 -> 66; case 61 -> (meta & 1) != 0 ? 1 : 2; default -> 0;
    };
    if (direction == 0) return false;
    if (touchMode) { touchMode(false); if (win.focus != null && direction > 2) return true; }
    if (!(win.focus instanceof Widget from)) return win.root.restoreDefaultFocus() || win.nearest(win.root, null, direction) instanceof Widget w && w.vRequestFocus(direction, null);
    View next = win.search(from, direction);
    return next instanceof Widget w && w != from && w.vRequestFocus(direction, null);
  }
}
