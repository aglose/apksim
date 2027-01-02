package android.transition;

import android.animation.Animator;
import android.animation.AnimatorListenerAdapter;
import android.animation.TimeInterpolator;
import android.content.Context;
import android.content.res.TypedArray;
import android.graphics.Path;
import android.graphics.Rect;
import android.util.AttributeSet;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowId;
import android.view.animation.AnimationUtils;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.IdentityHashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;

/** Notes the views of a scene before and after a change, and animates from one to the other. */
public abstract class Transition implements Cloneable {
  public interface TransitionListener {
    void onTransitionStart(Transition transition);
    void onTransitionEnd(Transition transition);
    void onTransitionCancel(Transition transition);
    void onTransitionPause(Transition transition);
    void onTransitionResume(Transition transition);
  }
  public abstract static class EpicenterCallback { public abstract Rect onGetEpicenter(Transition transition); }

  public static final int MATCH_INSTANCE = 1, MATCH_NAME = 2, MATCH_ID = 3, MATCH_ITEM_ID = 4;
  private static final PathMotion STRAIGHT = new PathMotion() {
    @Override public Path getPath(float x1, float y1, float x2, float y2) { Path p = new Path(); p.moveTo(x1, y1); p.lineTo(x2, y2); return p; }
  };

  /** What one animator that runs now is about, so that a later transition of the same view can take over from it. */
  private static final class Run {
    View view;
    String name;
    TransitionValues values;
    WindowId window;
    Transition transition;
  }
  private static final Map<Animator, Run> RUNNING = new LinkedHashMap<>();

  private final String name = getClass().getName();
  long delay = -1, duration = -1;
  TimeInterpolator interpolator;
  ArrayList<Integer> ids = new ArrayList<>();
  ArrayList<View> views = new ArrayList<>();
  ArrayList<String> names = new ArrayList<>();
  ArrayList<Class<?>> types = new ArrayList<>();
  private ArrayList<Object> without = new ArrayList<>(), withoutChildren = new ArrayList<>();
  private int[] order = {MATCH_NAME, MATCH_INSTANCE, MATCH_ID, MATCH_ITEM_ID};
  TransitionSet parent;
  private PathMotion motion = STRAIGHT;
  TransitionPropagation propagation;
  EpicenterCallback epicenter;
  boolean canRemoveViews;
  private ArrayList<TransitionListener> listeners;
  // one run
  private IdentityHashMap<View, TransitionValues> starts = new IdentityHashMap<>(), ends = new IdentityHashMap<>();
  private ArrayList<View> startViews = new ArrayList<>(), endViews = new ArrayList<>();
  private ArrayList<TransitionValues> startList, endList;
  private ArrayList<Animator> made = new ArrayList<>(), current = new ArrayList<>();
  private int runs;
  private boolean paused, ended;

  public Transition() {}
  public Transition(Context context, AttributeSet attrs) {
    int[] in = ArcMotion.sorted(new int[] {android.R.attr.duration, android.R.attr.startDelay, android.R.attr.interpolator, android.R.attr.matchOrder});
    TypedArray a = context.obtainStyledAttributes(attrs, in);
    long time = a.getInt(Arrays.binarySearch(in, android.R.attr.duration), -1), wait = a.getInt(Arrays.binarySearch(in, android.R.attr.startDelay), -1);
    if (time >= 0) setDuration(time);
    if (wait > 0) setStartDelay(wait);
    int curve = a.getResourceId(Arrays.binarySearch(in, android.R.attr.interpolator), 0);
    if (curve > 0) setInterpolator(AnimationUtils.loadInterpolator(context, curve));
    String match = a.getString(Arrays.binarySearch(in, android.R.attr.matchOrder));
    if (match != null) {
      String[] parts = match.split(",");
      int[] all = new int[parts.length];
      int n = 0;
      for (String p : parts) {
        String s = p.trim();
        if (s.isEmpty()) continue;
        int i = Arrays.asList("instance", "name", "id", "itemid").indexOf(s.toLowerCase(java.util.Locale.ROOT));
        if (i < 0) throw new android.view.InflateException("Unknown match type in matchOrder: '" + s + "'");
        all[n++] = i + 1;
      }
      setMatchOrder(Arrays.copyOf(all, n));
    }
    a.recycle();
  }

  public abstract void captureStartValues(TransitionValues values);
  public abstract void captureEndValues(TransitionValues values);
  public Animator createAnimator(ViewGroup sceneRoot, TransitionValues startValues, TransitionValues endValues) { return null; }
  public String[] getTransitionProperties() { return null; }

  public Transition setDuration(long v) { duration = v; return this; }
  public long getDuration() { return duration; }
  public Transition setStartDelay(long v) { delay = v; return this; }
  public long getStartDelay() { return delay; }
  public Transition setInterpolator(TimeInterpolator v) { interpolator = v; return this; }
  public TimeInterpolator getInterpolator() { return interpolator; }
  public void setPathMotion(PathMotion v) { motion = v == null ? STRAIGHT : v; }
  public PathMotion getPathMotion() { return motion; }
  public void setEpicenterCallback(EpicenterCallback v) { epicenter = v; }
  public EpicenterCallback getEpicenterCallback() { return epicenter; }
  public Rect getEpicenter() { return epicenter == null ? null : epicenter.onGetEpicenter(this); }
  public void setPropagation(TransitionPropagation v) { propagation = v; }
  public TransitionPropagation getPropagation() { return propagation; }
  public String getName() { return name; }
  void setCanRemoveViews(boolean v) { canRemoveViews = v; }
  public void setMatchOrder(int... matches) {
    if (matches == null || matches.length == 0) { order = new int[] {MATCH_NAME, MATCH_INSTANCE, MATCH_ID, MATCH_ITEM_ID}; return; }
    for (int i = 0; i < matches.length; i++) {
      if (matches[i] < 1 || matches[i] > 4) throw new IllegalArgumentException("matches contains invalid value");
      for (int j = 0; j < i; j++) if (matches[j] == matches[i]) throw new IllegalArgumentException("matches contains a duplicate value");
    }
    order = matches.clone();
  }

  public Transition addTarget(int id) { if (id > 0) ids.add(id); return this; }
  public Transition addTarget(String name) { if (name != null) names.add(name); return this; }
  public Transition addTarget(Class type) { if (type != null) types.add(type); return this; }
  public Transition addTarget(View view) { views.add(view); return this; }
  public Transition removeTarget(int id) { if (id > 0) ids.remove((Integer) id); return this; }
  public Transition removeTarget(String name) { names.remove(name); return this; }
  public Transition removeTarget(View view) { views.remove(view); return this; }
  public Transition removeTarget(Class type) { types.remove(type); return this; }
  public List<Integer> getTargetIds() { return ids; }
  public List<View> getTargets() { return views; }
  public List<String> getTargetNames() { return names.isEmpty() ? null : names; }
  public List<Class> getTargetTypes() { return types.isEmpty() ? null : new ArrayList<Class>(types); }
  private static void keep(ArrayList<Object> in, Object what, boolean on) { in.remove(what); if (on) in.add(what); }
  public Transition excludeTarget(int id, boolean on) { if (id >= 0) keep(without, id, on); return this; }
  public Transition excludeTarget(String name, boolean on) { keep(without, name, on); return this; }
  public Transition excludeTarget(View v, boolean on) { keep(without, v, on); return this; }
  public Transition excludeTarget(Class type, boolean on) { keep(without, type, on); return this; }
  public Transition excludeChildren(int id, boolean on) { if (id >= 0) keep(withoutChildren, id, on); return this; }
  public Transition excludeChildren(View v, boolean on) { keep(withoutChildren, v, on); return this; }
  public Transition excludeChildren(Class type, boolean on) { keep(withoutChildren, type, on); return this; }
  private static boolean among(ArrayList<Object> all, View v) {
    for (Object o : all) {
      if (o instanceof Integer ? v.getId() == (Integer) o : o instanceof String ? o.equals(v.getTransitionName()) : o instanceof Class ? ((Class<?>) o).isInstance(v) : o == v) return true;
    }
    return false;
  }
  public boolean isValidTarget(View v) {
    if (v == null || among(without, v)) return false;
    if (ids.isEmpty() && views.isEmpty() && names.isEmpty() && types.isEmpty()) return true;
    if (ids.contains(v.getId()) || views.contains(v) || names.contains(v.getTransitionName())) return true;
    for (Class<?> t : types) if (t.isInstance(v)) return true;
    return false;
  }

  public Transition addListener(TransitionListener l) { if (listeners == null) listeners = new ArrayList<>(); listeners.add(l); return this; }
  public Transition removeListener(TransitionListener l) {
    if (listeners != null) { listeners.remove(l); if (listeners.isEmpty()) listeners = null; }
    return this;
  }
  private interface Tell { void to(TransitionListener l); }
  private void tell(Tell what) { if (listeners != null) for (TransitionListener l : new ArrayList<>(listeners)) what.to(l); }

  // ---- noting ----

  void captureValues(ViewGroup root, boolean start) {
    clearValues(start);
    if ((!ids.isEmpty() || !views.isEmpty()) && names.isEmpty() && types.isEmpty()) {
      for (int id : ids) note(root.findViewById(id), start);
      for (View v : views) note(v, start);
    } else hierarchy(root, start);
  }
  private void note(View v, boolean start) {
    if (v == null) return;
    TransitionValues values = new TransitionValues(v);
    if (start) captureStartValues(values); else captureEndValues(values);
    values.takers.add(this);
    capturePropagationValues(values);
    if ((start ? starts : ends).put(v, values) == null) (start ? startViews : endViews).add(v);
  }
  private void hierarchy(View v, boolean start) {
    if (v == null || among(without, v)) return;
    if (v.getParent() instanceof ViewGroup) note(v, start);
    if (!(v instanceof ViewGroup) || among(withoutChildren, v)) return;
    ViewGroup g = (ViewGroup) v;
    for (int i = 0; i < g.getChildCount(); i++) hierarchy(g.getChildAt(i), start);
  }
  void capturePropagationValues(TransitionValues v) {
    if (propagation == null || v.values.isEmpty()) return;
    String[] wanted = propagation.getPropagationProperties();
    if (wanted == null) return;
    for (String s : wanted) if (!v.values.containsKey(s)) { propagation.captureValues(v); return; }
  }
  void clearValues(boolean start) { (start ? starts : ends).clear(); (start ? startViews : endViews).clear(); }

  public TransitionValues getTransitionValues(View v, boolean start) { return parent != null ? parent.getTransitionValues(v, start) : (start ? starts : ends).get(v); }
  /** What the view at one end became at the other. */
  TransitionValues matched(View v, boolean inStart) {
    if (parent != null) return parent.matched(v, inStart);
    ArrayList<TransitionValues> from = inStart ? startList : endList, to = inStart ? endList : startList;
    if (from == null) return null;
    for (int i = 0; i < from.size(); i++) {
      TransitionValues t = from.get(i);
      if (t == null) return null;
      if (t.view == v) return to.get(i);
    }
    return null;
  }
  private static View only(ArrayList<View> all, Object key, boolean byName) {
    View found = null;
    for (View v : all) if (byName ? key.equals(v.getTransitionName()) : key.equals(v.getId())) { if (found != null) return null; found = v; }
    return found;
  }
  private void match() {
    startList = new ArrayList<>();
    endList = new ArrayList<>();
    ArrayList<View> from = new ArrayList<>(startViews), to = new ArrayList<>(endViews);
    for (int how : order) for (View v : new ArrayList<>(from)) {
      if (!isValidTarget(v)) continue;
      View other = null;
      if (how == MATCH_INSTANCE) other = to.contains(v) ? v : null;
      else if (how == MATCH_NAME) other = v.getTransitionName() == null || only(startViews, v.getTransitionName(), true) != v ? null : only(endViews, v.getTransitionName(), true);
      else if (how == MATCH_ID) other = v.getId() == View.NO_ID || only(startViews, v.getId(), false) != v ? null : only(endViews, v.getId(), false);
      else other = item(v, to);
      if (other == null || !to.contains(other) || !isValidTarget(other)) continue;
      startList.add(starts.get(v));
      endList.add(ends.get(other));
      from.remove(v);
      to.remove(other);
    }
    for (View v : from) if (isValidTarget(v)) { startList.add(starts.get(v)); endList.add(null); }
    for (View v : to) if (isValidTarget(v)) { endList.add(ends.get(v)); startList.add(null); }
  }
  /** The row with the same stable id. */
  private static View item(View v, ArrayList<View> among) {
    long id = stable(v);
    if (id == Long.MIN_VALUE) return null;
    for (View other : among) if (stable(other) == id) return other;
    return null;
  }
  private static long stable(View v) {
    if (!(v.getParent() instanceof android.widget.ListView)) return Long.MIN_VALUE;
    android.widget.ListView list = (android.widget.ListView) v.getParent();
    if (list.getAdapter() == null || !list.getAdapter().hasStableIds()) return Long.MIN_VALUE;
    int at = list.getPositionForView(v);
    return at < 0 ? Long.MIN_VALUE : list.getItemIdAtPosition(at);
  }

  // ---- running ----

  public boolean isTransitionRequired(TransitionValues start, TransitionValues end) {
    if (start == null || end == null) return false;
    String[] keys = getTransitionProperties();
    if (keys != null) { for (String k : keys) if (differs(start, end, k)) return true; return false; }
    for (String k : start.values.keySet()) if (differs(start, end, k)) return true;
    return false;
  }
  private static boolean differs(TransitionValues a, TransitionValues b, String key) {
    if (a.values.containsKey(key) != b.values.containsKey(key)) return false;
    return !Objects.equals(a.values.get(key), b.values.get(key));
  }

  void playTransition(ViewGroup root) {
    match();
    WindowId window = root.getWindowId();
    for (Map.Entry<Animator, Run> e : new ArrayList<>(RUNNING.entrySet())) {
      Animator a = e.getKey();
      Run old = e.getValue();
      if (old.view == null || !Objects.equals(old.window, window)) continue;
      TransitionValues start = getTransitionValues(old.view, true), end = matched(old.view, true);
      if (start == null && end == null) end = ends.get(old.view);
      if ((start != null || end != null) && old.transition.isTransitionRequired(old.values, end)) {
        if (a.isRunning() || a.isStarted()) a.cancel(); else RUNNING.remove(a);
      }
    }
    createAnimators(root, startList, endList);
    runAnimators();
  }
  void createAnimators(ViewGroup root, ArrayList<TransitionValues> from, ArrayList<TransitionValues> to) {
    long least = Long.MAX_VALUE;
    int first = made.size();
    ArrayList<Long> delays = new ArrayList<>();
    for (int i = 0; i < from.size(); i++) {
      TransitionValues start = from.get(i), end = to.get(i);
      if (start != null && !start.takers.contains(this)) start = null;
      if (end != null && !end.takers.contains(this)) end = null;
      if (start == null && end == null || start != null && end != null && !isTransitionRequired(start, end)) continue;
      Animator a = createAnimator(root, start, end);
      if (a == null) continue;
      View view = end != null ? end.view : start.view;
      TransitionValues about = end != null ? new TransitionValues(view) : start;
      String[] keys = getTransitionProperties();
      if (end != null && keys != null && keys.length > 0) {
        for (String k : keys) about.values.put(k, end.values.get(k));
        boolean same = false; // one that goes there already goes on
        for (Run r : RUNNING.values()) if (r.values != null && r.view == view && r.name.equals(name) && r.values.equals(about)) same = true;
        if (same) continue;
      }
      if (propagation != null) {
        long wait = propagation.getStartDelay(root, this, start, end);
        delays.add(wait);
        least = Math.min(least, wait);
      }
      Run r = new Run();
      r.view = view;
      r.name = name;
      r.values = about;
      r.window = root.getWindowId();
      r.transition = this;
      RUNNING.put(a, r);
      made.add(a);
    }
    for (int i = 0; i < delays.size(); i++) { Animator a = made.get(first + i); a.setStartDelay(delays.get(i) - least + a.getStartDelay()); }
  }
  protected void runAnimators() {
    start();
    for (Animator a : new ArrayList<>(made)) {
      if (!RUNNING.containsKey(a)) continue;
      start();
      a.addListener(new AnimatorListenerAdapter() {
        @Override public void onAnimationStart(Animator x) { current.add(x); }
        @Override public void onAnimationEnd(Animator x) { RUNNING.remove(x); current.remove(x); }
      });
      animate(a);
    }
    made.clear();
    end();
  }
  protected void animate(Animator a) {
    if (a == null) { end(); return; }
    if (duration >= 0) a.setDuration(duration);
    if (delay >= 0) a.setStartDelay(delay + a.getStartDelay());
    if (interpolator != null) a.setInterpolator(interpolator);
    a.addListener(new AnimatorListenerAdapter() {
      @Override public void onAnimationEnd(Animator x) { end(); x.removeListener(this); }
    });
    a.start();
  }
  protected void start() {
    if (runs == 0) { tell(l -> l.onTransitionStart(this)); ended = false; }
    runs++;
  }
  protected void end() {
    runs--;
    if (runs != 0) return;
    ended = true;
    tell(l -> l.onTransitionEnd(this));
  }
  protected void cancel() {
    for (Animator a : new ArrayList<>(current)) a.cancel();
    tell(l -> l.onTransitionCancel(this));
  }
  void forceToEnd(ViewGroup root) {
    WindowId window = root == null ? null : root.getWindowId();
    for (Map.Entry<Animator, Run> e : new ArrayList<>(RUNNING.entrySet()))
      if (e.getValue().view != null && Objects.equals(window, e.getValue().window)) e.getKey().end();
  }
  void pause(View root) {
    if (ended) return;
    WindowId window = root.getWindowId();
    for (Map.Entry<Animator, Run> e : RUNNING.entrySet()) if (e.getValue().view != null && Objects.equals(window, e.getValue().window)) e.getKey().pause();
    tell(l -> l.onTransitionPause(this));
    paused = true;
  }
  void resume(View root) {
    if (!paused) return;
    if (!ended) {
      WindowId window = root.getWindowId();
      for (Map.Entry<Animator, Run> e : RUNNING.entrySet()) if (e.getValue().view != null && Objects.equals(window, e.getValue().window)) e.getKey().resume();
      tell(l -> l.onTransitionResume(this));
    }
    paused = false;
  }

  @SuppressWarnings("unchecked") private static <T> ArrayList<T> copy(ArrayList<T> l) { return (ArrayList<T>) l.clone(); }
  @Override public Transition clone() {
    try {
      Transition t = (Transition) super.clone();
      t.ids = copy(ids);
      t.views = copy(views);
      t.names = copy(names);
      t.types = copy(types);
      t.without = copy(without);
      t.withoutChildren = copy(withoutChildren);
      t.made = new ArrayList<>();
      t.current = new ArrayList<>();
      t.starts = new IdentityHashMap<>();
      t.ends = new IdentityHashMap<>();
      t.startViews = new ArrayList<>();
      t.endViews = new ArrayList<>();
      t.startList = t.endList = null;
      if (listeners != null) t.listeners = copy(listeners);
      return t;
    } catch (CloneNotSupportedException e) { throw new AssertionError(e); }
  }
  @Override public String toString() { return getClass().getSimpleName() + "@" + Integer.toHexString(hashCode()) + ": " + (duration == -1 ? "" : "dur(" + duration + ") ") + (delay == -1 ? "" : "dly(" + delay + ") "); }
}
