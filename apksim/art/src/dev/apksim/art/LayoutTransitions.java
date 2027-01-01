package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.IdentityHashMap;
import java.util.List;
import java.util.Map;

/** android.animation.LayoutTransition, and the layout animations that bring in a group's children one after another. */
final class LayoutTransitions implements Hosts.Attached {
  static final String TYPE = "Landroid/animation/LayoutTransition;";
  private static final String ANIMATOR = "Landroid/animation/Animator;";
  private static final int CHANGE_APPEARING = 0, CHANGE_DISAPPEARING = 1, APPEARING = 2, DISAPPEARING = 3, CHANGING = 4;
  private final Vm vm;
  private final Obj peer;
  private final Obj[] animators = new Obj[5], curves = new Obj[5];
  private final long[] durations = {300, 300, 300, 300, 300}, delays = {0, 300, 300, 0, 0}, staggers = new long[5];
  private int enabled = 1 << CHANGE_APPEARING | 1 << CHANGE_DISAPPEARING | 1 << APPEARING | 1 << DISAPPEARING;
  private final List<Object> listeners = new ArrayList<>();
  private final Map<View, Obj> fades = new IdentityHashMap<>(), moves = new IdentityHashMap<>();
  private Map<Widget, int[]> before, around;
  private boolean parents = true;
  private int change;
  private Obj moving;
  private boolean held;
  LayoutTransitions(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
  @Override public Obj peer() { return peer; }

  static void hosts() {
    Hosts.host(TYPE, LayoutTransitions.class);
    Hosts.host("Landroid/view/animation/LayoutAnimationController;", Controller.class);
    Hosts.host("Landroid/view/animation/GridLayoutAnimationController;", Controller.class);
  }
  static LayoutTransitions of(Obj t) { return (LayoutTransitions) t.data; }

  void init() {
    Obj accelerate = Interpolators.make(vm, "AccelerateDecelerate"), decelerate = Interpolators.make(vm, "Decelerate");
    for (int i = 0; i < 5; i++) curves[i] = i == APPEARING || i == DISAPPEARING ? accelerate : decelerate;
    animators[APPEARING] = Animators.Prop.ofFloat(vm, null, "alpha", new float[]{0, 1});
    animators[DISAPPEARING] = Animators.Prop.ofFloat(vm, null, "alpha", new float[]{1, 0});
    Object[] holders = new Object[6];
    String[] names = {"left", "top", "right", "bottom", "scrollX", "scrollY"};
    for (int i = 0; i < 6; i++) holders[i] = Animators.Holder.ofInt(vm, names[i], new int[]{0, 1});
    Obj move = Animators.Prop.ofPropertyValuesHolder(vm, null, holders);
    animators[CHANGE_APPEARING] = animators[CHANGE_DISAPPEARING] = animators[CHANGING] = moving = move;
  }
  void setDuration(long ms) { java.util.Arrays.fill(durations, ms); }
  void setDuration(int type, long ms) { durations[type] = ms; }
  long getDuration(int type) { return durations[type]; }
  void setStartDelay(int type, long ms) { delays[type] = ms; }
  long getStartDelay(int type) { return delays[type]; }
  void setInterpolator(int type, Obj curve) { curves[type] = curve; }
  Obj getInterpolator(int type) { return curves[type]; }
  void setStagger(int type, long ms) { staggers[type] = ms; }
  long getStagger(int type) { return staggers[type]; }
  void setAnimator(int type, Obj a) { animators[type] = a; }
  Obj getAnimator(int type) { return animators[type]; }
  void enableTransitionType(int type) { enabled |= 1 << type; }
  void disableTransitionType(int type) { enabled &= ~(1 << type); }
  boolean isTransitionTypeEnabled(int type) { return (enabled & 1 << type) != 0; }
  void setAnimateParentHierarchy(boolean v) { parents = v; }
  void addTransitionListener(Object l) { listeners.add(l); }
  void removeTransitionListener(Object l) { listeners.remove(l); }
  Object getTransitionListeners() { return new ArrayList<>(listeners); }
  boolean isRunning() { return !fades.isEmpty() || !moves.isEmpty(); }
  boolean isChangingLayout() { return !moves.isEmpty(); }

  private void tell(String event, Group group, View child, int type) {
    for (Object l : List.copyOf(listeners))
      vm.call(l, event, "(" + TYPE + "Landroid/view/ViewGroup;Landroid/view/View;I)V", peer, group.peer, child.peer, type);
  }
  void held(Group g) { held = true; }

  private void capture(Group group, int type) {
    if (!isTransitionTypeEnabled(type) || animators[type] == null || !group.laidOut) return;
    change = type;
    if (before == null) before = new IdentityHashMap<>();
    for (View c : group.children) if (c instanceof Widget w && w.laidOut) before.putIfAbsent(w, new int[]{w.l, w.t, w.r, w.b});
    if (!parents) return;
    if (around == null) around = new java.util.LinkedHashMap<>();
    for (View v = group; v instanceof Widget w && w.parent instanceof Group; v = v.parent) around.putIfAbsent(w, new int[]{w.l, w.t, w.r, w.b});
  }

  private Obj run(Obj template, View target, int type, long delay, Runnable done) {
    Obj animator = (Obj) vm.call(template, "clone", "()" + ANIMATOR);
    vm.call(animator, "setTarget", "(Ljava/lang/Object;)V", target.peer);
    if (animator.data instanceof Animators.Value v) v.setDuration(durations[type]);
    else if (animator.data instanceof Animators.Set s) s.setDuration(durations[type]);
    vm.call(animator, "setStartDelay", "(J)V", delay);
    if (curves[type] != null) vm.call(animator, "setInterpolator", "(Landroid/animation/TimeInterpolator;)V", curves[type]);
    vm.call(animator, "addListener", "(Landroid/animation/Animator$AnimatorListener;)V",
        Guest.callback("Landroid/animation/Animator$AnimatorListener;", (name, a) -> { if (name.equals("onAnimationEnd")) done.run(); return null; }));
    return animator;
  }
  private void stop(Map<View, Obj> from, View child) {
    Obj old = from.remove(child);
    if (old != null) vm.call(old, "cancel", "()V");
  }
  /** Show the first value while a start delay passes. */
  private void rest(Obj animator) {
    if (animator.data instanceof Animators.Value v) { v.setCurrentFraction(0); v.seek = -1; }
  }

  private void appear(Group group, View child) {
    stop(fades, child);
    if (!isTransitionTypeEnabled(APPEARING) || animators[APPEARING] == null || !group.attached) return;
    Obj[] own = new Obj[1];
    own[0] = run(animators[APPEARING], child, APPEARING, delays[APPEARING], () -> { fades.remove(child, own[0]); tell("endTransition", group, child, APPEARING); });
    fades.put(child, own[0]);
    rest(own[0]);
    tell("startTransition", group, child, APPEARING);
    vm.call(own[0], "start", "()V");
  }
  private void disappear(Group group, View child, Runnable after) {
    stop(fades, child);
    float alpha = child instanceof Widget w ? w.alphaF : 1;
    Obj[] own = new Obj[1];
    own[0] = run(animators[DISAPPEARING], child, DISAPPEARING, delays[DISAPPEARING], () -> {
      fades.remove(child, own[0]);
      if (child instanceof Widget w) w.setAlpha(alpha);
      after.run();
      tell("endTransition", group, child, DISAPPEARING);
    });
    fades.put(child, own[0]);
    tell("startTransition", group, child, DISAPPEARING);
    vm.call(own[0], "start", "()V");
  }

  void adding(Group group, View child) { capture(group, CHANGE_APPEARING); appear(group, child); }
  void removing(Group group, View child) {
    capture(group, CHANGE_DISAPPEARING);
    if (before != null) before.remove(child);
    if (!isTransitionTypeEnabled(DISAPPEARING) || animators[DISAPPEARING] == null || !group.attached || child.visibility != 0) return;
    group.startViewTransition(child);
    disappear(group, child, () -> group.left(child));
  }
  void visibility(Group group, Widget child, int old, int now) {
    if (now == 0) { if (old == 8) capture(group, CHANGE_APPEARING); child.fading = false; appear(group, child); return; }
    if (old != 0) return;
    if (now == 8) capture(group, CHANGE_DISAPPEARING);
    if (before != null) before.remove(child);
    if (!isTransitionTypeEnabled(DISAPPEARING) || animators[DISAPPEARING] == null || !group.attached) return;
    child.fading = true;
    disappear(group, child, () -> { child.fading = false; group.invalidate(); });
  }

  /** The group has its new layout: move every child that changed from where it was. */
  void laidOut(Group group) {
    Map<Widget, int[]> old = before, outer = around;
    before = around = null;
    if (old == null) return;
    long[] stagger = {0};
    move(group, old, group, change, animators[change], stagger);
    // The groups around it grow and shrink with it, unless the app wants only the children moved.
    if (outer != null) move(group, outer, null, change, moving, stagger);
  }
  private void move(Group group, Map<Widget, int[]> old, Group in, int type, Obj animator, long[] stagger) {
    for (var e : old.entrySet()) {
      Widget w = e.getKey();
      int[] a = e.getValue();
      int l = w.l, t = w.t, r = w.r, b = w.b;
      if (in != null && w.parent != in || a[0] == l && a[1] == t && a[2] == r && a[3] == b) continue;
      stop(moves, w);
      Obj[] own = new Obj[1];
      own[0] = run(animator, w, type, delays[type] + stagger[0], () -> {
        moves.remove(w, own[0]);
        tell("endTransition", group, w, type);
        if (moves.isEmpty() && held) { held = false; group.vRequestLayout(); }
      });
      stagger[0] += staggers[type];
      w.edges(a[0], a[1], a[2], a[3]);
      vm.call(own[0], "setupStartValues", "()V");
      w.edges(l, t, r, b);
      vm.call(own[0], "setupEndValues", "()V");
      if (own[0].data instanceof Animators.Value v) v.ready = true;
      moves.put(w, own[0]);
      rest(own[0]);
      tell("startTransition", group, w, type);
      vm.call(own[0], "start", "()V");
    }
  }

  // ---- layout animations ----

  /** android.view.animation.LayoutAnimationController and its grid form. */
  static final class Controller implements Hosts.Attached {
    private final Vm vm;
    private final Obj peer;
    private Obj animation, interpolator;
    private float delay = .5f, column, row;
    private int order, direction;
    private boolean grid;
    Controller(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; grid = peer.type.contains("Grid"); }
    @Override public Obj peer() { return peer; }
    void init(Obj animation) { this.animation = animation; }
    void init(Obj animation, float delay) { this.animation = animation; this.delay = delay; }
    void init(Obj animation, float column, float row) { this.animation = animation; this.column = column; this.row = row; grid = true; }
    @Hosts.Sig("(Landroid/content/Context;") void init(Obj context, Obj set) { read(new Attrs(vm, context, set, 0, 0), context); }
    void read(Attrs a, Obj context) {
      delay = a.fraction(A.delay, 0);
      order = a.i(A.animationOrder, 0);
      column = a.fraction(A.columnDelay, 0);
      row = a.fraction(A.rowDelay, 0);
      direction = a.i(A.direction, 0);
      int id = a.res(A.animation, 0), curve = a.res(A.interpolator, 0);
      if (id != 0) animation = Animations.load(vm, context, id);
      if (curve != 0) interpolator = Interpolators.load(vm, context, curve);
    }
    float getDelay() { return delay; }
    void setDelay(float v) { delay = v; }
    int getOrder() { return order; }
    void setOrder(int v) { order = v; }
    Obj getAnimation() { return animation; }
    void setAnimation(Obj v) { animation = v; }
    void setAnimation(Obj context, int id) { animation = Animations.load(vm, context, id); }
    Obj getInterpolator() { return interpolator; }
    void setInterpolator(Obj v) { interpolator = v; }
    void setInterpolator(Obj context, int id) { interpolator = Interpolators.load(vm, context, id); }
    float getColumnDelay() { return column; }
    void setColumnDelay(float v) { column = v; }
    float getRowDelay() { return row; }
    void setRowDelay(float v) { row = v; }
    int getDirection() { return direction; }
    void setDirection(int v) { direction = v; }

    void start(Group group) {
      List<Widget> all = new ArrayList<>();
      for (View c : group.children) if (c instanceof Widget w && w.visibility == 0) all.add(w);
      int n = all.size(), columns = 0;
      if (n == 0 || animation == null) return;
      while (columns < n && all.get(columns).t == all.get(0).t) columns++;
      long length = ((Animations.View) animation.data).getDuration();
      java.util.Random random = new java.util.Random(n);
      float most = grid ? (columns * column + (n + columns - 1) / columns * row) * length : n * delay * length;
      for (int i = 0; i < n; i++) {
        int place = order == 1 ? n - 1 - i : order == 2 ? random.nextInt(n) : i;
        float wait = grid ? (place % columns * column + place / columns * row) * length : place * delay * length;
        if (interpolator != null && most > 0) wait = Interpolators.at(vm, interpolator, wait / most) * most;
        Obj copy = (Obj) vm.call(animation, "clone", "()Landroid/view/animation/Animation;");
        Animations.View a = (Animations.View) copy.data;
        a.offset += (long) wait;
        a.fillBefore = true;
        all.get(i).startAnimation(copy);
      }
    }
  }

  static Obj controller(Vm vm, Obj context, int id) {
    Layouts.Tag tag = Layouts.read(vm, id);
    boolean grid = tag.name().equals("gridLayoutAnimation");
    if (!grid && !tag.name().equals("layoutAnimation")) throw new Vm.Thrown(new RuntimeException("Unknown layout animation name: " + tag.name()));
    Obj peer = vm.allocate(grid ? "Landroid/view/animation/GridLayoutAnimationController;" : "Landroid/view/animation/LayoutAnimationController;");
    Controller c = new Controller(vm, peer);
    peer.data = c;
    c.read(Attrs.tag(vm, context, tag), context);
    return peer;
  }
  static void start(Group group) { ((Controller) ((Obj) group.getLayoutAnimation()).data).start(group); }
}
