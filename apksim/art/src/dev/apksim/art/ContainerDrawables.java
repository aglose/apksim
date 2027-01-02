package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.List;

/** Drawables that show one of several children: by state, by level or in turn. */
abstract class ContainerDrawables extends Drawables {
  private static final String ANIMATABLE = "Landroid/graphics/drawable/Animatable;";
  final List<Obj> children = new ArrayList<>();
  Obj current;
  private int shown = -1;
  private boolean constant, variable;
  private int enter, exit;
  private Obj leaving;
  private long since;

  @Override void nextFrame() {
    long passed = vm.framework.now() - since;
    if (leaving != null && passed < exit) {
      nextFrame(leaving);
      animate();
    }
    if (current != null && since > 0 && passed < enter) animate();
    nextFrame(current);
  }

  @Override void draw(GuestCanvas c) {
    long passed = vm.framework.now() - since;
    if (leaving != null) {
      if (passed < exit) {
        vm.call(leaving, "setAlpha", "(I)V", (int) (alpha * (exit - passed) / exit));
        draw(vm, leaving, c);
        vm.call(leaving, "setAlpha", "(I)V", alpha);
        animate();
      } else leaving = null;
    }
    if (current == null) return;
    if (enter > 0 && passed < enter && since > 0) {
      vm.call(current, "setAlpha", "(I)V", (int) (alpha * passed / enter));
      draw(vm, current, c);
      vm.call(current, "setAlpha", "(I)V", alpha);
      animate();
    } else draw(vm, current, c);
  }

  /** Show a child by index, or nothing. True when that changed. */
  final boolean select(int index) {
    if (index == shown && (index < 0 || current == children.get(index))) return false;
    if (exit > 0 && current != null) leaving = current;
    shown = index;
    show(index < 0 || index >= children.size() ? null : children.get(index));
    if (enter > 0 || exit > 0) since = vm.framework.now();
    return true;
  }

  final void show(Obj d) {
    current = d;
    if (d != null) {
      state(vm, d, states);
      level(vm, d, level);
      vm.call(d, "setLayoutDirection", "(I)Z", direction);
      if (right > left || bottom > top) bounds(vm, d, rect());
      vm.call(d, "setVisible", "(ZZ)Z", visible ? 1 : 0, 1);
    }
    invalidate();
  }

  void add(Obj d) {
    children.add(d);
    if (d == null) return;
    vm.call(d, "setCallback", "(" + CALLBACK + ")V", peer);
    if (tint != null) vm.call(d, "setTintList", "(" + Colors.LIST + ")V", tint);
    if (filter != null) vm.call(d, "setColorFilter", "(Landroid/graphics/ColorFilter;)V", filter);
    if (alpha != 255) vm.call(d, "setAlpha", "(I)V", alpha);
  }

  private int largest(boolean across) {
    int size = -1;
    for (Obj d : children) if (d != null) size = Math.max(size, across ? width(vm, d) : height(vm, d));
    return size;
  }
  @Override int width() { return constant ? largest(true) : current == null ? -1 : width(vm, current); }
  @Override int height() { return constant ? largest(false) : current == null ? -1 : height(vm, current); }
  @Override int[] padding() {
    if (variable) return current == null ? null : padding(vm, current);
    int[] most = null;
    for (Obj d : children) {
      int[] p = d == null ? null : padding(vm, d);
      if (p == null) continue;
      if (most == null) most = new int[4];
      for (int i = 0; i < 4; i++) most[i] = Math.max(most[i], p[i]);
    }
    return most;
  }
  @Override boolean stateful() {
    for (Obj d : children) if (d != null && stateful(vm, d)) return true;
    return false;
  }
  @Override boolean onState(int[] now) { return current != null && state(vm, current, now); }
  @Override boolean onLevel(int now) { return current != null && level(vm, current, now); }
  @Override void onBounds() { if (current != null) bounds(vm, current, rect()); if (leaving != null) bounds(vm, leaving, rect()); }
  @Override boolean onDirection(int now) { return current != null && (int) vm.call(current, "setLayoutDirection", "(I)Z", now) != 0; }
  @Override void onVisible(boolean restart) { if (current != null) vm.call(current, "setVisible", "(ZZ)Z", visible ? 1 : 0, restart ? 1 : 0); }
  @Override int opacity() { return current == null ? -2 : (int) vm.call(current, "getOpacity", "()I"); }
  @Override void outline(Obj out) { if (current != null) vm.call(current, "getOutline", "(" + Paths.OUTLINE + ")V", out); }
  @Override void setAlpha(int a) { alpha = a; for (Obj d : children) if (d != null) vm.call(d, "setAlpha", "(I)V", a); }
  @Override void setFilter(Obj f) { filter = f; for (Obj d : children) if (d != null) vm.call(d, "setColorFilter", "(Landroid/graphics/ColorFilter;)V", f); }
  @Override void setTint(Obj list) { tint = list; for (Obj d : children) if (d != null) vm.call(d, "setTintList", "(" + Colors.LIST + ")V", list); }
  @Override void setTintMode(Blend mode) {
    tintMode = mode;
    Object constant = vm.framework.graphics.constant("Landroid/graphics/BlendMode;", mode.name());
    for (Obj d : children) if (d != null) vm.call(d, "setTintBlendMode", "(Landroid/graphics/BlendMode;)V", constant);
  }
  @Override void hotspot(float x, float y) { if (current != null) vm.call(current, "setHotspot", "(FF)V", Gfx.bits(x), Gfx.bits(y)); }
  @Override void jump() {
    leaving = null;
    since = 0;
    if (current != null) vm.call(current, "jumpToCurrentState", "()V");
  }

  @Override boolean shares() {
    for (Obj d : children) if (!shares(vm, d)) return false;
    return true;
  }
  abstract ContainerDrawables fresh();
  @Override Drawables copy() {
    ContainerDrawables c = fresh();
    c.like(this);
    c.peer = new Obj(peer.type);
    c.peer.data = c;
    c.constant = constant;
    c.variable = variable;
    c.enter = enter;
    c.exit = exit;
    c.tint = null;
    c.filter = null;
    c.alpha = 255;
    for (Obj d : children) c.add(another(vm, d));
    c.like(this);
    c.settle();
    return c;
  }
  /** Choose the first child of a new instance. */
  void settle() {}

  final void sizes(DrawableXml xml) {
    constant = xml.flag("constantSize", false);
    variable = xml.flag("variablePadding", false);
    enter = xml.whole("enterFadeDuration", 0);
    exit = xml.whole("exitFadeDuration", 0);
  }

  @Override Object call(String name, String method, Object[] a) {
    switch (name) {
      case "getCurrent" -> { return current == null ? null : vm.call(current, "getCurrent", "()" + BASE); }
      case "selectDrawable" -> { return select((int) a[0]) ? 1 : 0; }
      case "setEnterFadeDuration" -> enter = (int) a[0];
      case "setExitFadeDuration" -> exit = (int) a[0];
      default -> { return Platform.MISSING; }
    }
    return null;
  }

  // ---- StateListDrawable ----

  static class States extends ContainerDrawables {
    final List<int[]> sets = new ArrayList<>();

    final int match(int[] now) {
      for (int i = 0; i < sets.size(); i++) if (Colors.matches(sets.get(i), now)) return i;
      return -1;
    }
    @Override boolean stateful() { return true; }
    @Override boolean onState(int[] now) {
      int index = match(now);
      boolean changed = select(index);
      return super.onState(now) || changed;
    }
    final void state(int[] set, Obj d) {
      sets.add(set);
      add(d);
      int index = match(states);
      if (index == children.size() - 1) select(index); // in case the new entry is the one for the present state
    }
    @Override ContainerDrawables fresh() {
      States s = new States();
      s.sets.addAll(sets);
      return s;
    }
    @Override void settle() { select(match(states)); }
    @Override void inflate(DrawableXml xml) {
      sizes(xml);
      for (DrawableXml item : xml.children()) if (item.name().equals("item")) {
        Obj d = item.content();
        if (d == null) throw new Vm.Thrown(new RuntimeException("<item> tag requires a 'drawable' attribute or child tag defining a drawable"));
        state(item.states(), d);
      }
      xml.common(this);
    }
    @Override Object call(String name, String method, Object[] a) {
      switch (name) {
        case "addState" -> state(((int[]) a[0]).clone(), (Obj) a[1]);
        case "getStateCount" -> { return sets.size(); }
        case "getStateSet" -> { return sets.get((int) a[0]).clone(); }
        case "getStateDrawable" -> { return children.get((int) a[0]); }
        case "getStateDrawableIndex", "findStateDrawableIndex" -> { return match((int[]) a[0]); }
        default -> { return super.call(name, method, a); }
      }
      return null;
    }
  }

  // ---- AnimatedStateListDrawable ----

  static final class Animated extends States {
    private record Turn(int from, int to, Obj d, boolean reversible) {}
    private final List<Integer> ids = new ArrayList<>();
    private final List<Turn> turns = new ArrayList<>();
    private int at = -1, run;

    private int id(int index) { return index < 0 || index >= ids.size() ? 0 : ids.get(index); }

    @Override boolean onState(int[] now) {
      int index = match(now);
      if (index == at) return super.onState(now);
      int from = at;
      at = index;
      int mine = ++run;
      if (from >= 0 && index >= 0) for (Turn t : turns) {
        boolean back = t.reversible && t.from == id(index) && t.to == id(from);
        if (!back && (t.from != id(from) || t.to != id(index))) continue;
        select(index);
        Drawables host = (Drawables) t.d.data;
        // The motion plays in place of the new state's picture and then gives way to it.
        show(t.d);
        long length;
        if (host instanceof Frames frames) length = frames.play(back);
        else if (host instanceof VectorDrawables.Animated vector) length = vector.play(back);
        else break;
        vm.framework.graphics.later(length, () -> { if (mine == run) show(children.get(index)); });
        return true;
      }
      return super.onState(now);
    }
    @Override void jump() {
      run++;
      if (at >= 0) show(children.get(at));
      super.jump();
    }
    @Override ContainerDrawables fresh() {
      Animated d = new Animated();
      d.sets.addAll(sets);
      d.ids.addAll(ids);
      for (Turn t : turns) d.turns.add(new Turn(t.from, t.to, another(vm, t.d), t.reversible));
      return d;
    }
    @Override void settle() { super.settle(); at = match(states); }
    @Override void inflate(DrawableXml xml) {
      sizes(xml);
      for (DrawableXml item : xml.children()) switch (item.name()) {
        case "item" -> {
          ids.add(item.identity() == -1 ? 0 : item.identity());
          state(item.states(), item.content());
        }
        case "transition" -> turn(item.tag.attrs().ref("fromId", 0), item.tag.attrs().ref("toId", 0), item.content(), item.flag("reversible", false));
        default -> throw new UnsupportedOperationException("<animated-selector> with <" + item.name() + ">");
      }
      at = match(states);
      xml.common(this);
    }
    private void turn(int from, int to, Obj d, boolean reversible) {
      vm.call(d, "setCallback", "(" + CALLBACK + ")V", peer);
      turns.add(new Turn(from, to, d, reversible));
    }
    @Override Object call(String name, String method, Object[] a) {
      switch (name) {
        case "addState" -> {
          ids.add(a.length > 2 ? (int) a[2] : 0);
          state(((int[]) a[0]).clone(), (Obj) a[1]);
          at = match(states);
        }
        case "addTransition" -> turn((int) a[0], (int) a[1], (Obj) a[2], (int) a[3] != 0);
        default -> { return super.call(name, method, a); }
      }
      return null;
    }
  }

  // ---- LevelListDrawable ----

  static final class Levels extends ContainerDrawables {
    private record Range(int low, int high) {}
    private final List<Range> ranges = new ArrayList<>();
    private int match(int level) {
      for (int i = 0; i < ranges.size(); i++) if (level >= ranges.get(i).low && level <= ranges.get(i).high) return i;
      return -1;
    }
    @Override boolean onLevel(int now) { return select(match(now)) || super.onLevel(now); }
    @Override ContainerDrawables fresh() {
      Levels l = new Levels();
      l.ranges.addAll(ranges);
      return l;
    }
    @Override void settle() { select(match(level)); }
    private void level(int low, int high, Obj d) {
      if (d == null) return;
      ranges.add(new Range(low, high));
      add(d);
      select(match(level));
    }
    @Override void inflate(DrawableXml xml) {
      sizes(xml);
      for (DrawableXml item : xml.children()) {
        if (!item.has("maxLevel")) throw new Vm.Thrown(new RuntimeException("<item> tag requires a 'maxLevel' attribute"));
        level(item.whole("minLevel", 0), item.whole("maxLevel", 0), item.content());
      }
      xml.common(this);
    }
    @Override Object call(String name, String method, Object[] a) {
      if (!name.equals("addLevel")) return super.call(name, method, a);
      level((int) a[0], (int) a[1], (Obj) a[2]);
      return null;
    }
  }

  // ---- the platform's own list of a moving and a still picture, for devices with animations on or off ----

  static final class Scaled extends ContainerDrawables {
    private boolean moves(Obj d) { return vm.isInstance(d, ANIMATABLE); }
    @Override ContainerDrawables fresh() { return new Scaled(); }
    @Override void settle() {
      int first = -1;
      for (int i = children.size() - 1; i >= 0; i--) if (moves(children.get(i))) first = i;
      select(first < 0 && !children.isEmpty() ? 0 : first); // animations are always on here
    }
    @Override void inflate(DrawableXml xml) {
      sizes(xml);
      for (DrawableXml item : xml.children()) if (item.name().equals("item")) add(item.content());
      settle();
      xml.common(this);
    }
    @Override Object call(String name, String method, Object[] a) {
      switch (name) {
        case "start", "stop" -> { if (current != null && moves(current)) vm.call(current, name, "()V"); }
        case "isRunning" -> { return current != null && moves(current) ? vm.call(current, name, "()Z") : 0; }
        default -> { return super.call(name, method, a); }
      }
      return null;
    }
  }

  // ---- AnimationDrawable ----

  static final class Frames extends ContainerDrawables {
    private final List<Integer> times = new ArrayList<>();
    private boolean once, running;
    private int frame, run;

    /** From the first frame, or the last one backwards. The length of one pass in milliseconds. */
    long play(boolean backwards) {
      int total = 0;
      for (int t : times) total += t;
      running = true;
      step(++run, backwards ? children.size() - 1 : 0, backwards ? -1 : 1);
      return total;
    }
    private void step(int mine, int index, int by) {
      if (mine != run || !running || children.isEmpty()) return;
      frame = index;
      select(index);
      int next = index + by;
      if (next < 0 || next >= children.size()) {
        if (once || by < 0) { running = false; return; }
        next = 0;
      }
      int then = next;
      vm.framework.graphics.later(Math.max(1, times.get(index)), () -> step(mine, then, by));
    }
    @Override void onVisible(boolean restart) {
      super.onVisible(restart);
      if (!visible) { run++; }
      else if (running) step(++run, restart ? 0 : frame, 1);
    }
    @Override ContainerDrawables fresh() {
      Frames f = new Frames();
      f.times.addAll(times);
      f.once = once;
      return f;
    }
    @Override void settle() { if (!children.isEmpty()) select(0); }
    private void frame(Obj d, int time) {
      times.add(time);
      add(d);
      if (children.size() == 1) select(0);
    }
    @Override void inflate(DrawableXml xml) {
      sizes(xml);
      once = xml.flag("oneshot", false);
      for (DrawableXml item : xml.children()) {
        if (!item.has("duration")) throw new Vm.Thrown(new RuntimeException("<item> tag requires a 'duration' attribute"));
        frame(item.content(), item.whole("duration", 0));
      }
      xml.common(this);
    }
    @Override Object call(String name, String method, Object[] a) {
      switch (name) {
        case "start" -> { if (!running) play(false); }
        case "stop" -> { running = false; run++; }
        case "isRunning" -> { return running ? 1 : 0; }
        case "run" -> step(++run, (frame + 1) % Math.max(1, children.size()), 1);
        case "getNumberOfFrames" -> { return children.size(); }
        case "getFrame" -> { return children.get((int) a[0]); }
        case "getDuration" -> { return times.get((int) a[0]); }
        case "isOneShot" -> { return once ? 1 : 0; }
        case "setOneShot" -> once = (int) a[0] != 0;
        case "addFrame" -> frame((Obj) a[0], (int) a[1]);
        default -> { return super.call(name, method, a); }
      }
      return null;
    }
  }
}
