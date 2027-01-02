package android.transition;

import android.view.View;
import android.view.ViewGroup;
import android.view.ViewTreeObserver;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.WeakHashMap;

/** Starts transitions: at once for a scene, or for whatever changes before the next frame. */
public class TransitionManager {
  private static final WeakHashMap<ViewGroup, ArrayList<Transition>> RUNNING = new WeakHashMap<>();
  private static final ArrayList<ViewGroup> PENDING = new ArrayList<>();
  private static Transition usual = new AutoTransition();
  private final Map<Scene, Transition> to = new HashMap<>();
  private final Map<Scene, Map<Scene, Transition>> between = new HashMap<>();

  public TransitionManager() {}
  public void setDefaultTransition(Transition t) { usual = t; }
  public static Transition getDefaultTransition() { return usual; }
  public void setTransition(Scene scene, Transition t) { to.put(scene, t); }
  public void setTransition(Scene from, Scene scene, Transition t) { between.computeIfAbsent(scene, k -> new HashMap<>()).put(from, t); }
  public Transition getTransition(Scene from, Scene scene) { Map<Scene, Transition> m = between.get(scene); return m == null ? null : m.get(from); }
  private Transition pick(Scene scene) {
    Scene now = scene.getSceneRoot() == null ? null : Scene.getCurrentScene(scene.getSceneRoot());
    Transition t = now == null ? null : getTransition(now, scene);
    if (t == null) t = to.get(scene);
    return t != null ? t : usual;
  }
  public void transitionTo(Scene scene) { change(scene, pick(scene)); }
  public static void go(Scene scene) { change(scene, usual); }
  public static void go(Scene scene, Transition t) { change(scene, t); }

  private static void change(Scene scene, Transition t) {
    ViewGroup root = scene.getSceneRoot();
    if (PENDING.contains(root)) return;
    Scene old = Scene.getCurrentScene(root);
    if (t == null) {
      if (old != null) old.exit();
      scene.enter();
      return;
    }
    PENDING.add(root);
    Transition own = t.clone();
    if (old != null && old.made()) own.setCanRemoveViews(true);
    setup(root, own);
    scene.enter();
    run(root, own);
  }
  public static void beginDelayedTransition(ViewGroup root) { beginDelayedTransition(root, null); }
  public static void beginDelayedTransition(ViewGroup root, Transition t) {
    if (PENDING.contains(root) || !root.isLaidOut()) return;
    PENDING.add(root);
    Transition own = (t == null ? usual : t).clone();
    setup(root, own);
    Scene.set(root, null);
    run(root, own);
  }
  public static void endTransitions(ViewGroup root) {
    PENDING.remove(root);
    List<Transition> all = RUNNING.get(root);
    if (all == null) return;
    ArrayList<Transition> copy = new ArrayList<>(all);
    for (int i = copy.size() - 1; i >= 0; i--) copy.get(i).forceToEnd(root);
  }

  private static void setup(ViewGroup root, Transition t) {
    ArrayList<Transition> all = RUNNING.get(root);
    if (all != null) for (Transition r : new ArrayList<>(all)) r.pause(root);
    t.captureValues(root, true);
    Scene old = Scene.getCurrentScene(root);
    if (old != null) old.exit();
  }
  private static void run(ViewGroup root, Transition t) {
    class Start implements ViewTreeObserver.OnPreDrawListener, View.OnAttachStateChangeListener {
      private final ViewTreeObserver tree = root.getViewTreeObserver();
      private void off() {
        if (tree.isAlive()) tree.removeOnPreDrawListener(this); else root.getViewTreeObserver().removeOnPreDrawListener(this);
        root.removeOnAttachStateChangeListener(this);
      }
      @Override public void onViewAttachedToWindow(View v) {}
      @Override public void onViewDetachedFromWindow(View v) {
        off();
        PENDING.remove(root);
        ArrayList<Transition> all = RUNNING.get(root);
        if (all != null) for (Transition r : new ArrayList<>(all)) r.resume(root);
        t.clearValues(true);
      }
      @Override public boolean onPreDraw() {
        off();
        if (!PENDING.remove(root)) return true;
        ArrayList<Transition> all = RUNNING.computeIfAbsent(root, k -> new ArrayList<>()), before = new ArrayList<>(all);
        all.add(t);
        t.addListener(new TransitionListenerAdapter() {
          @Override public void onTransitionEnd(Transition x) { ArrayList<Transition> now = RUNNING.get(root); if (now != null) now.remove(x); x.removeListener(this); }
        });
        t.captureValues(root, false);
        for (Transition r : before) r.resume(root);
        t.playTransition(root);
        return true;
      }
    }
    Start start = new Start();
    root.addOnAttachStateChangeListener(start);
    root.getViewTreeObserver().addOnPreDrawListener(start);
  }
}
