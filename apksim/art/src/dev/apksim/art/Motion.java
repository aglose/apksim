package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.awt.geom.AffineTransform;
import java.util.ArrayList;
import java.util.List;

/** android.view.MotionEvent. Pointers are kept in window coordinates, with the current view's transform apart. */
final class Motion implements Hosts.Attached {
  static final String TYPE = "Landroid/view/MotionEvent;";
  static final int[][] HISTORY = {};
  final Vm vm;
  final Obj peer;
  int action, source = 0x1002, buttons, meta, flags, edges, actionButton, device = 1;
  // A display id is event metadata. The simulator still has a single window stack.
  int display, classification;
  float xPrecision = 1, yPrecision = 1;
  long down, when;
  int[] ids = {0};
  float[] xs = {0}, ys = {0};
  float pressure = 1, size = .02f;
  int tool = 1;
  float scrollX, scrollY;
  /** From the receiving view to the window. */
  AffineTransform space = new AffineTransform();
  float dx, dy; // offsetLocation
  float rawX, rawY; // from window to screen
  private record Old(long when, float[] xs, float[] ys) {}
  private List<Old> history = new ArrayList<>();

  Motion(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
  @Override public Obj peer() { return peer; }

  static Motion make(Vm vm, int action, long down, long when, float x, float y) {
    Obj peer = vm.allocate(TYPE);
    Motion m = new Motion(vm, peer);
    peer.data = m;
    m.action = action;
    if ((action & 255) == 1) m.pressure = 0; // synthesized ACTION_UP
    m.down = down;
    m.when = when;
    m.xs[0] = x;
    m.ys[0] = y;
    return m;
  }
  static Motion make(Vm vm, int action, long down, long when, int[] ids, float[] xs, float[] ys) {
    Motion m = make(vm, action, down, when, 0, 0);
    m.ids = ids;
    m.xs = xs;
    m.ys = ys;
    return m;
  }

  Motion copy() {
    Motion m = make(vm, action, down, when, ids.clone(), xs.clone(), ys.clone());
    m.source = source;
    m.display = display;
    m.device = device;
    m.classification = classification;
    m.xPrecision = xPrecision;
    m.yPrecision = yPrecision;
    m.actionButton = actionButton;
    m.buttons = buttons;
    m.meta = meta;
    m.flags = flags;
    m.edges = edges;
    m.pressure = pressure;
    m.size = size;
    m.tool = tool;
    m.scrollX = scrollX;
    m.scrollY = scrollY;
    m.space = new AffineTransform(space);
    m.dx = dx;
    m.dy = dy;
    m.rawX = rawX;
    m.rawY = rawY;
    m.history = new ArrayList<>(history);
    return m;
  }

  int masked() { return action & 255; }
  int actionIndex() { return action >> 8 & 255; }
  int id(int i) { return ids[i]; }
  /** Move into a child whose transform to its parent is given. */
  void enter(AffineTransform child) {
    AffineTransform next = new AffineTransform(space);
    next.concatenate(child);
    space = next;
  }

  private float[] local(float x, float y) {
    float[] p = {x, y};
    if (!space.isIdentity()) try { Group.undo(space, p); }
    catch (java.awt.geom.NoninvertibleTransformException e) { /* a view scaled to nothing: window position */ }
    p[0] += dx;
    p[1] += dy;
    return p;
  }
  private int check(int i) {
    if (i < 0 || i >= ids.length) throw new Vm.Thrown(new IllegalArgumentException("pointerIndex out of range"));
    return i;
  }
  float x() { return x(0); }
  float y() { return y(0); }
  float x(int i) { check(i); return local(xs[i], ys[i])[0]; }
  float y(int i) { check(i); return local(xs[i], ys[i])[1]; }

  /** The same event for only the pointers in the mask, or null when none is left. */
  Motion split(int bits) {
    int n = 0;
    for (int id : ids) if ((bits & 1 << id) != 0) n++;
    if (n == 0) return null;
    if (n == ids.length) return this;
    int[] own = new int[n], indices = new int[n];
    int at = 0, index = -1;
    for (int i = 0; i < ids.length; i++) if ((bits & 1 << ids[i]) != 0) {
      if (i == actionIndex()) index = at;
      own[at] = ids[i];
      indices[at++] = i;
    }
    Motion m = copy();
    m.ids = own;
    m.xs = select(xs, indices);
    m.ys = select(ys, indices);
    // Samples stay in window coordinates until the receiving view asks for them.
    if (!history.isEmpty()) m.history.replaceAll(old ->
        new Old(old.when, select(old.xs, indices), select(old.ys, indices)));
    int masked = masked();
    if (masked == 5 || masked == 6)
      m.action = index < 0 ? 2 : n == 1 ? masked == 5 ? 0 : 1 : masked | index << 8;
    return m;
  }

  private static float[] select(float[] values, int[] indices) {
    float[] out = new float[indices.length];
    for (int i = 0; i < indices.length; i++) out[i] = values[indices[i]];
    return out;
  }

  // ---- the platform's methods ----

  static Motion obtain(Vm vm, long down, long when, int action, float x, float y, int meta) {
    return obtain(vm, down, when, action, x, y, 1, 1, meta, 1, 1, 0, 0);
  }
  static Motion obtain(Vm vm, long down, long when, int action, float x, float y, float pressure, float size, int meta, float xp, float yp, int device, int edges) {
    return obtain(vm, down, when, action, x, y, pressure, size, meta, xp, yp, device, edges, 2, 0);
  }
  static Motion obtain(Vm vm, long down, long when, int action, float x, float y, float pressure, float size, int meta, float xp, float yp,
                       int device, int edges, int source, int display) {
    Motion m = make(vm, action, down, when, x, y);
    m.meta = meta;
    m.tool = 0; // no PointerProperties supplied
    m.source = source;
    m.display = display;
    m.xPrecision = xp;
    m.yPrecision = yp;
    m.pressure = pressure;
    m.size = size;
    m.device = device;
    m.edges = edges;
    return m;
  }
  static Motion obtain(Vm vm, Motion src) { return src.copy(); }
  static Motion obtainNoHistory(Vm vm, Motion src) { Motion m = src.copy(); m.history = new ArrayList<>(); return m; }
  static Motion obtain(Vm vm, long down, long when, int action, int count, Object[] props, Object[] coords, int meta, int buttons,
                       float xp, float yp, int device, int edges, int source, int flags) {
    return obtain(vm, down, when, action, count, props, coords, meta, buttons, xp, yp, device, edges, source, 0, flags);
  }
  static Motion obtain(Vm vm, long down, long when, int action, int count, Object[] props, Object[] coords, int meta, int buttons,
                       float xp, float yp, int device, int edges, int source, int display, int flags) {
    return obtain(vm, down, when, action, count, props, coords, meta, buttons, xp, yp, device, edges, source, display, flags, 0);
  }
  static Motion obtain(Vm vm, long down, long when, int action, int count, Object[] props, Object[] coords, int meta, int buttons,
                       float xp, float yp, int device, int edges, int source, int display, int flags, int classification) {
    int[] ids = new int[count];
    float[] xs = new float[count], ys = new float[count];
    for (int i = 0; i < count; i++) {
      ids[i] = number((Obj) props[i], "id");
      xs[i] = Float.intBitsToFloat(number((Obj) coords[i], "x"));
      ys[i] = Float.intBitsToFloat(number((Obj) coords[i], "y"));
    }
    Motion m = make(vm, action, down, when, ids, xs, ys);
    m.meta = meta;
    m.buttons = buttons;
    m.source = source;
    m.flags = flags;
    m.display = display;
    m.classification = classification;
    m.xPrecision = xp;
    m.yPrecision = yp;
    m.device = device;
    m.edges = edges;
    if (count > 0) {
      m.tool = number((Obj) props[0], "toolType");
      m.pressure = Float.intBitsToFloat(number((Obj) coords[0], "pressure"));
      m.size = Float.intBitsToFloat(number((Obj) coords[0], "size"));
      m.scrollY = Float.intBitsToFloat(axis((Obj) coords[0], 9));
      m.scrollX = Float.intBitsToFloat(axis((Obj) coords[0], 10));
    }
    return m;
  }
  static Motion obtain(Vm vm, long down, long when, int action, int count, float x, float y, float pressure, float size, int meta, float xp, float yp, int device, int edges) {
    return obtain(vm, down, when, action, x, y, pressure, size, meta, xp, yp, device, edges);
  }
  static Motion obtain(Vm vm, long down, long when, int action, int count, int[] ids, Object[] coords, int meta, float xp, float yp, int device, int edges, int source, int flags) {
    Object[] props = new Object[count];
    for (int i = 0; i < count; i++) { Obj p = vm.construct(PROPERTIES); Beans.set(p, "id", ids[i]); props[i] = p; }
    return obtain(vm, down, when, action, count, props, coords, meta, 0, xp, yp, device, edges, source, flags);
  }
  static final String PROPERTIES = "Landroid/view/MotionEvent$PointerProperties;";

  static Object properties(String method, Obj self, Object[] a) {
    switch (method) {
      case "clear()V" -> {
        Beans.set(self, "id", -1);
        Beans.set(self, "toolType", 0);
      }
      case "copyFrom(" + PROPERTIES + ")V" -> {
        Obj source = (Obj) a[0];
        Beans.set(self, "id", number(source, "id"));
        Beans.set(self, "toolType", number(source, "toolType"));
      }
      default -> { return Platform.MISSING; }
    }
    return null;
  }

  static final String COORDS = "Landroid/view/MotionEvent$PointerCoords;";
  private static final String[] SHARES = {"x", "y", "pressure", "size", "touchMajor", "touchMinor", "toolMajor", "toolMinor", "orientation"};
  /** MotionEvent.PointerCoords, whose fields are the first of its axes. */
  static Object coords(Vm vm, String method, Obj self, Object[] a) {
    switch (method) {
      case "getAxisValue(I)F" -> { return axis(self, (int) a[0]); }
      case "setAxisValue(IF)V" -> { Beans.set(self, share((int) a[0]), a[1]); return null; }
      case "clear()V", "copyFrom(" + "Landroid/view/MotionEvent$PointerCoords;" + ")V" -> {
        for (int i = 0; i < 64; i++) if (a.length > 0 || axis(self, i) != 0) Beans.set(self, share(i), a.length > 0 ? axis((Obj) a[0], i) : 0);
        return null;
      }
      default -> { return Beans.call(vm, COORDS, method, self, a); }
    }
  }
  private static String share(int axis) {
    if (axis < 0 || axis > 63) throw new Vm.Thrown(new IllegalArgumentException("Axis out of range."));
    return axis < SHARES.length ? SHARES[axis] : "axis" + axis;
  }
  private static int axis(Obj o, int axis) { return (int) Beans.value(o, share(axis), "F"); }
  private static int number(Obj o, String field) { return (int) Beans.value(o, field, "I"); }

  void recycle() {}
  int getAction() { return action; }
  int getActionMasked() { return masked(); }
  int getActionIndex() { return actionIndex(); }
  int getActionButton() { return actionButton; }
  void setActionButton(int v) { actionButton = v; }
  void setButtonState(int v) { buttons = v; }
  int getClassification() { return classification; }
  void setAction(int v) { action = v; }
  int getPointerCount() { return ids.length; }
  int getPointerId(int i) { return ids[check(i)]; }
  int findPointerIndex(int id) { for (int i = 0; i < ids.length; i++) if (ids[i] == id) return i; return -1; }
  float getX() { return x(); }
  float getY() { return y(); }
  float getX(int i) { return x(i); }
  float getY(int i) { return y(i); }
  float getRawX() { return xs[0] + rawX; }
  float getRawY() { return ys[0] + rawY; }
  float getRawX(int i) { return xs[check(i)] + rawX; }
  float getRawY(int i) { return ys[check(i)] + rawY; }
  float getPressure() { return pressure; }
  float getPressure(int i) { return pressure; }
  float getSize() { return size; }
  float getSize(int i) { return size; }
  float getTouchMajor() { return 20; }
  float getTouchMajor(int i) { return 20; }
  float getTouchMinor() { return 20; }
  float getTouchMinor(int i) { return 20; }
  float getToolMajor(int i) { return 20; }
  float getToolMinor(int i) { return 20; }
  float getOrientation() { return 0; }
  float getOrientation(int i) { return 0; }
  float getXPrecision() { return xPrecision; }
  float getYPrecision() { return yPrecision; }
  int getToolType(int i) { return tool; }
  int getSource() { return source; }
  void setSource(int v) { source = v; }
  boolean isFromSource(int v) { return (source & v) == v; }
  int getDeviceId() { return device; }
  Obj getDevice() { return null; } // injected input has no hardware behind it
  int getDisplayId() { return display; }
  void setDisplayId(int v) { display = v; }
  int getMetaState() { return meta; }
  int getButtonState() { return buttons; }
  boolean isButtonPressed(int button) { return button != 0 && (buttons & button) == button; }
  int getFlags() { return flags; }
  int getEdgeFlags() { return edges; }
  void setEdgeFlags(int v) { edges = v; }
  long getDownTime() { return down; }
  long getEventTime() { return when; }
  long getEventTimeNanos() { return when * 1_000_000; }
  float getAxisValue(int axis) { return getAxisValue(axis, 0); }
  float getAxisValue(int axis, int i) {
    return switch (axis) {
      case 0 -> x(i);
      case 1 -> y(i);
      case 2 -> pressure;
      case 3 -> size;
      case 9 -> scrollY;
      case 10 -> scrollX;
      default -> 0;
    };
  }
  void offsetLocation(float x, float y) { dx += x; dy += y; }
  void setLocation(float x, float y) { offsetLocation(x - x(), y - y()); }
  void transform(Obj matrix) {
    AffineTransform m = (AffineTransform) matrix.data;
    AffineTransform next = new AffineTransform(m);
    next.translate(dx, dy);
    try { next.concatenate(space.createInverse()); space = next.createInverse(); }
    catch (java.awt.geom.NoninvertibleTransformException e) { throw new Vm.Thrown(new IllegalArgumentException("matrix")); }
    dx = dy = 0;
  }
  void addBatch(long when, float x, float y, float pressure, float size, int meta) {
    history.add(new Old(this.when, xs.clone(), ys.clone()));
    double[] p = {x - dx, y - dy};
    space.transform(p, 0, p, 0, 1);
    xs[0] = (float) p[0];
    ys[0] = (float) p[1];
    this.when = when;
  }
  int getHistorySize() { return history.size(); }
  long getHistoricalEventTime(int h) { return history.get(h).when; }
  float getHistoricalX(int h) { return getHistoricalX(0, h); }
  float getHistoricalY(int h) { return getHistoricalY(0, h); }
  float getHistoricalX(int i, int h) { return local(history.get(h).xs[i], history.get(h).ys[i])[0]; }
  float getHistoricalY(int i, int h) { return local(history.get(h).xs[i], history.get(h).ys[i])[1]; }
  long getHistoricalEventTimeNanos(int h) { return history.get(h).when * 1_000_000; }
  float getHistoricalAxisValue(int axis, int h) { return getHistoricalAxisValue(axis, 0, h); }
  float getHistoricalAxisValue(int axis, int i, int h) { return axis == 0 ? getHistoricalX(i, h) : axis == 1 ? getHistoricalY(i, h) : getAxisValue(axis, i); }
  float getHistoricalSize(int h) { return size; }
  float getHistoricalSize(int i, int h) { return size; }
  float getHistoricalTouchMajor(int h) { return 20; }
  float getHistoricalTouchMajor(int i, int h) { return 20; }
  float getHistoricalTouchMinor(int h) { return 20; }
  float getHistoricalTouchMinor(int i, int h) { return 20; }
  float getHistoricalToolMajor(int h) { return 20; }
  float getHistoricalToolMajor(int i, int h) { return 20; }
  float getHistoricalToolMinor(int h) { return 20; }
  float getHistoricalToolMinor(int i, int h) { return 20; }
  float getHistoricalOrientation(int h) { return 0; }
  float getHistoricalOrientation(int i, int h) { return 0; }
  float getToolMajor() { return 20; }
  float getToolMinor() { return 20; }
  void getHistoricalPointerCoords(int i, int h, Obj out) {
    getPointerCoords(i, out);
    Beans.set(out, "x", Float.floatToIntBits(getHistoricalX(i, h)));
    Beans.set(out, "y", Float.floatToIntBits(getHistoricalY(i, h)));
  }
  void addBatch(long when, Object[] coords, int meta) {
    history.add(new Old(this.when, xs.clone(), ys.clone()));
    for (int i = 0; i < ids.length; i++) {
      double[] p = {Float.intBitsToFloat(number((Obj) coords[i], "x")) - dx, Float.intBitsToFloat(number((Obj) coords[i], "y")) - dy};
      space.transform(p, 0, p, 0, 1);
      xs[i] = (float) p[0];
      ys[i] = (float) p[1];
    }
    this.when = when;
  }
  @Override public String toString() {
    StringBuilder b = new StringBuilder("MotionEvent { action=").append(actionToString(action)).append(", actionButton=").append(actionButton);
    for (int i = 0; i < ids.length; i++)
      b.append(", id[").append(i).append("]=").append(ids[i]).append(", x[").append(i).append("]=").append(x(i)).append(", y[").append(i).append("]=").append(y(i));
    return b.append(", metaState=").append(meta).append(", flags=0x").append(Integer.toHexString(flags)).append(", edgeFlags=0x").append(Integer.toHexString(edges))
        .append(", pointerCount=").append(ids.length).append(", historySize=").append(history.size()).append(", eventTime=").append(when)
        .append(", downTime=").append(down).append(", deviceId=").append(device).append(", source=0x").append(Integer.toHexString(source)).append(", displayId=").append(display).append(" }").toString();
  }
  static int axisFromString(String s) {
    String name = s.startsWith("AXIS_") ? s : "AXIS_" + s;
    for (int i = 0; i < AXES.length; i++) if (AXES[i].equals(name)) return i;
    try { return Integer.parseInt(s); } catch (NumberFormatException e) { return -1; }
  }
  private static final String[] AXES = {"AXIS_X", "AXIS_Y", "AXIS_PRESSURE", "AXIS_SIZE", "AXIS_TOUCH_MAJOR", "AXIS_TOUCH_MINOR", "AXIS_TOOL_MAJOR", "AXIS_TOOL_MINOR",
      "AXIS_ORIENTATION", "AXIS_VSCROLL", "AXIS_HSCROLL", "AXIS_Z", "AXIS_RX", "AXIS_RY", "AXIS_RZ", "AXIS_HAT_X", "AXIS_HAT_Y", "AXIS_LTRIGGER", "AXIS_RTRIGGER",
      "AXIS_THROTTLE", "AXIS_RUDDER", "AXIS_WHEEL", "AXIS_GAS", "AXIS_BRAKE", "AXIS_DISTANCE", "AXIS_TILT", "AXIS_SCROLL", "AXIS_RELATIVE_X", "AXIS_RELATIVE_Y"};
  float getHistoricalPressure(int h) { return pressure; }
  float getHistoricalPressure(int i, int h) { return pressure; }
  void getPointerCoords(int i, Obj out) {
    Beans.set(out, "x", Float.floatToIntBits(x(i)));
    Beans.set(out, "y", Float.floatToIntBits(y(i)));
    Beans.set(out, "pressure", Float.floatToIntBits(pressure));
    Beans.set(out, "size", Float.floatToIntBits(size));
  }
  void getPointerProperties(int i, Obj out) { Beans.set(out, "id", ids[check(i)]); Beans.set(out, "toolType", tool); }

  static String actionToString(int action) {
    return switch (action & 255) {
      case 0 -> "ACTION_DOWN";
      case 1 -> "ACTION_UP";
      case 2 -> "ACTION_MOVE";
      case 3 -> "ACTION_CANCEL";
      case 4 -> "ACTION_OUTSIDE";
      case 5 -> "ACTION_POINTER_DOWN(" + (action >> 8) + ")";
      case 6 -> "ACTION_POINTER_UP(" + (action >> 8) + ")";
      case 7 -> "ACTION_HOVER_MOVE";
      case 8 -> "ACTION_SCROLL";
      case 9 -> "ACTION_HOVER_ENTER";
      case 10 -> "ACTION_HOVER_EXIT";
      default -> Integer.toString(action);
    };
  }
  static String axisToString(int axis) { return axis >= 0 && axis < AXES.length ? AXES[axis] : Integer.toString(axis); }

  /** Velocity by least squares over the last 100 ms, as the platform's default strategy fits it. */
  static final class Velocity implements Hosts.Attached {
    static final String TYPE = "Landroid/view/VelocityTracker;";
    private record Sample(long when, int[] ids, float[] xs, float[] ys) {}
    private final List<Sample> samples = new ArrayList<>();
    private final Obj peer;
    private final java.util.Map<Integer, float[]> computed = new java.util.HashMap<>();
    private int active;
    Velocity(Vm vm, Obj peer) { this.peer = peer; }
    @Override public Obj peer() { return peer; }
    static Velocity obtain(Vm vm) {
      Obj peer = vm.allocate(TYPE);
      Velocity v = new Velocity(vm, peer);
      peer.data = v;
      return v;
    }
    void recycle() { clear(); }
    void clear() { samples.clear(); computed.clear(); }
    void addMovement(Motion e) {
      if (e.masked() == 0) clear();
      if (e.masked() == 5) forget(e.ids[e.action >> 8 & 255]);
      if (e.masked() == 1 || e.masked() == 6) { // the up position repeats the last move
        if (!samples.isEmpty() && e.when - samples.get(samples.size() - 1).when > 40) samples.clear();
        return;
      }
      active = e.ids[0];
      for (Old old : e.history) samples.add(new Sample(old.when, e.ids, shift(old.xs, e, true), shift(old.ys, e, false)));
      float[] xs = new float[e.ids.length], ys = new float[e.ids.length];
      for (int i = 0; i < xs.length; i++) { xs[i] = e.x(i); ys[i] = e.y(i); }
      samples.add(new Sample(e.when, e.ids, xs, ys));
      while (samples.size() > 20) samples.remove(0);
    }
    /** A finger that comes back with the id of one that lifted has its own pace. */
    private void forget(int id) {
      for (int j = 0; j < samples.size(); j++) {
        Sample s = samples.get(j);
        for (int i = 0; i < s.ids.length; i++) {
          if (s.ids[i] != id) continue;
          int[] ids = s.ids.clone();
          ids[i] = -1;
          samples.set(j, new Sample(s.when, ids, s.xs, s.ys));
          break;
        }
      }
    }
    private static float[] shift(float[] v, Motion e, boolean x) {
      float[] out = v.clone();
      for (int i = 0; i < out.length; i++) out[i] += x ? e.x(i) - e.xs[i] : e.y(i) - e.ys[i];
      return out;
    }
    void computeCurrentVelocity(int units) { computeCurrentVelocity(units, Float.MAX_VALUE); }
    void computeCurrentVelocity(int units, float max) {
      computed.clear();
      if (samples.isEmpty()) return;
      Sample last = samples.get(samples.size() - 1);
      for (int id : last.ids) {
        double n = 0, st = 0, sx = 0, sy = 0, stt = 0, stx = 0, sty = 0;
        for (int s = samples.size() - 1; s >= 0; s--) {
          Sample p = samples.get(s);
          if (last.when - p.when > 100) break;
          for (int i = 0; i < p.ids.length; i++) if (p.ids[i] == id) {
            double t = p.when - last.when;
            n++;
            st += t;
            sx += p.xs[i];
            sy += p.ys[i];
            stt += t * t;
            stx += t * p.xs[i];
            sty += t * p.ys[i];
          }
        }
        double d = n * stt - st * st;
        if (n < 2 || d == 0) continue;
        float vx = (float) ((n * stx - st * sx) / d * units), vy = (float) ((n * sty - st * sy) / d * units);
        computed.put(id, new float[]{Math.max(-max, Math.min(max, vx)), Math.max(-max, Math.min(max, vy))});
      }
    }
    private float value(int id, int axis) { float[] v = computed.get(id); return v == null ? 0 : v[axis]; }
    float getXVelocity() { return value(active, 0); }
    float getYVelocity() { return value(active, 1); }
    float getXVelocity(int id) { return value(id, 0); }
    float getYVelocity(int id) { return value(id, 1); }
    boolean isAxisSupported(int axis) { return axis == 0 || axis == 1; }
    float getAxisVelocity(int axis) { return value(active, axis); }
    float getAxisVelocity(int axis, int id) { return value(id, axis); }
  }
}
