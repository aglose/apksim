package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.awt.geom.AffineTransform;
import java.util.ArrayList;
import java.util.List;

/** android.view.animation: the older view animations, their loaders, and ViewPropertyAnimator. */
final class Animations {
  private static final String PKG = "Landroid/view/animation/", ANIMATION = PKG + "Animation;", TRANSFORM = PKG + "Transformation;";
  private Animations() {}

  static void hosts() {
    Hosts.host(ANIMATION, View.class);
    for (String kind : new String[]{"Alpha", "Translate", "Scale", "Rotate"}) Hosts.host(PKG + kind + "Animation;", View.class);
    Hosts.host(PKG + "AnimationSet;", Set.class);
    Hosts.host(TRANSFORM, Transform.class);
    Hosts.host(PKG + "AnimationUtils;", Utils.class);
    Hosts.host("Landroid/view/ViewPropertyAnimator;", Property.class);
  }

  /** android.view.animation.Transformation. */
  static final class Transform implements Hosts.Peer {
    AffineTransform matrix = new AffineTransform();
    float alpha = 1;
    private Obj matrixPeer;
    Transform() {}
    Transform(Vm vm, Obj peer) { this.vm = vm; }
    private Vm vm;
    void init() {}
    Obj getMatrix() {
      if (matrixPeer == null) { matrixPeer = vm.construct("Landroid/graphics/Matrix;"); if (!matrix.isIdentity()) ((AffineTransform) matrixPeer.data).setTransform(matrix); }
      return matrixPeer;
    }
    float getAlpha() { return alpha; }
    void setAlpha(float v) { alpha = v; }
    void clear() { matrix = new AffineTransform(); if (matrixPeer != null) vm.call(matrixPeer, "reset", "()V"); alpha = 1; }
    void set(Transform t) { clear(); compose(t); }
    void compose(Transform t) {
      AffineTransform own = value();
      own.concatenate(t.value());
      put(own);
      alpha *= t.alpha;
    }
    void postCompose(Transform t) {
      AffineTransform own = value();
      own.preConcatenate(t.value());
      put(own);
      alpha *= t.alpha;
    }
    private AffineTransform value() { return new AffineTransform(matrixPeer == null ? matrix : (AffineTransform) matrixPeer.data); }
    private void put(AffineTransform t) { matrix = t; if (matrixPeer != null) ((AffineTransform) matrixPeer.data).setTransform(t); }
  }

  /** android.view.animation.Animation and its plain subclasses. */
  static class View implements Hosts.Attached {
    final Vm vm;
    final Obj peer;
    long startTime = -1, offset, duration;
    int repeat, mode = 1, zorder;
    boolean fillBefore = true, fillAfter, fillEnabled, started, ended, more = true, initialized, cycleFlip;
    Obj interpolator, handler;
    Object listener;
    private int repeated;
    // Values of the plain kinds: type (0 absolute, 1 of itself, 2 of its parent) and amount.
    private float[] v = {};
    private int[] types = {};
    private float[] px = {};
    View(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
    @Override public Obj peer() { return peer; }

    final String kind() {
      String t = peer.type;
      while (!t.startsWith(PKG)) t = vm.superType(t);
      return t.substring(PKG.length(), t.length() - 1);
    }
    void init() {}
    void init(float a, float b) { v = new float[]{a, b}; types = new int[4]; if (kind().equals("RotateAnimation")) v = new float[]{a, b, 0, 0}; }
    void init(float a, float b, float c, float d) {
      v = kind().equals("ScaleAnimation") ? new float[]{a, b, c, d, 0, 0} : new float[]{a, b, c, d};
      types = new int[6];
    }
    void init(float a, float b, float c, float d, float e, float f) { v = new float[]{a, b, c, d, e, f}; types = new int[6]; }
    void init(float a, float b, int tx, float x, int ty, float y) { v = new float[]{a, b, x, y}; types = new int[]{0, 0, tx, ty}; }
    void init(float a, float b, float c, float d, int tx, float x, int ty, float y) { v = new float[]{a, b, c, d, x, y}; types = new int[]{0, 0, 0, 0, tx, ty}; }
    void init(int ta, float a, int tb, float b, int tc, float c, int td, float d) { v = new float[]{a, b, c, d}; types = new int[]{ta, tb, tc, td}; }
    @Hosts.Sig("(Landroid/content/Context;") void init(Obj context, Obj set) { read(new Attrs(vm, context, set, 0, 0), context); }

    void read(Attrs a, Obj context) {
      duration = a.i(A.duration, 0);
      offset = a.i(A.startOffset, 0);
      fillEnabled = a.b(A.fillEnabled, false);
      fillBefore = a.b(A.fillBefore, true);
      fillAfter = a.b(A.fillAfter, false);
      repeat = a.i(A.repeatCount, 0);
      mode = a.i(A.repeatMode, 1);
      zorder = a.i(A.zAdjustment, 0);
      int curve = a.res(A.interpolator, 0);
      if (curve != 0) interpolator = Interpolators.load(vm, context, curve);
      int[] keys = switch (kind()) {
        case "AlphaAnimation" -> new int[]{A.fromAlpha, A.toAlpha};
        case "TranslateAnimation" -> new int[]{A.fromXDelta, A.toXDelta, A.fromYDelta, A.toYDelta};
        case "ScaleAnimation" -> new int[]{A.fromXScale, A.toXScale, A.fromYScale, A.toYScale, A.pivotX, A.pivotY};
        case "RotateAnimation" -> new int[]{A.fromDegrees, A.toDegrees, A.pivotX, A.pivotY};
        default -> new int[0];
      };
      v = new float[keys.length];
      types = new int[keys.length];
      for (int i = 0; i < keys.length; i++) {
        float normal = keys[i] == A.fromAlpha || keys[i] == A.toAlpha || keys[i] == A.fromXScale || keys[i] == A.toXScale || keys[i] == A.fromYScale || keys[i] == A.toYScale ? 1 : 0;
        Themes.Resolved r = a.get(keys[i]);
        if (r == null) v[i] = normal;
        else if (r.value().type() == 6) { v[i] = Resources.pixels(r.value().data() & ~15); types[i] = (r.value().data() & 15) == 1 ? 2 : 1; }
        else v[i] = a.f(keys[i], normal);
      }
    }

    public View clone() {
      Obj out = vm.allocate(peer.type);
      if (peer.fields != null) out.fields = new java.util.HashMap<>(peer.fields);
      View c = this instanceof Set ? new Set(vm, out) : new View(vm, out);
      out.data = c;
      c.copy(this);
      return c;
    }
    void copy(View from) {
      offset = from.offset; duration = from.duration; repeat = from.repeat; mode = from.mode; zorder = from.zorder;
      fillBefore = from.fillBefore; fillAfter = from.fillAfter; fillEnabled = from.fillEnabled;
      interpolator = from.interpolator; listener = from.listener; v = from.v; types = from.types;
    }
    void initialize(int w, int h, int pw, int ph) {
      initialized = true;
      px = new float[v.length];
      boolean translate = kind().equals("TranslateAnimation");
      for (int i = 0; i < v.length; i++) {
        boolean y = translate ? i > 1 : i == v.length - 1;
        px[i] = types.length <= i || types[i] == 0 ? v[i] : v[i] * (types[i] == 1 ? y ? h : w : y ? ph : pw);
      }
    }
    boolean isInitialized() { return initialized; }
    void applyTransformation(float t, Transform out) {
      switch (kind()) {
        case "AlphaAnimation" -> out.alpha = px[0] + t * (px[1] - px[0]);
        case "TranslateAnimation" -> out.put(AffineTransform.getTranslateInstance(px[0] + t * (px[1] - px[0]), px[2] + t * (px[3] - px[2])));
        case "ScaleAnimation" -> {
          AffineTransform m = AffineTransform.getTranslateInstance(px[4], px[5]);
          m.scale(px[0] + t * (px[1] - px[0]), px[2] + t * (px[3] - px[2]));
          m.translate(-px[4], -px[5]);
          out.put(m);
        }
        case "RotateAnimation" -> out.put(AffineTransform.getRotateInstance(Math.toRadians(px[0] + t * (px[1] - px[0])), px[2], px[3]));
        default -> {}
      }
    }

    /** One frame. True while the animation goes on. */
    final boolean step(long now, Transform out, int w, int h, int pw, int ph) {
      if (!initialized) vm.call(peer, "initialize", "(IIII)V", w, h, pw, ph);
      boolean go = transform(now, out);
      if (out.matrixPeer != null) out.matrix = (AffineTransform) out.matrixPeer.data;
      if (!go && !fillAfter && ended) out.clear(); // the view stands where it was from this frame on
      return go;
    }
    final boolean transform(long now, Transform out) {
      if (!Kit.code(peer.type)) return getTransformation(now, out);
      Obj t = vm.allocate(TRANSFORM);
      out.vm = vm;
      t.data = out;
      return (int) vm.call(peer, "getTransformation", "(J" + TRANSFORM + ")Z", now, t) != 0;
    }
    boolean getTransformation(long now, Transform out, float scale) { return getTransformation(now, out); }
    boolean getTransformation(long now, Transform out) {
      if (startTime == -1) startTime = now;
      float t = duration != 0 ? (float) (now - startTime - offset) / duration : now < startTime ? 0 : 1;
      boolean expired = t >= 1 || startTime == Long.MIN_VALUE;
      more = !expired;
      if (!fillEnabled) t = Math.max(Math.min(t, 1), 0);
      if ((t >= 0 || fillBefore) && (t <= 1 || fillAfter)) {
        if (!started) { started = true; event("Start"); }
        if (fillEnabled) t = Math.max(Math.min(t, 1), 0);
        if (cycleFlip) t = 1 - t;
        apply(Interpolators.at(vm, curve(), t), out);
      }
      if (expired) {
        if (repeat == repeated || startTime == Long.MIN_VALUE) {
          if (!ended) { ended = true; event("End"); }
        } else {
          if (repeat > 0) repeated++;
          if (mode == 2) cycleFlip = !cycleFlip;
          startTime = -1;
          more = true;
          event("Repeat");
        }
      }
      if (!more && last) { last = false; return true; } // the end is on the screen for a frame
      return more;
    }
    private boolean last = true;
    private Obj plain;
    private Obj curve() {
      if (interpolator != null) return interpolator;
      return plain == null ? plain = Interpolators.make(vm, "AccelerateDecelerate") : plain;
    }
    private void apply(float t, Transform out) {
      if (!Kit.code(peer.type)) { applyTransformation(t, out); return; }
      Obj p = vm.allocate(TRANSFORM);
      out.vm = vm;
      p.data = out;
      vm.call(peer, "applyTransformation", "(F" + TRANSFORM + ")V", Float.floatToRawIntBits(t), p);
    }
    private void event(String name) { if (listener != null) vm.call(listener, "onAnimation" + name, "(" + ANIMATION + ")V", peer); }

    void reset() { last = true; initialized = false; cycleFlip = false; repeated = 0; more = true; started = ended = false; }
    void cancel() {
      if (started && !ended) { ended = true; event("End"); }
      startTime = Long.MIN_VALUE;
      more = last = false;
    }
    void detach() { if (started && !ended) { ended = true; event("End"); } }
    void start() { setStartTime(-1); }
    void startNow() { setStartTime(vm.framework.now()); }
    void setStartTime(long at) { startTime = at; started = ended = false; cycleFlip = false; repeated = 0; more = true; }
    long getStartTime() { return startTime; }
    void setAnimationListener(Object l) { listener = l; }
    void setListenerHandler(Obj h) { handler = h; }
    void setDuration(long ms) { if (ms < 0) throw new Vm.Thrown(new IllegalArgumentException("Animation duration cannot be negative")); duration = ms; }
    long getDuration() { return duration; }
    void setStartOffset(long ms) { offset = ms; }
    long getStartOffset() { return offset; }
    void setInterpolator(Obj v) { interpolator = v; }
    void setInterpolator(Obj context, int id) { interpolator = Interpolators.load(vm, context, id); }
    Obj getInterpolator() { return curve(); }
    void ensureInterpolator() {}
    void setRepeatCount(int v) { repeat = v < 0 ? -1 : v; }
    int getRepeatCount() { return repeat; }
    void setRepeatMode(int v) { mode = v; }
    int getRepeatMode() { return mode; }
    void setFillAfter(boolean v) { fillAfter = v; }
    boolean getFillAfter() { return fillAfter; }
    void setFillBefore(boolean v) { fillBefore = v; }
    boolean getFillBefore() { return fillBefore; }
    void setFillEnabled(boolean v) { fillEnabled = v; }
    boolean isFillEnabled() { return fillEnabled; }
    void setZAdjustment(int v) { zorder = v; }
    int getZAdjustment() { return zorder; }
    void setDetachWallpaper(boolean v) {}
    void setBackgroundColor(int v) {}
    void restrictDuration(long ms) { if (offset > ms) { offset = ms; duration = 0; repeat = 0; } else duration = Math.min(duration, ms - offset); }
    void scaleCurrentDuration(float s) { duration = (long) (duration * s); offset = (long) (offset * s); }
    boolean hasStarted() { return started; }
    boolean hasEnded() { return ended; }
    boolean willChangeTransformationMatrix() { return !kind().equals("AlphaAnimation"); }
    boolean willChangeBounds() { return !kind().equals("AlphaAnimation"); }
    long computeDurationHint() { return (offset + duration) * (repeat + 1L); }
    float resolveSize(int type, float value, int size, int parent) { return type == 1 ? size * value : type == 2 ? parent * value : value; }
  }

  static final class Set extends View {
    private final List<View> all = new ArrayList<>();
    private boolean share = true;
    Set(Vm vm, Obj peer) { super(vm, peer); }
    @Hosts.Sig("(Z)V") void init(boolean shareInterpolator) { share = shareInterpolator; }
    @Override void read(Attrs a, Obj context) { super.read(a, context); share = a.b(A.shareInterpolator, true); }
    @Override void copy(View from) {
      super.copy(from);
      share = ((Set) from).share;
      for (View v : ((Set) from).all) all.add((View) ((Obj) vm.call(v.peer, "clone", "()" + ANIMATION)).data);
    }
    void addAnimation(Obj a) { all.add((View) a.data); }
    Object getAnimations() { return new ArrayList<Object>(all.stream().map(v -> v.peer).toList()); }
    @Override void initialize(int w, int h, int pw, int ph) {
      initialized = true;
      for (View v : all) {
        if (duration > 0) v.duration = duration;
        if (fillAfter) v.fillAfter = true;
        if (repeat != 0) { v.repeat = repeat; v.mode = mode; }
        if (share && interpolator != null) v.interpolator = interpolator;
        if (offset != 0) v.offset += offset;
        vm.call(v.peer, "initialize", "(IIII)V", w, h, pw, ph);
      }
      offset = 0;
    }
    @Override void setStartTime(long at) { super.setStartTime(at); for (View v : all) v.setStartTime(at); }
    @Override void reset() { super.reset(); for (View v : all) v.reset(); }
    @Override void restrictDuration(long ms) { super.restrictDuration(ms); for (View v : all) v.restrictDuration(ms); }
    @Override long getDuration() { long most = duration; if (duration == 0) for (View v : all) most = Math.max(most, v.getDuration()); return most; }
    @Override long computeDurationHint() { long most = 0; for (View v : all) most = Math.max(most, v.computeDurationHint()); return most; }
    @Override boolean getTransformation(long now, Transform out) {
      if (startTime == -1) startTime = now;
      out.clear();
      boolean go = false, end = true, begun = false;
      for (int i = all.size() - 1; i >= 0; i--) {
        View v = all.get(i);
        Transform t = new Transform();
        go |= v.transform(now, t);
        out.compose(t);
        begun |= v.started;
        end &= v.ended;
      }
      if (begun && !started) { started = true; if (listener != null) vm.call(listener, "onAnimationStart", "(" + ANIMATION + ")V", peer); }
      if (end && !ended) { ended = true; if (listener != null) vm.call(listener, "onAnimationEnd", "(" + ANIMATION + ")V", peer); }
      more = go;
      return go;
    }
  }

  /** An animation resource. */
  static Obj load(Vm vm, Object context, int id) { return read(vm, (Obj) context, Layouts.read(vm, id)); }

  private static Obj read(Vm vm, Obj context, Layouts.Tag tag) {
    String type = switch (tag.name()) {
      case "set" -> "AnimationSet"; case "alpha" -> "AlphaAnimation"; case "scale" -> "ScaleAnimation"; case "rotate" -> "RotateAnimation";
      case "translate" -> "TranslateAnimation";
      // These cut or stretch the edges of a window that opens or closes. A view that runs one keeps its look on a phone too.
      case "cliprect", "extend" -> "Animation";
      default -> throw new Vm.Thrown(new RuntimeException("Unknown animation name: " + tag.name()));
    };
    Obj peer = vm.allocate(PKG + type + ";");
    View v = type.equals("AnimationSet") ? new Set(vm, peer) : new View(vm, peer);
    peer.data = v;
    v.read(Attrs.tag(vm, context, tag), context);
    for (Layouts.Tag child : tag.children()) ((Set) v).addAnimation(read(vm, context, child));
    return peer;
  }

  static final class Utils implements Hosts.Peer {
    static long currentAnimationTimeMillis(Vm vm) { return vm.framework.now(); }
    static Obj loadAnimation(Vm vm, Obj context, int id) { return load(vm, context, id); }
    static Obj loadInterpolator(Vm vm, Obj context, int id) { return Interpolators.load(vm, context, id); }
    static Obj loadLayoutAnimation(Vm vm, Obj context, int id) { return LayoutTransitions.controller(vm, context, id); }
    static Obj makeInAnimation(Vm vm, Obj context, boolean fromLeft) { return slide(vm, context, fromLeft ? -.5f : .5f, 0, 0, 1, "Decelerate"); }
    static Obj makeOutAnimation(Vm vm, Obj context, boolean toRight) { return slide(vm, context, 0, toRight ? .5f : -.5f, 1, 0, "Accelerate"); }
    static Obj makeInChildBottomAnimation(Vm vm, Obj context) {
      Obj set = slide(vm, context, 0, 0, 0, 1, "Accelerate");
      ((View) ((Set) set.data).all.get(0)).init(1, 0, 1, 0, 1, 1, 1, 0);
      return set;
    }
    private static Obj slide(Vm vm, Obj context, float from, float to, float alphaFrom, float alphaTo, String curve) {
      Obj set = vm.allocate(PKG + "AnimationSet;"), move = vm.allocate(PKG + "TranslateAnimation;"), fade = vm.allocate(PKG + "AlphaAnimation;");
      Set s = new Set(vm, set);
      set.data = s;
      View m = new View(vm, move), f = new View(vm, fade);
      move.data = m;
      fade.data = f;
      m.init(1, from, 1, to, 1, 0, 1, 0);
      f.init(alphaFrom, alphaTo);
      s.addAnimation(move);
      s.addAnimation(fade);
      s.duration = 300;
      s.interpolator = Interpolators.make(vm, curve);
      s.startTime = vm.framework.now();
      return set;
    }
  }

  /** android.view.ViewPropertyAnimator. Values go straight to the view, as on Android. */
  static final class Property implements Hosts.Attached {
    private static final int TX = 0, TY = 1, TZ = 2, SX = 3, SY = 4, R = 5, RX = 6, RY = 7, X = 8, Y = 9, Z = 10, ALPHA = 11;
    private record Change(int key, float from, float by) {}
    private final class Run { final List<Change> changes = new ArrayList<>(); Animators.Value value; Object after; }
    private final Vm vm;
    private final Obj peer;
    private Widget view;
    private final List<Change> pending = new ArrayList<>();
    private final List<Run> runs = new ArrayList<>();
    private long duration = -1, delay;
    private Obj interpolator;
    private Object listener, update, before, after;
    private boolean interpolatorSet;
    private int posted;
    Property(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
    @Override public Obj peer() { return peer; }
    static Obj make(Vm vm, Widget w) {
      Obj peer = vm.allocate("Landroid/view/ViewPropertyAnimator;");
      Property p = new Property(vm, peer);
      peer.data = p;
      p.view = w;
      return peer;
    }

    private float get(int key) {
      return switch (key) {
        case TX -> view.getTranslationX(); case TY -> view.getTranslationY(); case TZ -> view.getTranslationZ();
        case SX -> view.getScaleX(); case SY -> view.getScaleY(); case R -> view.getRotation(); case RX -> view.getRotationX(); case RY -> view.getRotationY();
        case X -> view.getX(); case Y -> view.getY(); case Z -> view.getZ(); default -> view.getAlpha();
      };
    }
    private void put(int key, float v) {
      switch (key) {
        case TX -> view.setTranslationX(v); case TY -> view.setTranslationY(v); case TZ -> view.setTranslationZ(v);
        case SX -> view.setScaleX(v); case SY -> view.setScaleY(v); case R -> view.setRotation(v); case RX -> view.setRotationX(v); case RY -> view.setRotationY(v);
        case X -> view.setX(v); case Y -> view.setY(v); case Z -> view.setZ(v); default -> view.setAlpha(v);
      }
    }
    private Property to(int key, float v) { float from = get(key); return change(key, from, v - from); }
    private Property by(int key, float v) { return change(key, get(key), v); }
    private Property change(int key, float from, float by) {
      // A new animation of a property takes it from any that is running.
      for (Run r : List.copyOf(runs)) if (r.changes.removeIf(c -> c.key == key) && r.changes.isEmpty()) vm.call(r.value.peer, "cancel", "()V");
      pending.removeIf(c -> c.key == key);
      pending.add(new Change(key, from, by));
      int mine = ++posted;
      vm.framework.loopers.postMain(() -> { if (mine == posted) begin(); });
      return this;
    }
    private void begin() {
      posted++;
      if (pending.isEmpty()) return;
      Run run = new Run();
      run.changes.addAll(pending);
      run.after = after;
      pending.clear();
      Object first = before;
      before = after = null;
      Animators.Value value = Animators.Value.over(vm, 1);
      run.value = value;
      runs.add(run);
      if (duration >= 0) value.setDuration(duration);
      value.setStartDelay(delay);
      if (interpolatorSet) value.setInterpolator(interpolator);
      value.setFloatValues(new float[]{0, 1});
      value.updated = () -> {
        for (Change c : List.copyOf(run.changes)) put(c.key, c.from + value.fraction * c.by);
        if (update != null) vm.call(update, "onAnimationUpdate", "(Landroid/animation/ValueAnimator;)V", value.peer);
      };
      boolean[] cancelled = {false};
      value.listeners.add(Guest.callback("Landroid/animation/Animator$AnimatorListener;", (name, a) -> {
        if (name.equals("onAnimationStart") && first != null) vm.call(first, "run", "()V");
        if (name.equals("onAnimationCancel")) cancelled[0] = true;
        if (listener != null) vm.call(listener, name, "(Landroid/animation/Animator;)V", a[0]);
        if (name.equals("onAnimationEnd")) {
          runs.remove(run);
          if (!cancelled[0] && run.after != null) vm.call(run.after, "run", "()V");
        }
        return null;
      }));
      value.start();
    }
    Property setDuration(long ms) { if (ms < 0) throw new Vm.Thrown(new IllegalArgumentException("Animators cannot have negative duration: " + ms)); duration = ms; return this; }
    long getDuration() { return duration >= 0 ? duration : 300; }
    Property setStartDelay(long ms) { if (ms < 0) throw new Vm.Thrown(new IllegalArgumentException("Animators cannot have negative start delay: " + ms)); delay = ms; return this; }
    long getStartDelay() { return delay; }
    Property setInterpolator(Obj v) { interpolator = v; interpolatorSet = true; return this; }
    Obj getInterpolator() { return interpolator; }
    Property setListener(Object l) { listener = l; return this; }
    Property setUpdateListener(Object l) { update = l; return this; }
    void start() { begin(); }
    void cancel() {
      posted++;
      pending.clear();
      before = after = null;
      for (Run r : List.copyOf(runs)) vm.call(r.value.peer, "cancel", "()V");
    }
    Property withLayer() { return this; }
    Property withStartAction(Object r) { before = r; return this; }
    Property withEndAction(Object r) { after = r; return this; }
    Property x(float v) { return to(X, v); }
    Property xBy(float v) { return by(X, v); }
    Property y(float v) { return to(Y, v); }
    Property yBy(float v) { return by(Y, v); }
    Property z(float v) { return to(Z, v); }
    Property zBy(float v) { return by(Z, v); }
    Property rotation(float v) { return to(R, v); }
    Property rotationBy(float v) { return by(R, v); }
    Property rotationX(float v) { return to(RX, v); }
    Property rotationXBy(float v) { return by(RX, v); }
    Property rotationY(float v) { return to(RY, v); }
    Property rotationYBy(float v) { return by(RY, v); }
    Property translationX(float v) { return to(TX, v); }
    Property translationXBy(float v) { return by(TX, v); }
    Property translationY(float v) { return to(TY, v); }
    Property translationYBy(float v) { return by(TY, v); }
    Property translationZ(float v) { return to(TZ, v); }
    Property translationZBy(float v) { return by(TZ, v); }
    Property scaleX(float v) { return to(SX, v); }
    Property scaleXBy(float v) { return by(SX, v); }
    Property scaleY(float v) { return to(SY, v); }
    Property scaleYBy(float v) { return by(SY, v); }
    Property alpha(float v) { return to(ALPHA, v); }
    Property alphaBy(float v) { return by(ALPHA, v); }
  }
}
