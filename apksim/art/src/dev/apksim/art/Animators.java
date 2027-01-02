package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.awt.geom.Path2D;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/** android.animation: value and property animators, sets, evaluators and state lists, stepped once per frame. */
final class Animators {
  private static final String PKG = "Landroid/animation/", ANIMATOR = PKG + "Animator;", VALUE = PKG + "ValueAnimator;", SET = PKG + "AnimatorSet;",
      OBJECT = PKG + "ObjectAnimator;", HOLDER = PKG + "PropertyValuesHolder;", KEYFRAME = PKG + "Keyframe;", STATES = PKG + "StateListAnimator;";
  private static final int FRAME = 8;
  private final Vm vm;
  private final List<Value> running = new ArrayList<>();
  private final List<Widget> moving = new ArrayList<>();
  private long nextFrameNs = Long.MIN_VALUE;

  Animators(Vm vm) { this.vm = vm; }

  static void hosts() {
    Hosts.host(ANIMATOR, Base.class);
    Hosts.host(VALUE, Value.class);
    Hosts.host(OBJECT, Prop.class);
    Hosts.host(PKG + "TimeAnimator;", Time.class);
    Hosts.host(SET, Set.class);
    Hosts.host(PKG + "AnimatorSet$Builder;", Builder.class);
    Hosts.host(PKG + "AnimatorListenerAdapter;", Adapter.class);
    Hosts.host(PKG + "AnimatorInflater;", Loader.class);
    Hosts.host(HOLDER, Holder.class);
    Hosts.host(KEYFRAME, Frame.class);
    Hosts.host(STATES, States.class);
    for (String kind : Evaluator.KINDS) Hosts.host(PKG + kind + "Evaluator;", Evaluator.class);
    Hosts.host("Landroid/util/Property;", Property.class);
    Hosts.host("Landroid/util/FloatProperty;", Property.class);
    Hosts.host("Landroid/util/IntProperty;", Property.class);
    Interpolators.hosts();
  }

  // ---- frames ----

  void rateChanged() { nextFrameNs = Long.MIN_VALUE; }
  long delayNanos(long nowNs) {
    if (running.isEmpty() && moving.isEmpty()) return Long.MAX_VALUE;
    return nextFrameNs <= nowNs ? 0 : nextFrameNs - nowNs;
  }

  long delay(long now) {
    long ns = delayNanos(now * 1_000_000L);
    return ns == Long.MAX_VALUE ? Long.MAX_VALUE : (ns + 999_999L) / 1_000_000L;
  }

  /** Step everything that is due. True when an animation ran. */
  boolean animateNanos(long nowNs) {
    if (delayNanos(nowNs) > 0) return false;
    long frameNs = vm.framework.frameNanos();
    if (nextFrameNs == Long.MIN_VALUE || nowNs - nextFrameNs >= frameNs) nextFrameNs = nowNs + frameNs;
    else nextFrameNs += frameNs;
    long now = nowNs / 1_000_000L;
    for (Value v : running.toArray(Value[]::new)) if (running.contains(v)) v.frame(now);
    for (Widget w : List.copyOf(moving)) {
      if (w.animation == null || w.animation.ended || w.attachedWin() == null) moving.remove(w);
      if (w.animation != null) { w.invalidate(); if (w.parent instanceof Widget p) p.invalidate(); } // once more after its end, which takes it off the view
    }
    return true;
  }
  boolean animate(long now) { return animateNanos(now * 1_000_000L); }
  void run(Widget w) { if (!moving.contains(w)) moving.add(w); wake(); }
  private void wake() { vm.framework.invalidate(); vm.wakeMain(); }

  private final Map<String, Obj> properties = new java.util.concurrent.ConcurrentHashMap<>();
  /** View.ALPHA and the like, one object each. */
  Obj property(String constant) { return properties.computeIfAbsent(constant, key -> Property.view(vm, key)); }

  // ---- state lists ----

  Obj stateList(int id, Object context) { return Loader.loadStateListAnimator(vm, (Obj) context, id); }
  void target(Obj list, Widget w) { ((States) list.data).target(w); }
  void select(Obj list, int[] state) { ((States) list.data).setState(state); }
  void jump(Obj list) { ((States) list.data).jumpToCurrentState(); }

  // ---- android.animation.Animator ----

  static class Base implements Hosts.Attached {
    final Vm vm;
    final Obj peer;
    List<Object> listeners = new ArrayList<>(), pausers = new ArrayList<>();
    boolean paused;
    Base(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
    @Override public Obj peer() { return peer; }

    final void tell(List<Object> to, String event) {
      for (Object l : to.toArray()) vm.call(l, "onAnimation" + event, "(" + ANIMATOR + ")V", peer);
    }
    final void tell(String event, boolean reverse) {
      for (Object l : listeners.toArray()) {
        if (vm.hasMethod(l, "onAnimation" + event, "(" + ANIMATOR + "Z)V")) vm.call(l, "onAnimation" + event, "(" + ANIMATOR + "Z)V", peer, reverse ? 1 : 0);
        else vm.call(l, "onAnimation" + event, "(" + ANIMATOR + ")V", peer);
      }
    }
    void init() {}
    void start() {}
    void cancel() {}
    void end() {}
    void pause() {
      if (((int) vm.call(peer, "isStarted", "()Z")) != 0 && !paused) { paused = true; tell(pausers, "Pause"); }
    }
    void resume() { if (paused) { paused = false; tell(pausers, "Resume"); } }
    boolean isPaused() { return paused; }
    long getStartDelay() { throw new UnsupportedOperationException(peer.type + ".getStartDelay()J"); }
    boolean isStarted() { return (int) vm.call(peer, "isRunning", "()Z") != 0; }
    boolean isRunning() { throw new UnsupportedOperationException(peer.type + ".isRunning()Z"); }
    long getDuration() { throw new UnsupportedOperationException(peer.type + ".getDuration()J"); }
    long getTotalDuration() {
      long d = (long) vm.call(peer, "getDuration", "()J");
      return d == -1 ? -1 : d + (long) vm.call(peer, "getStartDelay", "()J");
    }
    Obj getInterpolator() { return null; }
    void addListener(Object l) { listeners.add(l); }
    void removeListener(Object l) { listeners.removeIf(x -> x == l); }
    void removeAllListeners() { listeners.clear(); pausers.clear(); }
    Object getListeners() { return listeners.isEmpty() ? null : new ArrayList<>(listeners); }
    void addPauseListener(Object l) { pausers.add(l); }
    void removePauseListener(Object l) { pausers.removeIf(x -> x == l); }
    void setTarget(Object t) {}
    void setupStartValues() {}
    void setupEndValues() {}
    boolean canReverse() { return false; }
    void copy(Base from) { listeners = new ArrayList<>(from.listeners); pausers = new ArrayList<>(from.pausers); }
    public Base clone() {
      Obj out = vm.allocate(peer.type);
      if (peer.fields != null) out.fields = new HashMap<>(peer.fields);
      Base b = this instanceof Prop ? new Prop(vm, out) : this instanceof Time ? new Time(vm, out) : this instanceof Value ? new Value(vm, out)
          : this instanceof Set ? new Set(vm, out) : new Base(vm, out);
      out.data = b;
      b.copy(this);
      return b;
    }
  }

  /** Animators of any class are driven through their guest methods. */
  private static void call(Vm vm, Obj animator, String method) { vm.call(animator, method, "()V"); }

  // ---- android.animation.ValueAnimator ----

  static class Value extends Base {
    List<Holder> values = new ArrayList<>();
    final List<Object> updates = new ArrayList<>();
    long duration = 300, delay, startTime = -1, pausedAt = -1;
    int repeat, mode = 1;
    Obj interpolator;
    boolean linear, on, started, reversing, ready, told, ending;
    float fraction, overall, seek = -1;
    private Obj curve;
    /** For the engine's own animations. */
    Runnable begun, updated, ended;
    Value(Vm vm, Obj peer) { super(vm, peer); }

    static Obj make(Vm vm, String type) {
      Obj peer = vm.allocate(type);
      peer.data = type.equals(OBJECT) ? new Prop(vm, peer) : type.equals(PKG + "TimeAnimator;") ? new Time(vm, peer) : new Value(vm, peer);
      return peer;
    }
    static Value over(Vm vm, float... values) {
      Value v = (Value) make(vm, VALUE).data;
      v.setFloatValues(values);
      return v;
    }
    static Obj ofFloat(Vm vm, Hosts.Owner owner, float[] v) { Obj o = make(vm, VALUE); ((Value) o.data).setFloatValues(v); return o; }
    static Obj ofInt(Vm vm, int[] v) { Obj o = make(vm, VALUE); ((Value) o.data).setIntValues(v); return o; }
    static Obj ofArgb(Vm vm, int[] v) { Obj o = make(vm, VALUE); ((Value) o.data).setIntValues(v); ((Value) o.data).setEvaluator(Evaluator.make(vm, "Argb")); return o; }
    static Obj ofObject(Vm vm, Obj evaluator, Object[] v) {
      Obj o = make(vm, VALUE);
      ((Value) o.data).setObjectValues(v);
      ((Value) o.data).setEvaluator(evaluator);
      return o;
    }
    static Obj ofPropertyValuesHolder(Vm vm, Object[] holders) { Obj o = make(vm, VALUE); ((Value) o.data).setValues(holders); return o; }
    static float getDurationScale(Vm vm) { return vm.framework.animScale; }
    static boolean areAnimatorsEnabled(Vm vm) { return getDurationScale(vm) > 0; }
    static boolean registerDurationScaleChangeListener(Object l) { return true; } // live listener callbacks are not implemented
    static boolean unregisterDurationScaleChangeListener(Object l) { return true; }
    static long getFrameDelay() { return FRAME; }
    static void setFrameDelay(long ms) {} // frames follow the display, as on a phone

    private Holder first(char kind) {
      if (values.isEmpty()) { Holder h = Holder.make(vm); h.name = ""; h.kind = kind; values.add(h); }
      return values.get(0);
    }
    void setFloatValues(float[] v) { if (v.length > 0) { first('F').setFloatValues(v); ready = false; } }
    void setIntValues(int[] v) { if (v.length > 0) { first('I').setIntValues(v); ready = false; } }
    void setObjectValues(Object[] v) { if (v.length > 0) { first('L').setObjectValues(v); ready = false; } }
    void setValues(Object[] holders) {
      values = new ArrayList<>();
      for (Object h : holders) values.add((Holder) ((Obj) h).data);
      ready = false;
    }
    Object getValues() { return values.isEmpty() ? null : Guest.array(vm, HOLDER, values.stream().map(h -> h.peer).toArray()); }
    void setEvaluator(Obj e) { if (e != null && !values.isEmpty()) values.get(0).evaluator = e; }
    Obj setDuration(long ms) {
      if (ms < 0) throw new Vm.Thrown(new IllegalArgumentException("Animators cannot have negative duration: " + ms));
      duration = ms;
      return peer;
    }
    @Override long getDuration() { return duration; }
    @Override long getTotalDuration() { return repeat < 0 ? -1 : delay + duration * (repeat + 1L); }
    @Override long getStartDelay() { return delay; }
    void setStartDelay(long ms) { delay = Math.max(0, ms); }
    int getRepeatCount() { return repeat; }
    void setRepeatCount(int v) { repeat = v; }
    int getRepeatMode() { return mode; }
    void setRepeatMode(int v) { mode = v; }
    void setInterpolator(Obj v) { interpolator = v; linear = v == null; }
    @Override Obj getInterpolator() {
      if (interpolator != null) return interpolator;
      if (curve == null || linear != curve.type.contains("/Linear")) curve = Interpolators.make(vm, linear ? "Linear" : "AccelerateDecelerate");
      return curve;
    }
    void addUpdateListener(Object l) { updates.add(l); }
    void removeUpdateListener(Object l) { updates.removeIf(x -> x == l); }
    void removeAllUpdateListeners() { updates.clear(); }
    float getAnimatedFraction() { return fraction; }
    Object getAnimatedValue() { return values.isEmpty() ? null : values.get(0).boxed(); }
    Object getAnimatedValue(String name) { for (Holder h : values) if (name.equals(h.getPropertyName())) return h.boxed(); return null; }

    void prepare() { ready = true; }
    private boolean backward(int iteration, boolean reverse) {
      if (iteration > 0 && mode == 2 && (iteration < repeat + 1 || repeat < 0)) return reverse ? iteration % 2 == 0 : iteration % 2 != 0;
      return reverse;
    }
    private float current(float all, boolean reverse) {
      all = clamp(all);
      int iteration = (int) all;
      if (iteration == all && all > 0) iteration--;
      float at = all - iteration;
      return backward(iteration, reverse) ? 1 - at : at;
    }
    private float clamp(float f) { return f < 0 ? 0 : repeat < 0 ? f : Math.min(f, repeat + 1); }

    void apply(float t) {
      fraction = Interpolators.at(vm, getInterpolator(), t);
      for (Holder h : values) h.compute(fraction);
      for (Object l : updates.toArray()) vm.call(l, "onAnimationUpdate", "(" + VALUE + ")V", peer);
      if (updated != null) updated.run();
    }
    private void announce() { if (!told) tell("Start", reversing); told = true; }
    private void begin() {
      ending = false;
      if (!ready) prepare();
      on = true;
      overall = Math.max(seek, 0);
      announce();
    }
    @Override void start() { play(false); }
    void play(boolean backwards) {
      if (begun != null) begun.run();
      boolean worker = !vm.threads.isMain();
      if (worker && vm.framework.loopers.looper() == null) {
        Obj error = vm.allocate("Landroid/util/AndroidRuntimeException;");
        error.data = new RuntimeException("Animators may only be run on Looper threads");
        throw new Vm.Thrown(error);
      }
      reversing = backwards;
      if (backwards && seek != -1 && seek != 0) seek = repeat < 0 ? 1 - (seek - (int) seek) : 1 + repeat - seek;
      started = true;
      paused = false;
      on = false;
      told = false;
      startTime = -1;
      Animators all = vm.framework.animators;
      if (worker) turn();
      else if (!all.running.contains(this)) all.running.add(this);
      if (!worker && all.running.size() == 1) {
        long nowNs = vm.framework.nowNanos(), frameNs = vm.framework.frameNanos();
        all.nextFrameNs = Math.min(Math.max(all.nextFrameNs, nowNs), nowNs + frameNs);
      }
      if (delay == 0 || seek >= 0 || reversing) {
        begin();
        if (seek == -1) setCurrentPlayTime(0); else setCurrentFraction(seek);
      }
      all.wake();
    }
    private int turns;
    /** Frames of an animator that another looper's thread started, on that thread. */
    private void turn() {
      int mine = ++turns;
      vm.framework.loopers.postHereAtNanos(() -> {
        if (mine != turns) return;
        frame(vm.framework.now());
        vm.framework.invalidate();
        if (mine == turns) turn();
      }, vm.framework.nowNanos() + vm.framework.frameNanos());
    }
    // The public duration and play time are in animation time. The frame clock is in wall time.
    private long scaledDuration() { return (long) (duration * (double) getDurationScale(vm)); }
    void setCurrentPlayTime(long ms) { setCurrentFraction(duration > 0 ? (float) ms / duration : 1); }
    void setCurrentFraction(float f) {
      if (!ready) prepare();
      f = clamp(f);
      if (startTime >= 0 && started) startTime = vm.framework.now() - (long) (scaledDuration() * f); else seek = f;
      overall = f;
      apply(current(f, reversing));
    }
    long getCurrentPlayTime() {
      if (seek >= 0) return (long) (duration * seek);
      float scale = getDurationScale(vm);
      return !started || startTime < 0 ? 0 : (long) ((vm.framework.now() - startTime) / (scale > 0 ? scale : 1));
    }
    void frame(long now) {
      if (startTime < 0) startTime = reversing ? now : now + (long) (delay * (double) getDurationScale(vm));
      if (paused) { if (pausedAt < 0) pausedAt = now; return; }
      if (pausedAt >= 0) { startTime += now - pausedAt; pausedAt = -1; }
      if (!on) {
        if (startTime > now) return;
        begin();
      }
      if (seek >= 0) { startTime = now - (long) (scaledDuration() * seek); seek = -1; }
      if (step(Math.max(now, startTime))) finish();
    }
    boolean step(long now) {
      boolean done = false;
      long scaled = scaledDuration();
      float all = scaled > 0 ? (float) (now - startTime) / scaled : 1, last = overall;
      boolean turned = (int) all > (int) last, over = repeat >= 0 && all >= repeat + 1;
      if (scaled == 0) done = true;
      else if (turned && !over) tell(listeners, "Repeat");
      else if (over) done = true;
      overall = clamp(all);
      apply(current(overall, reversing));
      return done;
    }
    @Override void cancel() {
      if (ending) return;
      if (started || on) {
        if (!on) announce();
        tell(listeners, "Cancel");
        finish();
      }
    }
    @Override void end() {
      if (!on) { begin(); started = true; } else if (!ready) prepare();
      apply(backward(repeat, reversing) ? 0 : 1);
      finish();
    }
    void finish() {
      if (ending) return;
      ending = true;
      vm.framework.animators.running.remove(this);
      turns++;
      boolean notify = started || on;
      if (notify && !on) announce();
      on = started = told = paused = false;
      startTime = pausedAt = -1;
      seek = -1;
      boolean was = reversing;
      reversing = false;
      if (notify) { tell("End", was); if (ended != null) ended.run(); }
      ending = false;
    }
    void reverse() {
      if (startTime >= 0 && started) {
        long now = vm.framework.now(), played = now - startTime;
        startTime = now - (scaledDuration() - played);
        reversing = !reversing;
      } else if (started) { reversing = !reversing; end(); }
      else play(true);
    }
    @Override boolean canReverse() { return true; }
    @Override boolean isRunning() { return on; }
    @Override boolean isStarted() { return started; }
    @Override void copy(Base from) {
      super.copy(from);
      Value v = (Value) from;
      values = new ArrayList<>();
      for (Holder h : v.values) values.add(h.clone());
      updates.addAll(v.updates);
      duration = v.duration;
      delay = v.delay;
      repeat = v.repeat;
      mode = v.mode;
      interpolator = v.interpolator;
      linear = v.linear;
    }
  }

  static final class Time extends Value {
    private Object listener;
    private long last = -1;
    Time(Vm vm, Obj peer) { super(vm, peer); }
    void setTimeListener(Object l) { listener = l; }
    @Override void start() { last = -1; super.start(); }
    @Override boolean step(long now) {
      if (listener != null) vm.call(listener, "onTimeUpdate", "(" + PKG + "TimeAnimator;JJ)V", peer, now - startTime, last < 0 ? 0L : now - last);
      last = now;
      return false;
    }
    @Override void apply(float t) {}
  }

  // ---- android.animation.ObjectAnimator ----

  static final class Prop extends Value {
    Object target;
    Prop(Vm vm, Obj peer) { super(vm, peer); }

    private static Obj make(Vm vm, Object target, Object property, char kind) {
      Obj peer = Value.make(vm, OBJECT);
      Prop p = (Prop) peer.data;
      p.target = target;
      Holder h = Holder.make(vm);
      h.kind = kind;
      if (property instanceof String s) h.name = s; else h.property = (Obj) property;
      p.values.add(h);
      return peer;
    }
    static Obj ofFloat(Vm vm, Object target, Object property, float[] v) { Obj o = make(vm, target, property, 'F'); ((Prop) o.data).values.get(0).setFloatValues(v); return o; }
    static Obj ofInt(Vm vm, Object target, Object property, int[] v) { Obj o = make(vm, target, property, 'I'); ((Prop) o.data).values.get(0).setIntValues(v); return o; }
    static Obj ofArgb(Vm vm, Object target, Object property, int[] v) { Obj o = ofInt(vm, target, property, v); ((Prop) o.data).setEvaluator(Evaluator.make(vm, "Argb")); return o; }
    static Obj ofObject(Vm vm, Object target, Object property, Obj evaluator, Object[] v) {
      Obj o = make(vm, target, property, 'L');
      ((Prop) o.data).values.get(0).setObjectValues(v);
      ((Prop) o.data).setEvaluator(evaluator);
      return o;
    }
    @Hosts.Sig("(Ljava/lang/Object;Landroid/util/Property;Landroid/animation/TypeConverter;Landroid/animation/TypeEvaluator;[Ljava/lang/Object;)")
    static Obj ofObject(Vm vm, Object target, Object property, Object converter, Object evaluator, Object[] v) {
      Obj o = ofObject(vm, target, property, (Obj) evaluator, v);
      ((Prop) o.data).values.get(0).converter = (Obj) converter;
      return o;
    }
    static Obj ofObject(Vm vm, Object target, Object property, Obj converter, Obj path) {
      Obj o = make(vm, target, property, 'P');
      Holder h = ((Prop) o.data).values.get(0);
      h.path(path);
      h.converter = converter;
      return o;
    }
    static Obj ofFloat(Vm vm, Object target, Object x, Object y, Obj path) { return pair(vm, target, x, y, path, 'F'); }
    static Obj ofInt(Vm vm, Object target, Object x, Object y, Obj path) { return pair(vm, target, x, y, path, 'I'); }
    private static Obj pair(Vm vm, Object target, Object x, Object y, Obj path, char kind) {
      Obj o = make(vm, target, x, kind);
      Prop p = (Prop) o.data;
      p.values.add(((Prop) make(vm, target, y, kind).data).values.get(0));
      for (int i = 0; i < 2; i++) { p.values.get(i).path(path); p.values.get(i).axis = i; }
      return o;
    }
    static Obj ofPropertyValuesHolder(Vm vm, Object target, Object[] holders) {
      Obj o = Value.make(vm, OBJECT);
      ((Prop) o.data).target = target;
      ((Prop) o.data).setValues(holders);
      return o;
    }
    void init(Object target, String name) { this.target = target; setPropertyName(name); }
    void init(Object target, Obj property) { this.target = target; setProperty(property); }
    private String lone; // a property named before any value
    private Holder one() { if (values.isEmpty()) values.add(Holder.make(vm)); return values.get(0); }
    void setPropertyName(String name) { one().name = name; one().property = null; ready = false; }
    String getPropertyName() {
      StringBuilder all = new StringBuilder();
      for (Holder h : values) all.append(all.length() == 0 ? "" : ",").append(h.getPropertyName());
      return values.isEmpty() ? lone : all.toString();
    }
    void setProperty(Obj p) { one().property = p; ready = false; }
    Object getTarget() { return target; }
    @Override void setTarget(Object t) {
      if (t == target) return;
      if (started) vm.call(peer, "cancel", "()V");
      target = t;
      ready = false;
    }
    void setAutoCancel(boolean v) { auto = v; }
    private boolean auto;
    @Override void start() {
      if (auto) for (Value v : vm.framework.animators.running.toArray(Value[]::new))
        if (v != this && v instanceof Prop p && p.auto && p.target == target && java.util.Objects.equals(p.getPropertyName(), getPropertyName())) vm.call(p.peer, "cancel", "()V");
      super.start();
    }
    @Override void prepare() {
      if (ready) return;
      if (target != null) for (Holder h : values) h.fill(target);
      ready = true;
    }
    @Override void setupStartValues() { for (Holder h : values) h.capture(target, 0); }
    @Override void setupEndValues() { for (Holder h : values) h.capture(target, h.frames.size() - 1); }
    @Override void apply(float t) {
      super.apply(t);
      if (target != null) for (Holder h : values) h.set(target);
    }
    @Override void copy(Base from) { super.copy(from); target = ((Prop) from).target; auto = ((Prop) from).auto; }
  }

  // ---- values ----

  static final class Frame implements Hosts.Attached {
    final Vm vm;
    final Obj peer;
    float at;
    Object value; // Float, Integer or a guest object
    Obj curve;
    char kind = 'L';
    Frame(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
    @Override public Obj peer() { return peer; }
    static Frame make(Vm vm, char kind, float at, Object value) {
      Obj peer = vm.allocate(KEYFRAME);
      Frame f = new Frame(vm, peer);
      peer.data = f;
      f.kind = kind;
      f.at = at;
      f.value = value;
      return f;
    }
    static Obj ofFloat(Vm vm, float at, float v) { return make(vm, 'F', at, v).peer; }
    static Obj ofFloat(Vm vm, float at) { return make(vm, 'F', at, null).peer; }
    static Obj ofInt(Vm vm, float at, int v) { return make(vm, 'I', at, v).peer; }
    static Obj ofInt(Vm vm, float at) { return make(vm, 'I', at, null).peer; }
    static Obj ofObject(Vm vm, float at, Object v) { return make(vm, 'L', at, v).peer; }
    static Obj ofObject(Vm vm, float at) { return make(vm, 'L', at, null).peer; }
    boolean hasValue() { return value != null; }
    Object getValue() { return box(value); }
    void setValue(Object v) { value = kind == 'F' ? (Object) Guest.number(v).floatValue() : kind == 'I' ? (Object) Guest.number(v).intValue() : v; }
    float getFraction() { return at; }
    void setFraction(float v) { at = v; }
    Obj getInterpolator() { return curve; }
    void setInterpolator(Obj v) { curve = v; }
    Object getType() { return vm.classObject(kind == 'F' ? "F" : kind == 'I' ? "I" : value == null ? "Ljava/lang/Object;" : vm.type(value)); }
    public Frame clone() { Frame f = make(vm, kind, at, value); f.curve = curve; return f; }
  }
  private static Object box(Object v) { return v instanceof Float f ? Interpreter.boxed(f) : v instanceof Integer i ? Interpreter.boxed(i) : v; }

  static final class Holder implements Hosts.Attached {
    final Vm vm;
    final Obj peer;
    String name;
    Obj property, evaluator, converter;
    char kind = 'L';
    List<Frame> frames = new ArrayList<>();
    private boolean fromCurrent;
    private Object value;
    // A path sampled by length: fraction, x, y.
    private float[] track;
    int axis = -1;
    Holder(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
    @Override public Obj peer() { return peer; }
    static Holder make(Vm vm) {
      Obj peer = vm.allocate(HOLDER);
      Holder h = new Holder(vm, peer);
      peer.data = h;
      return h;
    }
    private static Holder of(Vm vm, Object property, char kind) {
      Holder h = make(vm);
      h.kind = kind;
      if (property instanceof String s) h.name = s; else h.property = (Obj) property;
      return h;
    }
    static Obj ofFloat(Vm vm, Object p, float[] v) { Holder h = of(vm, p, 'F'); h.setFloatValues(v); return h.peer; }
    static Obj ofInt(Vm vm, Object p, int[] v) { Holder h = of(vm, p, 'I'); h.setIntValues(v); return h.peer; }
    static Obj ofObject(Vm vm, Object p, Obj evaluator, Object[] v) { Holder h = of(vm, p, 'L'); h.setObjectValues(v); h.evaluator = evaluator; return h.peer; }
    static Obj ofObject(Vm vm, Object p, Obj converter, Obj path) { Holder h = of(vm, p, 'P'); h.path(path); h.converter = converter; return h.peer; }
    static Obj ofKeyframe(Vm vm, Object p, Object[] frames) { Holder h = of(vm, p, 'L'); h.setKeyframes(frames); return h.peer; }
    void setKeyframes(Object[] list) {
      frames = new ArrayList<>();
      for (Object f : list) frames.add((Frame) ((Obj) f).data);
      kind = frames.get(0).kind;
    }
    void setFloatValues(float[] v) { kind = 'F'; frames = spread(v.length, i -> v[i]); }
    void setIntValues(int[] v) { kind = 'I'; frames = spread(v.length, i -> v[i]); }
    void setObjectValues(Object[] v) { kind = 'L'; frames = spread(v.length, i -> v[i]); }
    private List<Frame> spread(int n, java.util.function.IntFunction<Object> at) {
      if (n == 0) throw new Vm.Thrown(new IllegalArgumentException("animation needs values"));
      List<Frame> out = new ArrayList<>();
      if (n == 1) out.add(Frame.make(vm, kind, 0, null));
      for (int i = 0; i < n; i++) out.add(Frame.make(vm, kind, n == 1 ? 1 : (float) i / (n - 1), at.apply(i)));
      return out;
    }
    void setEvaluator(Obj v) { evaluator = v; }
    void setConverter(Obj v) { converter = v; }
    void setPropertyName(String v) { name = v; }
    void setProperty(Obj v) { property = v; }
    String getPropertyName() { return property != null ? (String) vm.call(property, "getName", "()Ljava/lang/String;") : name; }
    public Holder clone() {
      Holder h = make(vm);
      h.name = name; h.property = property; h.evaluator = evaluator; h.converter = converter; h.kind = kind; h.track = track; h.axis = axis; h.fromCurrent = fromCurrent;
      for (Frame f : frames) h.frames.add(f.clone());
      return h;
    }

    void path(Obj path) {
      List<float[]> points = new ArrayList<>();
      float[] c = new float[6];
      float length = 0;
      for (var it = ((Path2D) path.data).getPathIterator(null, .25); !it.isDone(); it.next()) {
        int op = it.currentSegment(c);
        if (op == java.awt.geom.PathIterator.SEG_CLOSE) continue;
        float[] last = points.isEmpty() ? null : points.get(points.size() - 1);
        if (last != null && op == java.awt.geom.PathIterator.SEG_LINETO) length += (float) Math.hypot(c[0] - last[1], c[1] - last[2]);
        points.add(new float[]{length, c[0], c[1]});
      }
      if (points.isEmpty()) throw new Vm.Thrown(new IllegalArgumentException("The path must not be null or empty"));
      track = new float[points.size() * 3];
      for (int i = 0; i < points.size(); i++) {
        track[i * 3] = length == 0 ? i == 0 ? 0 : 1 : points.get(i)[0] / length;
        track[i * 3 + 1] = points.get(i)[1];
        track[i * 3 + 2] = points.get(i)[2];
      }
    }
    private float[] along(float t) {
      int n = track.length / 3, i = 1;
      if (n == 1) return new float[]{track[1], track[2]};
      while (i < n - 1 && track[i * 3] < t) i++;
      float a = track[i * 3 - 3], b = track[i * 3], u = b == a ? 1 : (t - a) / (b - a);
      return new float[]{track[i * 3 - 2] + u * (track[i * 3 + 1] - track[i * 3 - 2]), track[i * 3 - 1] + u * (track[i * 3 + 2] - track[i * 3 - 1])};
    }

    void compute(float t) {
      if (track != null) {
        float[] p = along(t);
        if (axis >= 0) value = kind == 'I' ? (Object) Math.round(p[axis]) : (Object) p[axis];
        else {
          Obj point = vm.allocate("Landroid/graphics/PointF;");
          vm.call(point, "<init>", "(FF)V", Float.floatToRawIntBits(p[0]), Float.floatToRawIntBits(p[1]));
          value = point;
        }
        return;
      }
      int n = frames.size();
      if (n == 0) return;
      int i = 1;
      while (i < n - 1 && t >= frames.get(i).at) i++;
      if (n == 1) { value = frames.get(0).value; return; }
      Frame a = frames.get(i - 1), b = frames.get(i);
      float u = b.at == a.at ? 1 : (t - a.at) / (b.at - a.at);
      if (b.curve != null) u = Interpolators.at(vm, b.curve, u);
      value = between(u, a.value, b.value);
    }
    private Object between(float u, Object a, Object b) {
      if (evaluator != null) {
        if (evaluator.data instanceof Evaluator e && e.kind().equals("Argb")) return Evaluator.argb(u, number(a), number(b));
        Object out = vm.call(evaluator, "evaluate", "(FLjava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;", Float.floatToRawIntBits(u), box(a), box(b));
        Number n = kind == 'L' ? null : Guest.number(out);
        return n == null ? out : kind == 'F' ? (Object) n.floatValue() : (Object) n.intValue();
      }
      if (kind == 'I') return (int) (number(a) + u * (number(b) - number(a)));
      if (kind == 'F') return real(a) + u * (real(b) - real(a));
      if (a instanceof Obj x && Guest.number(x) != null) {
        Number s = Guest.number(x), e = Guest.number(b);
        return s instanceof Integer ? Interpreter.boxed((int) (s.intValue() + u * (e.intValue() - s.intValue()))) : Interpreter.boxed(s.floatValue() + u * (e.floatValue() - s.floatValue()));
      }
      throw new UnsupportedOperationException("animating " + (a == null ? null : vm.type(a)) + " without an evaluator");
    }
    private static int number(Object v) { return v == null ? 0 : ((Number) (v instanceof Number n ? n : Guest.number(v))).intValue(); }
    private static float real(Object v) { return v == null ? 0 : ((Number) v).floatValue(); }

    Object boxed() {
      if (value instanceof Float || value instanceof Integer || converter == null) return box(value);
      return vm.call(converter, "convert", "(Ljava/lang/Object;)Ljava/lang/Object;", value);
    }

    private static String cap(String name) { return Character.toUpperCase(name.charAt(0)) + name.substring(1); }
    void set(Object target) {
      Object v = boxed();
      if (property != null) {
        if (kind == 'F' && value instanceof Float f && vm.isInstance(property, "Landroid/util/FloatProperty;"))
          vm.call(property, "setValue", "(Ljava/lang/Object;F)V", target, Float.floatToRawIntBits(f));
        else if (value instanceof Integer i && vm.isInstance(property, "Landroid/util/IntProperty;")) vm.call(property, "setValue", "(Ljava/lang/Object;I)V", target, i);
        else vm.call(property, "set", "(Ljava/lang/Object;Ljava/lang/Object;)V", target, v);
      } else if (name != null && !name.isEmpty()) {
        if (value instanceof Float || value instanceof Integer) {
          if (!absent(target, value instanceof Float ? FLOATS : INTS)) setter(vm, target, name, value);
        } else setter(vm, target, name, v);
      }
    }

    private static final List<String> FLOATS = List.of("(F)V", "(Ljava/lang/Float;)V", "(D)V", "(I)V"),
        INTS = List.of("(I)V", "(Ljava/lang/Integer;)V", "(J)V", "(F)V", "(D)V"),
        GET_FLOAT = List.of("()F"), GET_INT = List.of("()I");
    private String checkedType, checkedName;
    private List<String> checkedSignatures;
    private boolean missing;

    /** A missing numeric property is a warning. A real method that fails must still throw.
     * Cache the lookup across frames, including changes to the property name or value type. */
    private boolean absent(Object target, List<String> signatures) {
      String type = vm.type(target);
      if (signatures == checkedSignatures && name.equals(checkedName) && type.equals(checkedType)) return missing;
      checkedName = name;
      checkedType = type;
      checkedSignatures = signatures;
      String method = (signatures == FLOATS || signatures == INTS ? "set" : "get") + cap(name);
      for (String d : signatures) if (vm.hasMethod(target, method, d)) return missing = false;
      for (String t = type; t != null; t = vm.superType(t)) {
        if (!t.startsWith("Landroid/")) continue;
        for (Members.Member m : Members.of(t)) if (m.name().equals(method) && signatures.contains(m.type())) return missing = false;
      }
      vm.callStatic("Landroid/util/Log;", "w", "(Ljava/lang/String;Ljava/lang/String;)I", "PropertyValuesHolder",
          "Method " + method + " not found on " + type);
      return missing = true;
    }
    /** Call the setter that takes this value, as ObjectAnimator finds it by reflection. */
    static void setter(Vm vm, Object target, String name, Object value) {
      String method = "set" + cap(name);
      if (value instanceof Float f) {
        if (!platform(target) && !vm.hasMethod(target, method, "(F)V")) {
          if (vm.hasMethod(target, method, "(D)V")) { vm.call(target, method, "(D)V", Double.doubleToRawLongBits(f)); return; }
          if (vm.hasMethod(target, method, "(I)V")) { vm.call(target, method, "(I)V", (int) (float) f); return; }
          if (vm.hasMethod(target, method, "(Ljava/lang/Float;)V")) { vm.call(target, method, "(Ljava/lang/Float;)V", box(f)); return; }
        }
        vm.call(target, method, "(F)V", Float.floatToRawIntBits(f));
      } else if (value instanceof Integer i) {
        if (!platform(target) && !vm.hasMethod(target, method, "(I)V")) {
          if (vm.hasMethod(target, method, "(J)V")) { vm.call(target, method, "(J)V", (long) i); return; }
          if (vm.hasMethod(target, method, "(F)V")) { vm.call(target, method, "(F)V", Float.floatToRawIntBits(i)); return; }
          if (vm.hasMethod(target, method, "(D)V")) { vm.call(target, method, "(D)V", Double.doubleToRawLongBits(i)); return; }
          if (vm.hasMethod(target, method, "(Ljava/lang/Integer;)V")) { vm.call(target, method, "(Ljava/lang/Integer;)V", box(i)); return; }
        }
        vm.call(target, method, "(I)V", i);
      } else {
        for (String type = value == null ? null : vm.type(value); type != null; type = vm.superType(type))
          if (vm.hasMethod(target, method, "(" + type + ")V")) { vm.call(target, method, "(" + type + ")V", value); return; }
        vm.call(target, method, "(" + (value == null ? "Ljava/lang/Object;" : vm.type(value)) + ")V", value);
      }
    }
    private static boolean platform(Object target) { return target instanceof Obj o && o.type.startsWith("Landroid/"); }
    private Object read(Object target) {
      if (property != null) {
        Object v = vm.call(property, "get", "(Ljava/lang/Object;)Ljava/lang/Object;", target);
        return kind == 'F' ? (Object) Guest.number(v).floatValue() : kind == 'I' ? (Object) Guest.number(v).intValue() : v;
      }
      String method = "get" + cap(name);
      if ((kind == 'F' || kind == 'I') && absent(target, kind == 'F' ? GET_FLOAT : GET_INT)) return kind == 'F' ? (Object) 0f : (Object) 0;
      if (kind == 'F') return Float.intBitsToFloat((int) vm.call(target, method, "()F"));
      if (kind == 'I') return (int) vm.call(target, method, "()I");
      Object known = frames.stream().map(f -> f.value).filter(java.util.Objects::nonNull).findFirst().orElse(null);
      return vm.call(target, method, "()" + (known == null ? "Ljava/lang/Object;" : vm.type(known)));
    }
    /** Give the frames without a value the property's value now. */
    void fill(Object target) {
      boolean missing = fromCurrent;
      for (Frame f : frames) missing |= f.value == null && kind != 'L' || f.value == null && frames.size() > 1;
      if (!missing || track != null) return;
      Object now = read(target);
      for (int i = 0; i < frames.size(); i++) if (frames.get(i).value == null || fromCurrent && i == 0) { frames.get(i).value = now; fromCurrent |= i == 0; }
    }
    void capture(Object target, int index) { if (target != null && track == null) frames.get(index).value = read(target); }
  }

  /** The evaluators: Float, Int, Argb, PointF, Rect, and arrays of floats and ints. */
  static final class Evaluator implements Hosts.Attached {
    static final String[] KINDS = {"Float", "Int", "Argb", "PointF", "Rect", "FloatArray", "IntArray"};
    private final Vm vm;
    private final Obj peer;
    private Object reuse;
    Evaluator(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
    @Override public Obj peer() { return peer; }
    static Obj make(Vm vm, String kind) { Obj o = vm.allocate(PKG + kind + "Evaluator;"); o.data = new Evaluator(vm, o); return o; }
    void init() {}
    void init(Object reuse) { this.reuse = reuse; }
    String kind() {
      String t = peer.type;
      while (!t.startsWith(PKG)) t = vm.superType(t);
      return t.substring(PKG.length(), t.length() - "Evaluator;".length());
    }
    static int argb(float t, int a, int b) {
      int out = 0;
      for (int shift = 24; shift >= 0; shift -= 8) {
        double x = (a >>> shift & 255) / 255.0, y = (b >>> shift & 255) / 255.0;
        double v = shift == 24 ? x + t * (y - x) : Math.pow(Math.max(0, Math.pow(x, 2.2) + t * (Math.pow(y, 2.2) - Math.pow(x, 2.2))), 1 / 2.2);
        out |= (int) Math.max(0, Math.min(255, Math.round(v * 255))) << shift;
      }
      return out;
    }
    Object evaluate(float t, Object a, Object b) {
      switch (kind()) {
        case "Float" -> { float x = Guest.number(a).floatValue(); return Interpreter.boxed(x + t * (Guest.number(b).floatValue() - x)); }
        case "Int" -> { int x = Guest.number(a).intValue(); return Interpreter.boxed((int) (x + t * (Guest.number(b).intValue() - x))); }
        case "Argb" -> { return Interpreter.boxed(argb(t, Guest.number(a).intValue(), Guest.number(b).intValue())); }
        case "PointF" -> {
          float ax = field(a, "x"), ay = field(a, "y"), x = ax + t * (field(b, "x") - ax), y = ay + t * (field(b, "y") - ay);
          Obj out = reuse != null ? (Obj) reuse : vm.construct("Landroid/graphics/PointF;");
          vm.call(out, "set", "(FF)V", Float.floatToRawIntBits(x), Float.floatToRawIntBits(y));
          return out;
        }
        case "Rect" -> {
          int[] x = Rects.get((Obj) a), y = Rects.get((Obj) b);
          Obj out = reuse != null ? (Obj) reuse : vm.construct(Rects.TYPE);
          Object[] v = new Object[4];
          for (int i = 0; i < 4; i++) v[i] = x[i] + (int) ((y[i] - x[i]) * t);
          vm.call(out, "set", "(IIII)V", v);
          return out;
        }
        case "FloatArray" -> {
          float[] x = (float[]) a, y = (float[]) b, out = reuse != null ? (float[]) reuse : new float[x.length];
          for (int i = 0; i < out.length; i++) out[i] = x[i] + t * (y[i] - x[i]);
          return out;
        }
        default -> {
          int[] x = (int[]) a, y = (int[]) b, out = reuse != null ? (int[]) reuse : new int[x.length];
          for (int i = 0; i < out.length; i++) out[i] = (int) (x[i] + t * (y[i] - x[i]));
          return out;
        }
      }
    }
    private static float field(Object point, String name) { return Float.intBitsToFloat((int) ((Obj) point).fields.getOrDefault(name, 0)); }
  }

  /** android.util.Property, including the ones that View declares. */
  static final class Property implements Hosts.Attached {
    private final Vm vm;
    private final Obj peer;
    private String name;
    private Object type;
    private boolean named;
    Property(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
    @Override public Obj peer() { return peer; }
    /** View.ALPHA and the like. */
    static Obj view(Vm vm, String constant) {
      Obj peer = vm.allocate("Landroid/util/FloatProperty;");
      Property p = new Property(vm, peer);
      peer.data = p;
      StringBuilder out = new StringBuilder();
      for (String part : constant.toLowerCase(java.util.Locale.ROOT).split("_")) out.append(out.length() == 0 ? part : Character.toUpperCase(part.charAt(0)) + part.substring(1));
      p.name = out.toString();
      p.named = true;
      return peer;
    }
    static Obj of(Vm vm, Object host, Object type, String name) {
      Obj peer = vm.allocate("Landroid/util/Property;");
      Property p = new Property(vm, peer);
      peer.data = p;
      p.type = type;
      p.name = name;
      p.named = true;
      return peer;
    }
    void init(String name) { this.name = name; }
    void init(Object type, String name) { this.type = type; this.name = name; }
    String getName() { return name; }
    Object getType() { return type != null ? type : vm.classObject(vm.isInstance(peer, "Landroid/util/IntProperty;") ? "Ljava/lang/Integer;" : "Ljava/lang/Float;"); }
    boolean isReadOnly() { return false; }
    private String kind() { return type == null ? "F" : switch (((Vm.Type) type).descriptor()) { case "Ljava/lang/Float;" -> "F"; case "Ljava/lang/Integer;" -> "I"; default -> ((Vm.Type) type).descriptor(); }; }
    Object get(Object target) {
      if (!named) throw new UnsupportedOperationException(peer.type + ".get(Ljava/lang/Object;)Ljava/lang/Object;");
      String kind = kind();
      Object v = vm.call(target, "get" + Holder.cap(name), "()" + kind);
      return kind.equals("F") ? Interpreter.boxed(Float.intBitsToFloat((int) v)) : kind.equals("I") ? Interpreter.boxed((int) v) : v;
    }
    void set(Object target, Object value) {
      Number n = Guest.number(value);
      if (vm.isInstance(peer, "Landroid/util/FloatProperty;")) vm.call(peer, "setValue", "(Ljava/lang/Object;F)V", target, Float.floatToRawIntBits(n.floatValue()));
      else if (vm.isInstance(peer, "Landroid/util/IntProperty;")) vm.call(peer, "setValue", "(Ljava/lang/Object;I)V", target, n.intValue());
      else if (named) Holder.setter(vm, target, name, kind().length() == 1 ? n : value);
      else throw new Vm.Thrown(new UnsupportedOperationException("Property " + name + " is read-only"));
    }
    void setValue(Object target, float v) { if (named) vm.call(target, "set" + Holder.cap(name), "(F)V", Float.floatToRawIntBits(v)); else throw new UnsupportedOperationException(peer.type + ".setValue"); }
    void setValue(Object target, int v) { if (named) vm.call(target, "set" + Holder.cap(name), "(I)V", v); else throw new UnsupportedOperationException(peer.type + ".setValue"); }
  }

  /** android.animation.AnimatorListenerAdapter: every callback does nothing until overridden. */
  static final class Adapter implements Hosts.Attached {
    private final Vm vm;
    private final Obj peer;
    Adapter(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
    @Override public Obj peer() { return peer; }
    void onAnimationStart(Obj a) {}
    void onAnimationEnd(Obj a) {}
    void onAnimationCancel(Obj a) {}
    void onAnimationRepeat(Obj a) {}
    void onAnimationPause(Obj a) {}
    void onAnimationResume(Obj a) {}
    void onAnimationStart(Obj a, boolean reverse) { vm.call(peer, "onAnimationStart", "(" + ANIMATOR + ")V", a); }
    void onAnimationEnd(Obj a, boolean reverse) { vm.call(peer, "onAnimationEnd", "(" + ANIMATOR + ")V", a); }
  }

  // ---- android.animation.AnimatorSet ----

  private static final class Node {
    final Obj animator;
    final java.util.Set<Node> after = new java.util.LinkedHashSet<>(), with = new java.util.LinkedHashSet<>();
    boolean started, done;
    Object listener;
    Node(Obj a) { animator = a; }
  }

  static final class Set extends Base {
    private final Map<Obj, Node> nodes = new java.util.LinkedHashMap<>();
    private long duration = -1, delay;
    private Obj interpolator;
    private boolean started, on, ending;
    private int turn;
    private Object target;
    Set(Vm vm, Obj peer) { super(vm, peer); }

    Node node(Obj a) { return nodes.computeIfAbsent(a, Node::new); }
    Builder play(Obj a) {
      if (a == null) return null;
      Obj out = vm.allocate(PKG + "AnimatorSet$Builder;");
      Builder b = new Builder(vm, out);
      out.data = b;
      b.set = this;
      b.node = node(a);
      return b;
    }
    void playTogether(Object[] all) {
      Node first = null;
      for (Object o : all) { Node n = node((Obj) o); if (first == null) first = n; else { first.with.add(n); n.with.add(first); } }
    }
    @Hosts.Sig("(Ljava/util/Collection;)") void playTogether(Object all) { playTogether(array(all)); }
    void playSequentially(Object[] all) {
      Node last = null;
      for (Object o : all) { Node n = node((Obj) o); if (last != null) n.after.add(last); last = n; }
    }
    @Hosts.Sig("(Ljava/util/List;)") void playSequentially(Object all) { playSequentially(array(all)); }
    private Object[] array(Object list) {
      if (list instanceof java.util.Collection<?> c) return c.toArray();
      return (Object[]) vm.call(list, "toArray", "()[Ljava/lang/Object;");
    }
    Object getChildAnimations() { return new ArrayList<>(nodes.keySet()); }
    Obj setDuration(long ms) { duration = ms; return peer; }
    @Override long getDuration() { return duration; }
    @Override long getStartDelay() { return delay; }
    void setStartDelay(long ms) { delay = Math.max(0, ms); }
    void setInterpolator(Obj v) { interpolator = v; }
    @Override Obj getInterpolator() { return interpolator; }
    @Override void setTarget(Object t) {
      target = t;
      for (Obj a : nodes.keySet()) vm.call(a, "setTarget", "(Ljava/lang/Object;)V", t);
    }
    @Override void setupStartValues() { for (Obj a : nodes.keySet()) call(vm, a, "setupStartValues"); }
    @Override void setupEndValues() { for (Obj a : nodes.keySet()) call(vm, a, "setupEndValues"); }

    private java.util.Set<Node> group(Node n) {
      java.util.Set<Node> out = new java.util.LinkedHashSet<>(List.of(n));
      for (boolean grew = true; grew;) { grew = false; for (Node x : List.copyOf(out)) grew |= out.addAll(x.with); }
      return out;
    }
    private boolean free(Node n) {
      for (Node x : group(n)) for (Node p : x.after) if (!p.done) return false;
      return true;
    }
    private long length(Obj a) { return (long) vm.call(a, "getTotalDuration", "()J"); }
    private Map<Node, Long> times() {
      Map<Node, Long> at = new HashMap<>();
      for (int round = 0; round <= nodes.size(); round++) for (Node n : nodes.values()) {
        long start = 0;
        for (Node x : group(n)) for (Node p : x.after) start = Math.max(start, at.getOrDefault(p, 0L) + length(p.animator));
        at.put(n, start);
      }
      return at;
    }
    @Override long getTotalDuration() {
      long most = 0;
      for (Obj a : nodes.keySet()) if (length(a) < 0) return -1;
      for (var e : times().entrySet()) most = Math.max(most, e.getValue() + length(e.getKey().animator));
      return delay + most;
    }

    private void ready() {
      for (Node n : nodes.values()) {
        n.started = n.done = false;
        if (duration >= 0) vm.call(n.animator, "setDuration", "(J)" + (n.animator.data instanceof Set ? SET : n.animator.data instanceof Prop ? OBJECT : n.animator.data instanceof Value ? VALUE : ANIMATOR), duration);
        if (interpolator != null) vm.call(n.animator, "setInterpolator", "(" + PKG + "TimeInterpolator;)V", interpolator);
      }
    }
    @Override void start() {
      if (started) return;
      started = true;
      paused = false;
      int mine = ++turn;
      ready();
      if (delay > 0) vm.framework.loopers.postMain(() -> { if (mine == turn && started) begin(); }, delay);
      else begin();
    }
    private void begin() {
      on = true;
      tell("Start", false);
      if (!started) return;
      if (nodes.isEmpty()) { finish(); return; }
      advance();
    }
    private void advance() {
      int mine = turn;
      for (Node n : List.copyOf(nodes.values())) {
        if (n.started || !free(n)) continue;
        n.started = true;
        listen(n);
        call(vm, n.animator, "start");
        if (mine != turn || !started) return;
      }
    }
    private void listen(Node n) {
      n.listener = Guest.callback(PKG + "Animator$AnimatorListener;", (name, a) -> {
        if (name.equals("onAnimationEnd")) { n.done = true; unlisten(n); if (started && !ending) { advance(); check(); } }
        return null;
      });
      vm.call(n.animator, "addListener", "(" + PKG + "Animator$AnimatorListener;)V", n.listener);
    }
    private void unlisten(Node n) {
      if (n.listener != null) vm.call(n.animator, "removeListener", "(" + PKG + "Animator$AnimatorListener;)V", n.listener);
      n.listener = null;
    }
    private void check() { for (Node n : nodes.values()) if (!n.done) return; finish(); }
    private void finish() {
      if (!started) return;
      started = on = paused = false;
      turn++;
      for (Node n : nodes.values()) unlisten(n);
      tell("End", false);
    }
    @Override void cancel() {
      if (!started || ending) return;
      ending = true;
      try {
        tell(listeners, "Cancel");
        for (Node n : List.copyOf(nodes.values())) if (n.started && !n.done) call(vm, n.animator, "cancel");
      } finally { ending = false; }
      finish();
    }
    @Override void end() {
      if (ending) return;
      ending = true;
      try {
        if (!started) { started = true; ready(); }
        if (!on) { on = true; tell("Start", false); }
        for (boolean more = true; more;) {
          more = false;
          for (Node n : List.copyOf(nodes.values())) {
            if (n.done || !free(n)) continue;
            n.started = true;
            call(vm, n.animator, "end");
            n.done = more = true;
          }
        }
      } finally { ending = false; }
      finish();
    }
    @Override void pause() { boolean was = paused; super.pause(); if (!was && paused) for (Node n : nodes.values()) if (n.started && !n.done) call(vm, n.animator, "pause"); }
    @Override void resume() { boolean was = paused; super.resume(); if (was && !paused) for (Node n : nodes.values()) if (n.started && !n.done) call(vm, n.animator, "resume"); }
    void reverse() {
      Map<Node, Long> at = times();
      long total = getTotalDuration() - delay;
      if (total < 0) throw new Vm.Thrown(new UnsupportedOperationException("Cannot reverse an infinite AnimatorSet"));
      if (started) { cancel(); }
      started = on = true;
      paused = false;
      int mine = ++turn;
      ready();
      tell("Start", true);
      for (Node n : List.copyOf(nodes.values())) {
        long wait = total - at.get(n) - length(n.animator);
        Runnable go = () -> {
          if (mine != turn || !started) return;
          n.started = true;
          listen(n);
          vm.call(n.animator, "reverse", "()V");
        };
        if (wait <= 0) go.run(); else vm.framework.loopers.postMain(go, wait);
      }
    }
    void setCurrentPlayTime(long ms) {
      Map<Node, Long> at = times();
      ready();
      for (Node n : nodes.values()) {
        long own = ms - delay - at.get(n) - (long) vm.call(n.animator, "getStartDelay", "()J");
        if (own < 0 && ms > 0) continue;
        vm.call(n.animator, "setCurrentPlayTime", "(J)V", Math.max(0, own));
      }
      played = ms;
    }
    private long played;
    long getCurrentPlayTime() { return played; }
    @Override boolean canReverse() { return true; }
    @Override boolean isStarted() { return started; }
    @Override boolean isRunning() { return on; }
    @Override void copy(Base from) {
      super.copy(from);
      Set s = (Set) from;
      duration = s.duration;
      delay = s.delay;
      interpolator = s.interpolator;
      Map<Node, Node> made = new HashMap<>();
      for (Node n : s.nodes.values()) made.put(n, node((Obj) vm.call(n.animator, "clone", "()" + ANIMATOR)));
      for (Node n : s.nodes.values()) { for (Node p : n.after) made.get(n).after.add(made.get(p)); for (Node p : n.with) made.get(n).with.add(made.get(p)); }
    }
  }

  static final class Builder implements Hosts.Attached {
    private final Vm vm;
    private final Obj peer;
    private Set set;
    private Node node;
    Builder(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
    @Override public Obj peer() { return peer; }
    Builder with(Obj a) { Node n = set.node(a); node.with.add(n); n.with.add(node); return this; }
    Builder before(Obj a) { set.node(a).after.add(node); return this; }
    @Hosts.Sig("(Landroid/animation/Animator;)") Builder after(Obj a) { node.after.add(set.node(a)); return this; }
    Builder after(long delay) {
      Value wait = Value.over(vm, 0, 1);
      wait.setDuration(delay);
      return after(wait.peer);
    }
  }

  // ---- android.animation.StateListAnimator ----

  static final class States implements Hosts.Attached {
    private record Rule(int[] spec, Obj animator) {}
    private final Vm vm;
    private final Obj peer;
    private final List<Rule> rules = new ArrayList<>();
    private Rule last;
    private Obj active;
    States(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
    @Override public Obj peer() { return peer; }
    void init() {}
    void addState(int[] spec, Obj animator) { rules.add(new Rule(spec.clone(), animator)); }
    static boolean matches(int[] spec, int[] state) {
      for (int key : spec) {
        if (key == 0) break;
        boolean found = false;
        for (int s : state) if (s == Math.abs(key)) found = true;
        if (found != key > 0) return false;
      }
      return true;
    }
    void target(Widget w) {
      if (w == null) { if (active != null) call(vm, active, "cancel"); active = null; }
      last = null;
      for (Rule r : rules) vm.call(r.animator, "setTarget", "(Ljava/lang/Object;)V", w == null ? null : w.peer);
    }
    void setState(int[] state) {
      Rule match = null;
      for (Rule r : rules) if (matches(r.spec, state)) { match = r; break; }
      if (match == last) return;
      if (active != null) call(vm, active, "cancel");
      active = null;
      last = match;
      if (match != null) { active = match.animator; call(vm, active, "start"); }
    }
    void jumpToCurrentState() { if (active != null) call(vm, active, "end"); }
    public States clone() {
      Obj out = vm.allocate(STATES);
      States s = new States(vm, out);
      out.data = s;
      for (Rule r : rules) s.addState(r.spec, (Obj) vm.call(r.animator, "clone", "()" + ANIMATOR));
      return s;
    }
  }

  // ---- android.animation.AnimatorInflater ----

  static final class Loader implements Hosts.Peer {
    static Obj loadAnimator(Vm vm, Obj context, int id) { return read(vm, context, Layouts.read(vm, id)); }
    static Obj loadStateListAnimator(Vm vm, Obj context, int id) {
      Obj out = vm.allocate(STATES);
      States s = new States(vm, out);
      out.data = s;
      states(vm, context, Layouts.read(vm, id), s);
      return out;
    }
    /** Android takes the items wherever they are: some files wrap the selector in a set. */
    private static void states(Vm vm, Obj context, Layouts.Tag tag, States s) {
      for (Layouts.Tag item : tag.children()) {
        if (!item.name().equals("item")) { states(vm, context, item, s); continue; }
        Obj animator = null;
        List<Integer> spec = new ArrayList<>();
        for (Layouts.Attr a : item.attrs().items) {
          if (a.id() == A.animation) animator = loadAnimator(vm, context, a.value().data());
          else if (a.id() != 0) spec.add(a.value().data() != 0 ? a.id() : -a.id());
        }
        if (animator == null && !item.children().isEmpty()) animator = read(vm, context, item.children().get(0));
        if (animator == null) throw new Vm.Thrown(new RuntimeException("animation state item must have a valid animation"));
        s.addState(spec.stream().mapToInt(i -> i).toArray(), animator);
      }
    }

    private static Object value(Vm vm, Themes.Resolved r, int type) {
      int kind = r.value().type(), data = r.value().data();
      if (type == 0) return kind == 4 ? Float.intBitsToFloat(data) : kind == 5 ? Resources.pixels(data) : (float) data;
      return kind == 5 ? Attrs.round(Resources.pixels(data)) : kind == 4 ? (int) Float.intBitsToFloat(data)
          : kind == 3 ? Colors.defaultColor(Colors.load(vm, r.id(), null)) : data;
    }
    private static boolean color(Themes.Resolved r) { return r != null && (r.value().type() >= 28 && r.value().type() <= 31 || r.value().type() == 3 && r.id() != 0); }
    private static int type(Attrs a, int key) {
      int type = a.i(A.valueType, 4);
      if (type == 2) throw new UnsupportedOperationException("animating a path outside an AnimatedVectorDrawable");
      return type != 4 ? type : color(a.get(key)) ? 3 : 0;
    }
    private static void holder(Vm vm, Obj context, Holder h, Attrs a, Layouts.Tag tag) {
      List<Frame> frames = new ArrayList<>();
      Themes.Resolved from = a.get(A.valueFrom), to = a.get(A.valueTo);
      int type = type(a, from != null ? A.valueFrom : A.valueTo);
      char kind = type == 0 ? 'F' : 'I';
      if (from != null || to != null) {
        frames.add(Frame.make(vm, kind, 0, from == null ? null : value(vm, from, type)));
        frames.add(Frame.make(vm, kind, 1, to == null ? value(vm, from, type) : value(vm, to, type)));
      }
      for (Layouts.Tag t : tag.children()) if (t.name().equals("keyframe")) {
        Attrs k = Attrs.tag(vm, context, t);
        if (!a.has(A.valueType) && k.has(A.value)) type = type(k, A.value);
        kind = type == 0 ? 'F' : 'I';
        Frame f = Frame.make(vm, kind, k.f(A.fraction, -1), k.has(A.value) ? value(vm, k.get(A.value), type) : null);
        int curve = k.res(A.interpolator, 0);
        if (curve != 0) f.curve = Interpolators.load(vm, context, curve);
        frames.add(f);
      }
      int n = frames.size();
      if (n == 0) return; // timing without values, which Material's motion specs read
      // Frames without a place are spread between their neighbours.
      if (frames.get(0).at < 0) frames.get(0).at = 0;
      if (frames.get(n - 1).at < 0) frames.get(n - 1).at = 1;
      for (int i = 1; i < n; i++) if (frames.get(i).at < 0) {
        int j = i;
        while (frames.get(j).at < 0) j++;
        float start = frames.get(i - 1).at, step = (frames.get(j).at - start) / (j - i + 1);
        for (int k = i; k < j; k++) frames.get(k).at = start + step * (k - i + 1);
      }
      if (frames.get(0).at > 0) { Frame f = Frame.make(vm, kind, 0, frames.get(0).value); frames.add(0, f); }
      if (frames.get(frames.size() - 1).at < 1) frames.add(Frame.make(vm, kind, 1, frames.get(frames.size() - 1).value));
      h.kind = kind;
      h.frames = frames;
      if (type == 3) h.evaluator = Evaluator.make(vm, "Argb");
    }

    static Obj read(Vm vm, Obj context, Layouts.Tag tag) {
      Attrs a = Attrs.tag(vm, context, tag);
      if (tag.name().equals("set")) {
        Obj peer = vm.construct(SET);
        Object[] all = tag.children().stream().map(t -> read(vm, context, t)).toArray();
        if (a.i(A.ordering, 0) == 0) ((Set) peer.data).playTogether(all); else ((Set) peer.data).playSequentially(all);
        return peer;
      }
      if (!tag.name().equals("objectAnimator") && !tag.name().equals("animator")) throw new Vm.Thrown(new RuntimeException("Unknown animator name: " + tag.name()));
      boolean object = tag.name().equals("objectAnimator");
      Obj peer = Value.make(vm, object ? OBJECT : VALUE);
      Value v = (Value) peer.data;
      v.duration = a.i(A.duration, 300);
      v.delay = a.i(A.startOffset, 0);
      v.repeat = a.i(A.repeatCount, 0);
      v.mode = a.i(A.repeatMode, 1);
      int curve = a.res(A.interpolator, 0);
      if (curve != 0) v.interpolator = Interpolators.load(vm, context, curve);
      String path = object ? a.string(A.pathData) : null;
      if (path != null) {
        Obj shape = vm.construct("Landroid/graphics/Path;");
        shape.data = new Paths.Trace(VectorPath.parse(path));
        String[] names = {a.string(A.propertyXName), a.string(A.propertyYName)};
        for (int i = 0; i < 2; i++) if (names[i] != null) {
          Holder h = Holder.make(vm);
          h.name = names[i];
          h.kind = a.i(A.valueType, 0) == 1 ? 'I' : 'F';
          h.path(shape);
          h.axis = i;
          v.values.add(h);
        }
        return peer;
      }
      List<Layouts.Tag> holders = tag.children().stream().filter(t -> t.name().equals("propertyValuesHolder")).toList();
      for (Layouts.Tag t : holders) {
        Attrs own = Attrs.tag(vm, context, t);
        Holder h = Holder.make(vm);
        h.name = own.string(A.propertyName);
        holder(vm, context, h, own, t);
        if (!h.frames.isEmpty()) v.values.add(h);
      }
      if (holders.isEmpty()) {
        Holder h = Holder.make(vm);
        h.name = a.string(A.propertyName);
        holder(vm, context, h, a, tag);
        if (!h.frames.isEmpty()) v.values.add(h);
        else if (v instanceof Prop p) p.lone = h.name;
      }
      return peer;
    }
  }
}
