package android.transition;

import android.content.Context;
import android.view.LayoutInflater;
import android.view.View;
import android.view.ViewGroup;
import java.util.WeakHashMap;

/** What a view group holds at one time. */
public final class Scene {
  private static final WeakHashMap<ViewGroup, Scene> CURRENT = new WeakHashMap<>();
  private static final WeakHashMap<ViewGroup, android.util.SparseArray<Scene>> MADE = new WeakHashMap<>();
  private final ViewGroup root;
  private View layout;
  private int id = -1;
  private Context context;
  private Runnable enter, exit;

  public Scene(ViewGroup sceneRoot) { root = sceneRoot; }
  public Scene(ViewGroup sceneRoot, View layout) { root = sceneRoot; this.layout = layout; }
  @Deprecated public Scene(ViewGroup sceneRoot, ViewGroup layout) { root = sceneRoot; this.layout = layout; }
  private Scene(ViewGroup root, int id, Context context) { this.root = root; this.id = id; this.context = context; }
  /** The same object for the same layout in the same root. */
  public static Scene getSceneForLayout(ViewGroup sceneRoot, int layoutId, Context context) {
    android.util.SparseArray<Scene> all = MADE.computeIfAbsent(sceneRoot, k -> new android.util.SparseArray<>());
    Scene s = all.get(layoutId);
    if (s == null) all.put(layoutId, s = new Scene(sceneRoot, layoutId, context));
    return s;
  }
  public ViewGroup getSceneRoot() { return root; }
  public void enter() {
    if (id > 0 || layout != null) {
      root.removeAllViews();
      if (id > 0) LayoutInflater.from(context).inflate(id, root); else root.addView(layout);
    }
    if (enter != null) enter.run();
    set(root, this);
  }
  public void exit() { if (getCurrentScene(root) == this && exit != null) exit.run(); }
  static void set(ViewGroup root, Scene s) { if (s == null) CURRENT.remove(root); else CURRENT.put(root, s); }
  public static Scene getCurrentScene(ViewGroup root) { return CURRENT.get(root); }
  public void setEnterAction(Runnable r) { enter = r; }
  public void setExitAction(Runnable r) { exit = r; }
  boolean made() { return id > 0; }
}
