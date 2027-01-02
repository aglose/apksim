package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.awt.image.BufferedImage;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;

/** Drag and drop: from View.startDragAndDrop until the finger lifts, touches move the shadow and views get drag events instead. */
final class Drags {
  static final String EVENT = "Landroid/view/DragEvent;", SHADOW = "Landroid/view/View$DragShadowBuilder;";
  static final int STARTED = 1, LOCATION = 2, DROP = 3, ENDED = 4, ENTERED = 5, EXITED = 6;
  private static final int GLOBAL = 0x100, OPAQUE = 0x200, SAME_APP = 0x1000;
  static {
    Hosts.host(EVENT, Event.class);
    Hosts.host(SHADOW, Shadow.class);
  }
  static void hosts() {}

  /** android.view.DragEvent */
  static final class Event implements Hosts.Attached {
    private final Obj peer;
    int action;
    float x, y;
    Drags drag;
    boolean result;
    Event(Vm vm, Obj peer) { this.peer = peer; }
    @Override public Obj peer() { return peer; }
    static Event make(Drags d, int action, float x, float y) {
      Obj o = d.vm.allocate(EVENT);
      Event e = new Event(d.vm, o);
      o.data = e;
      e.drag = d;
      e.action = action;
      e.x = x;
      e.y = y;
      return e;
    }
    int getAction() { return action; }
    float getX() { return x; }
    float getY() { return y; }
    Obj getClipData() { return action == DROP ? drag.clip : null; }
    Obj getClipDescription() { return action == ENDED || drag.clip == null ? null : (Obj) drag.vm.call(drag.clip, "getDescription", "()" + Clips.ABOUT); }
    Object getLocalState() { return drag.local; }
    boolean getResult() { return result; }
    int describeContents() { return 0; }
    @Override public String toString() { return "DragEvent{" + Integer.toHexString(System.identityHashCode(this)) + " action=" + action + " @ (" + x + ", " + y + ")}"; }
  }

  /** android.view.View.DragShadowBuilder */
  static final class Shadow implements Hosts.Peer {
    private final Vm vm;
    private View view;
    Shadow(Vm vm, Obj peer) { this.vm = vm; }
    void init() {}
    void init(View v) { view = v; }
    View getView() { return view; }
    void onProvideShadowMetrics(Obj size, Obj touch) {
      if (view == null) return;
      vm.call(size, "set", "(II)V", view.width, view.height);
      vm.call(touch, "set", "(II)V", view.width / 2, view.height / 2);
    }
    void onDrawShadow(Obj canvas) { if (view != null) vm.call(view.peer, "draw", Widget.CANVAS, canvas); }
  }

  private final Vm vm;
  private final Win win;
  private final Widget from;
  final Obj clip;
  final Object local;
  private final int flags;
  final int finger; // the pointer id of the one that holds it
  private final Set<Widget> takers = new LinkedHashSet<>();
  private BufferedImage image;
  private int touchX, touchY;
  private float x, y;
  private Widget over;
  private boolean ended;

  private Drags(Widget from, Win win, Obj clip, Object local, int flags, int finger) {
    vm = from.vm;
    this.from = from;
    this.win = win;
    this.clip = clip;
    this.local = local;
    this.flags = flags;
    this.finger = finger;
  }

  static boolean start(Widget v, Obj clip, Obj shadow, Object local, int flags) {
    Vm vm = v.vm;
    Win win = v.attachedWin();
    Windows all = vm.framework.windows;
    if (win == null) return false;
    if (shadow == null) throw new Vm.Thrown(new NullPointerException("Attempt to invoke virtual method 'void android.view.View$DragShadowBuilder.onProvideShadowMetrics(android.graphics.Point, android.graphics.Point)' on a null object reference"));
    Drags d = new Drags(v, win, clip, local, flags, all.firstFinger());
    d.picture(shadow);
    if (all.drag != null || all.pointer == null) return false; // only what a finger holds can be dragged
    d.x = all.pointer[0];
    d.y = all.pointer[1];
    all.drag = d;
    all.cancelTouch();
    vm.framework.loopers.postMain(d::begin);
    vm.framework.invalidate();
    return true;
  }

  private void picture(Obj shadow) {
    String point = "Landroid/graphics/Point;";
    Obj size = vm.construct(point), touch = vm.construct(point);
    vm.call(shadow, "onProvideShadowMetrics", "(" + point + point + ")V", size, touch);
    int w = at(size, "x"), h = at(size, "y");
    touchX = at(touch, "x");
    touchY = at(touch, "y");
    if ((w | h | touchX | touchY) < 0) throw new Vm.Thrown(new IllegalStateException("Drag shadow dimensions must not be negative"));
    if (w == 0 || h == 0) throw new Vm.Thrown(new IllegalStateException("Drag shadow dimensions must be positive"));
    BufferedImage made = GuestCanvas.buffer(w, h);
    try (GuestCanvas c = new GuestCanvas(GuestCanvas.graphics(made), w, h, null)) { vm.call(shadow, "onDrawShadow", Widget.CANVAS, c.peer); }
    image = made;
  }
  private static int at(Obj point, String part) { return point.fields == null ? 0 : (int) point.fields.getOrDefault(part, 0); }
  void shadow(Obj builder) { picture(builder); vm.framework.invalidate(); }
  boolean from(Widget v) { return v.attachedWin() == win; }

  /** Only the window that the drag began in, unless it was started for others. */
  private List<Win> targets() { return (flags & (GLOBAL | SAME_APP)) != 0 ? vm.framework.windows.shown() : win.removed ? List.of() : List.of(win); }

  private void begin() {
    if (ended) return;
    for (Win w : targets()) dispatch(w.root, Event.make(this, STARTED, x - w.x, y - w.y));
    if (!ended) move(x, y);
  }

  /** What a view and those in it answer. A taker is a view that said yes to the start. */
  boolean dispatch(Widget w, Event e) {
    if (w.has("dispatchDragEvent", "(" + EVENT + ")Z")) return (int) w.up("dispatchDragEvent", "(" + EVENT + ")Z", e.peer) != 0;
    return w.dispatchDragEvent(e);
  }
  boolean inside(Widget w, Event e) {
    if (e.action == ENDED) return false; // sent to each taker
    boolean any = false;
    float ex = e.x, ey = e.y;
    for (int i = w.children.size() - 1; i >= 0 && !any; i--) {
      if (!(w.children.get(i) instanceof Widget k) || k.visibility != 0) continue;
      double[] at = {ex + w.scrollX - k.l, ey + w.scrollY - k.t};
      if (k.moved()) {
        try { k.matrix().inverseTransform(at, 0, at, 0, 1); } catch (java.awt.geom.NoninvertibleTransformException flat) { continue; }
      }
      if (e.action != STARTED && (!k.pointIn((float) at[0], (float) at[1], 0) || !holds(k))) continue;
      e.x = (float) at[0];
      e.y = (float) at[1];
      boolean took = dispatch(k, e);
      e.x = ex;
      e.y = ey;
      if (e.action != STARTED) any = took;
    }
    return any;
  }
  private boolean holds(Widget w) {
    if (takers.contains(w)) return true;
    for (View c : w.children) if (c instanceof Widget k && k.visibility == 0 && holds(k)) return true;
    return false;
  }
  /** The event at one view, after what lies in it did not want it. */
  boolean at(Widget w, Event e) {
    if (e.action == STARTED) {
      boolean yes = w.dragHandler(e.peer);
      if (yes) takers.add(w);
      return yes;
    }
    if (!takers.contains(w)) return false;
    if (over != w) { // left and entered before the first place in it
      Widget old = over;
      over = w;
      if (old != null) old.dragHandler(Event.make(this, EXITED, 0, 0).peer);
      w.dragHandler(Event.make(this, ENTERED, 0, 0).peer);
    }
    hit = true;
    result = w.dragHandler(e.peer);
    return true;
  }
  private boolean hit, result;

  void move(float x, float y) {
    this.x = x;
    this.y = y;
    vm.framework.invalidate();
    send(LOCATION);
  }
  private void send(int action) {
    hit = result = false;
    List<Win> all = targets();
    for (int i = all.size() - 1; i >= 0; i--) {
      Win w = all.get(i);
      if (!w.contains(x, y)) continue;
      dispatch(w.root, Event.make(this, action, x - w.x, y - w.y));
      break;
    }
    if (!hit && over != null) {
      Widget old = over;
      over = null;
      old.dragHandler(Event.make(this, EXITED, 0, 0).peer);
    }
  }
  void drop(float x, float y) {
    this.x = x;
    this.y = y;
    send(DROP);
    end(hit && result);
  }
  void end(boolean accepted) {
    if (ended) return;
    ended = true;
    vm.framework.windows.drag = null;
    vm.framework.invalidate();
    for (Widget w : new ArrayList<>(takers)) {
      Event e = Event.make(this, ENDED, 0, 0);
      e.result = accepted;
      w.dragHandler(e.peer);
    }
  }
  void draw(GuestCanvas c) {
    if (image == null) return;
    GuestCanvas.Ink ink = new GuestCanvas.Ink(((flags & OPAQUE) != 0 ? 255 : 180) << 24);
    java.awt.Rectangle whole = new java.awt.Rectangle(0, 0, image.getWidth(), image.getHeight());
    c.image(image, whole, new java.awt.geom.Rectangle2D.Float(x - touchX, y - touchY, whole.width, whole.height), ink);
  }
}
