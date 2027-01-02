package android.app;

import android.animation.Animator;
import android.animation.AnimatorInflater;
import android.content.Context;
import android.content.Intent;
import android.content.IntentSender;
import android.content.res.Configuration;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.util.AttributeSet;
import android.util.SparseArray;
import android.view.Menu;
import android.view.MenuInflater;
import android.view.MenuItem;
import android.view.View;
import android.view.ViewGroup;
import java.io.FileDescriptor;
import java.io.PrintWriter;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;

/**
 * The fragments of one activity, or of one parent fragment. The engine tells an activity's instance about the
 * activity's lifecycle, menus and results; a parent fragment tells its own.
 */
final class Fragments extends FragmentManager {
  static final int GONE = 0, CREATED = 1, VIEW = 2, STARTED = 3, RESUMED = 4;
  private static final String KEY = "android:fragments";

  final Activity activity;
  final Fragment parent;
  private final Handler handler = new Handler(Looper.getMainLooper());
  private final List<Fragment> added = new ArrayList<>();
  private final SparseArray<Fragment> active = new SparseArray<>();
  private final List<Change> backStack = new ArrayList<>();
  private final List<Runnable> pending = new ArrayList<>();
  private final List<OnBackStackChangedListener> listeners = new ArrayList<>();
  private final Map<FragmentLifecycleCallbacks, Boolean> callbacks = new java.util.LinkedHashMap<>();
  private final List<Runnable> settled = new ArrayList<>(); // to run once the fragments are where they belong
  private final Runnable run = this::executePendingTransactions;
  private final SparseArray<Object[]> requests = new SparseArray<>(); // request code of the activity -> fragment, its code
  private int next, entries, request = 0x5f000000;
  int state = GONE;
  private boolean saved, destroyed, executing;
  private Fragment primary;
  private LoaderManager.Owned loaders;
  private List<Fragment> kept; // retained children of the activity before this one
  private Map<Integer, LoaderManager.Owned> keptLoaders;

  Fragments(Activity activity) { this(activity, null); }
  Fragments(Activity activity, Fragment parent) {
    this.activity = activity;
    this.parent = parent;
  }

  // -- One fragment from state to state

  private int target(Fragment f) {
    int to = state;
    if (f.removing) to = Math.min(to, f.nesting > 0 ? CREATED : GONE);
    if (f.detached) to = Math.min(to, CREATED);
    if (f.deferred && to > VIEW) to = VIEW;
    return to;
  }

  private void move(Fragment f) {
    move(f, target(f));
    if (!f.hiddenChanged) return;
    f.hiddenChanged = false;
    if (f.view != null) {
      if (f.hidden) {
        View view = f.view;
        animate(f, false, () -> view.setVisibility(f.hidden ? View.GONE : View.VISIBLE));
      } else {
        f.view.setVisibility(View.VISIBLE);
        animate(f, true, null);
      }
    }
    if (f.isAdded && f.hasMenu && f.menuVisible) activity.invalidateOptionsMenu();
    f.onHiddenChanged(f.hidden);
  }
  private void move(Fragment f, int to) {
    if (f.state < to && f.fromLayout && !f.inLayout) return; // it waits for its layout
    while (f.state < to) up(f);
    while (f.state > to) down(f);
  }
  /** After transactions: what is new comes up to the others first, and what is gone leaves last. */
  private void settle() {
    for (Fragment f : new ArrayList<>(added)) if (f.state < Math.min(state, STARTED)) move(f, Math.min(target(f), STARTED));
    all();
  }
  private void all() {
    for (Fragment f : new ArrayList<>(added)) if (f.manager == this) move(f);
    for (int i = 0; i < active.size(); i++) {
      Fragment f = active.valueAt(i);
      if (added.contains(f) || !f.removing && !f.detached) continue;
      move(f);
      if (active.get(f.index) != f) i--;
    }
  }

  private void up(Fragment f) {
    switch (f.state) {
      case GONE -> {
        Bundle state = f.savedState;
        if (state != null) {
          f.viewState = state.getSparseParcelableArray("android:view_state");
          f.userVisible = state.getBoolean("android:user_visible_hint", true);
          if (!f.userVisible) f.deferred = true;
          int target = state.getInt("android:target_state", -1);
          if (target >= 0) {
            f.target = active.get(target);
            f.targetRequest = state.getInt("android:target_req_state", 0);
          }
        }
        f.manager = this;
        f.activity = activity;
        f.parentFragment = parent;
        if (f.target != null && active.get(f.target.index) == f.target && f.target.state < CREATED) move(f.target, CREATED);
        tell(c -> c.onFragmentPreAttached(this, f, activity), true);
        f.attach(activity);
        if (parent == null) activity.onAttachFragment(f);
        else parent.onAttachFragment(f);
        tell(c -> c.onFragmentAttached(this, f, activity), true);
        if (!f.kept) {
          tell(c -> c.onFragmentPreCreated(this, f, f.savedState), true);
          f.create(f.savedState);
          tell(c -> c.onFragmentCreated(this, f, f.savedState), true);
        } else f.restoreChildren(f.savedState); // they are made again, as after any restart
        f.kept = false;
        f.state = CREATED;
      }
      case CREATED -> {
        if (!f.fromLayout) {
          ViewGroup container = null;
          if (f.container != 0) {
            if (f.container == View.NO_ID) throw new IllegalArgumentException("Cannot create fragment " + f + " for a container view with no id");
            View at = parent == null ? activity.findViewById(f.container) : parent.view == null ? null : parent.view.findViewById(f.container);
            if (at == null && !f.restored)
              throw new IllegalArgumentException("No view found for id 0x" + Integer.toHexString(f.container) + " (" + name(f.container) + ") for fragment " + f);
            container = (ViewGroup) at;
          }
          f.holder = container;
          f.view = f.onCreateView(f.inflater(f.savedState), container, f.savedState);
          if (f.view != null) {
            f.view.setSaveFromParentEnabled(false);
            if (container != null) container.addView(f.view);
            if (f.hidden) f.view.setVisibility(View.GONE);
            f.onViewCreated(f.view, f.savedState);
            tell(c -> c.onFragmentViewCreated(this, f, f.view, f.savedState), true);
            if (container != null && f.view.getVisibility() == View.VISIBLE) animate(f, true, null);
          }
        } else if (f.view == null) fromLayout(f);
        f.activityCreated(f.savedState);
        tell(c -> c.onFragmentActivityCreated(this, f, f.savedState), true);
        if (f.view != null) f.restoreView(f.savedState);
        f.savedState = null;
        f.state = VIEW;
      }
      case VIEW -> {
        f.start();
        f.state = STARTED;
        tell(c -> c.onFragmentStarted(this, f), true);
      }
      case STARTED -> {
        f.resume();
        f.state = RESUMED;
        f.savedState = null;
        f.viewState = null;
        tell(c -> c.onFragmentResumed(this, f), true);
      }
      default -> throw new IllegalStateException();
    }
  }

  private void fromLayout(Fragment f) {
    f.view = f.onCreateView(f.inflater(f.savedState), null, f.savedState);
    if (f.view == null) return;
    f.view.setSaveFromParentEnabled(false);
    if (f.hidden) f.view.setVisibility(View.GONE);
    f.onViewCreated(f.view, f.savedState);
    tell(c -> c.onFragmentViewCreated(this, f, f.view, f.savedState), true);
  }

  private void down(Fragment f) {
    switch (f.state) {
      case RESUMED -> {
        f.pause();
        f.state = STARTED;
        tell(c -> c.onFragmentPaused(this, f), true);
      }
      case STARTED -> {
        f.stop(retaining());
        f.state = VIEW;
        tell(c -> c.onFragmentStopped(this, f), true);
      }
      case VIEW -> {
        if (f.view != null && !activity.isFinishing() && f.viewState == null) f.viewState = f.saveView();
        View view = f.view;
        ViewGroup holder = f.holder;
        f.destroyView();
        tell(c -> c.onFragmentViewDestroyed(this, f), true);
        if (view != null && holder != null) {
          if (state > GONE && !destroyed && view.getVisibility() == View.VISIBLE) {
            f.view = view;
            animate(f, false, () -> holder.removeView(view));
          } else holder.removeView(view);
        }
        f.view = null;
        f.holder = null;
        f.inLayout = false;
        f.state = CREATED;
      }
      case CREATED -> {
        boolean keep = f.retain && retaining();
        if (!keep) {
          f.destroy();
          tell(c -> c.onFragmentDestroyed(this, f), true);
        } else f.kept = true;
        f.state = GONE;
        f.detach();
        tell(c -> c.onFragmentDetached(this, f), true);
        if (!keep && f.removing && f.nesting <= 0) {
          active.remove(f.index);
          f.forget();
        } else f.release();
      }
      default -> throw new IllegalStateException();
    }
  }

  private boolean retaining() { return activity.isChangingConfigurations(); }

  /** Plays the fragment's animator, and then does what waits for it. */
  private void animate(Fragment f, boolean enter, Runnable after) {
    int resource = f.animation;
    f.animation = 0;
    Animator a = f.onCreateAnimator(f.transit, enter, resource);
    if (a == null && resource != 0) a = AnimatorInflater.loadAnimator(activity, resource);
    // The platform's own open, close and fade transitions of 150 to 300 ms are not drawn: the change is immediate.
    if (a == null) {
      if (after != null) after.run();
      return;
    }
    a.setTarget(f.view);
    if (after != null) a.addListener(new android.animation.AnimatorListenerAdapter() {
      @Override public void onAnimationEnd(Animator animation) { after.run(); }
    });
    a.start();
  }

  private String name(int id) {
    try { return activity.getResources().getResourceName(id); }
    catch (android.content.res.Resources.NotFoundException e) { return "unknown"; }
  }

  private interface Told { void tell(FragmentLifecycleCallbacks c); }
  private void tell(Told what, boolean own) {
    if (parent != null) parent.manager.tell(what, false);
    for (var e : new ArrayList<>(callbacks.entrySet())) if (own || e.getValue()) what.tell(e.getKey());
  }

  /** Moves every fragment to this manager's state. */
  void dispatch(int to) {
    state = to;
    if (to > GONE) saved = false;
    boolean was = executing;
    executing = true;
    try {
      all();
    } finally {
      executing = was;
    }
    if (to == GONE) destroyed = true;
    else if (!was) executePendingTransactions();
  }

  // -- What the engine calls for an activity

  /** The activity's lifecycle. */
  void event(String name) {
    switch (name) {
      case "Created" -> { executePendingTransactions(); dispatch(VIEW); }
      case "Start" -> {
        dispatch(STARTED);
        if (loaders != null) loaders.start();
      }
      case "Resume" -> { dispatch(RESUMED); executePendingTransactions(); }
      case "Pause" -> dispatch(STARTED);
      case "Stop" -> {
        dispatch(VIEW);
        if (loaders != null) { if (retaining()) loaders.retain(); else loaders.stop(); }
      }
      case "Destroy" -> {
        executePendingTransactions();
        dispatch(GONE);
        if (loaders != null && !retaining()) loaders.destroy();
      }
      default -> throw new IllegalArgumentException(name);
    }
  }

  /** In Activity.onCreate: what an activity before this one saved and kept. */
  @SuppressWarnings("unchecked") void restoreFor(Bundle saved, Object kept) {
    if (kept instanceof Object[] k) {
      this.kept = (List<Fragment>) k[0];
      keptLoaders = (Map<Integer, LoaderManager.Owned>) k[1];
      loaders = keptLoaders.get(-1);
    }
    if (saved != null) restore(saved.getBundle(KEY));
    dispatch(CREATED);
  }
  void saveFor(Bundle out) {
    Bundle b = save();
    if (b != null) out.putBundle(KEY, b);
  }
  Object keep() {
    List<Fragment> fragments = new ArrayList<>();
    Map<Integer, LoaderManager.Owned> all = new HashMap<>();
    if (loaders != null) all.put(-1, loaders);
    for (int i = 0; i < active.size(); i++) {
      Fragment f = active.valueAt(i);
      if (f.retain) fragments.add(f);
      if (f.loaders != null) all.put(f.index, f.loaders);
    }
    return fragments.isEmpty() && all.isEmpty() ? null : new Object[]{fragments, all};
  }
  LoaderManager loaders() {
    if (loaders == null) loaders = new LoaderManager.Owned();
    if (state >= STARTED) loaders.start();
    return loaders;
  }
  LoaderManager.Owned keptLoaders(Fragment f) { return keptLoaders == null ? null : keptLoaders.remove(f.index); }

  boolean createMenu(Menu menu, MenuInflater inflater) {
    boolean any = false;
    for (Fragment f : visible()) any |= f.createMenu(menu, inflater);
    return any;
  }
  boolean prepareMenu(Menu menu) {
    boolean any = false;
    for (Fragment f : visible()) any |= f.prepareMenu(menu);
    return any;
  }
  boolean selected(MenuItem item, boolean context) {
    for (Fragment f : visible()) if (f.selected(item, context)) return true;
    return false;
  }
  void menuClosed(Menu menu) { for (Fragment f : visible()) f.menuClosed(menu); }
  private List<Fragment> visible() {
    List<Fragment> all = new ArrayList<>(added);
    all.removeIf(f -> f.hidden || f.state < CREATED);
    return all;
  }
  void configured(Configuration c) { for (Fragment f : new ArrayList<>(added)) f.configured(c); }
  void trimmed(int level) { for (Fragment f : new ArrayList<>(added)) f.trimmed(level); }

  private Fragments top() { return parent == null ? this : parent.manager.top(); }
  /** A request code of the activity's that stands for this fragment's own. */
  int request(Fragment f, int code) {
    Fragments top = top();
    top.requests.put(++top.request, new Object[]{f, code, f.path()});
    return top.request;
  }
  /** The result of an activity that one of the fragments started. False when none of them did. */
  boolean result(int code, int result, Intent data) {
    Object[] to = requests.get(code);
    if (to == null) return false;
    requests.remove(code);
    ((Fragment) to[0]).onActivityResult((int) to[1], result, data);
    return true;
  }
  boolean permitted(int code, String[] names, int[] results) {
    Object[] to = requests.get(code);
    if (to == null) return false;
    requests.remove(code);
    ((Fragment) to[0]).onRequestPermissionsResult((int) to[1], names, results);
    return true;
  }

  /** A fragment tag in a layout. */
  View inflate(View up, Context context, AttributeSet attrs) {
    android.content.res.TypedArray a = context.obtainStyledAttributes(attrs, new int[]{android.R.attr.id, android.R.attr.name, android.R.attr.tag});
    String cls = attrs.getAttributeValue(null, "class");
    if (cls == null) cls = a.getString(1);
    int id = a.getResourceId(0, View.NO_ID);
    String tag = a.getString(2);
    a.recycle();
    int container = up == null ? 0 : up.getId();
    if (container == View.NO_ID && id == View.NO_ID && tag == null)
      throw new IllegalArgumentException(attrs.getPositionDescription() + ": Must specify unique android:id, android:tag, or have a parent with an id for " + cls);
    Fragment f = id == View.NO_ID ? null : findFragmentById(id);
    if (f == null && tag != null) f = findFragmentByTag(tag);
    if (f == null && container != View.NO_ID && container != 0) f = findFragmentById(container);
    if (f == null) {
      f = Fragment.instantiate(context, cls);
      f.fromLayout = true;
      f.id = id != View.NO_ID ? id : container;
      f.container = container == View.NO_ID ? 0 : container;
      f.tag = tag;
      f.inLayout = true;
      f.manager = this;
      f.activity = activity;
      f.onInflate(context, attrs, f.savedState);
      activate(f);
      added.add(f);
      f.isAdded = true;
      f.removing = false;
    } else if (f.inLayout) {
      throw new IllegalArgumentException(attrs.getPositionDescription() + ": Duplicate id 0x" + Integer.toHexString(id) + ", tag " + tag
          + ", or parent id 0x" + Integer.toHexString(container) + " with another fragment for " + cls);
    } else {
      f.inLayout = true;
      if (!f.kept) f.onInflate(context, attrs, f.savedState);
    }
    if (f.state < CREATED) move(f, CREATED);
    if (f.view == null) fromLayout(f);
    move(f);
    if (f.view == null) throw new IllegalStateException("Fragment " + cls + " did not create a view.");
    if (id != View.NO_ID) f.view.setId(id);
    if (f.view.getTag() == null) f.view.setTag(tag);
    return f.view;
  }

  // -- Transactions

  private static final int ADD = 1, REPLACE = 2, REMOVE = 3, HIDE = 4, SHOW = 5, DETACH = 6, ATTACH = 7, PRIMARY = 8;

  private static final class Op {
    final int kind;
    final Fragment f;
    int enter, exit, popEnter, popExit;
    List<Fragment> removed; // by a replace
    Fragment before; // the primary one
    Op(int kind, Fragment f) {
      this.kind = kind;
      this.f = f;
    }
  }

  private final class Change extends FragmentTransaction implements BackStackEntry {
    final List<Op> ops = new ArrayList<>();
    List<Runnable> after = new ArrayList<>();
    int enter, exit, popEnter, popExit, transit, titleRes, shortRes, index = -1;
    CharSequence title, shortTitle;
    String name;
    boolean back, allowBack = true, committed, reorder = activity.getApplicationInfo().targetSdkVersion >= 26;

    private FragmentTransaction op(int kind, Fragment f) {
      Op op = new Op(kind, f);
      op.enter = enter;
      op.exit = exit;
      op.popEnter = popEnter;
      op.popExit = popExit;
      ops.add(op);
      return this;
    }
    private FragmentTransaction in(int container, Fragment f, String tag, int kind) {
      f.manager = Fragments.this;
      if (tag != null) {
        if (f.tag != null && !tag.equals(f.tag)) throw new IllegalStateException("Can't change tag of fragment " + f + ": was " + f.tag + " now " + tag);
        f.tag = tag;
      }
      if (container != 0) {
        if (container == View.NO_ID) throw new IllegalArgumentException("Can't add fragment " + f + " with tag " + tag + " to container view with no id");
        if (f.id != 0 && f.id != container) throw new IllegalStateException("Can't change container ID of fragment " + f + ": was " + f.id + " now " + container);
        f.container = f.id = container;
      }
      return op(kind, f);
    }
    @Override public FragmentTransaction add(Fragment f, String tag) { return in(0, f, tag, ADD); }
    @Override public FragmentTransaction add(int container, Fragment f) { return in(container, f, null, ADD); }
    @Override public FragmentTransaction add(int container, Fragment f, String tag) { return in(container, f, tag, ADD); }
    @Override public FragmentTransaction replace(int container, Fragment f) { return replace(container, f, null); }
    @Override public FragmentTransaction replace(int container, Fragment f, String tag) {
      if (container == 0) throw new IllegalArgumentException("Must use non-zero containerViewId");
      return in(container, f, tag, REPLACE);
    }
    @Override public FragmentTransaction remove(Fragment f) { return op(REMOVE, f); }
    @Override public FragmentTransaction hide(Fragment f) { return op(HIDE, f); }
    @Override public FragmentTransaction show(Fragment f) { return op(SHOW, f); }
    @Override public FragmentTransaction detach(Fragment f) { return op(DETACH, f); }
    @Override public FragmentTransaction attach(Fragment f) { return op(ATTACH, f); }
    @Override public FragmentTransaction setPrimaryNavigationFragment(Fragment f) { return op(PRIMARY, f); }
    @Override public boolean isEmpty() { return ops.isEmpty(); }
    @Override public FragmentTransaction setCustomAnimations(int enter, int exit) { return setCustomAnimations(enter, exit, 0, 0); }
    @Override public FragmentTransaction setCustomAnimations(int enter, int exit, int popEnter, int popExit) {
      this.enter = enter;
      this.exit = exit;
      this.popEnter = popEnter;
      this.popExit = popExit;
      return this;
    }
    @Override public FragmentTransaction setTransition(int transit) { this.transit = transit; return this; }
    @Override public FragmentTransaction addSharedElement(View element, String name) {
      if (element.getTransitionName() == null) throw new IllegalArgumentException("Unique transitionNames are required for all sharedElements");
      return this; // no transition moves it: the new fragment is there at once
    }
    @Override public FragmentTransaction setTransitionStyle(int style) { return this; } // names animations of the window's theme, which are not drawn
    @Override public FragmentTransaction addToBackStack(String name) {
      if (!allowBack) throw new IllegalStateException("This FragmentTransaction is not allowed to be added to the back stack.");
      back = true;
      this.name = name;
      return this;
    }
    @Override public boolean isAddToBackStackAllowed() { return allowBack; }
    @Override public FragmentTransaction disallowAddToBackStack() {
      if (back) throw new IllegalStateException("This transaction is already being added to the back stack");
      allowBack = false;
      return this;
    }
    @Override public FragmentTransaction setBreadCrumbTitle(int res) { titleRes = res; title = null; return this; }
    @Override public FragmentTransaction setBreadCrumbTitle(CharSequence text) { titleRes = 0; title = text; return this; }
    @Override public FragmentTransaction setBreadCrumbShortTitle(int res) { shortRes = res; shortTitle = null; return this; }
    @Override public FragmentTransaction setBreadCrumbShortTitle(CharSequence text) { shortRes = 0; shortTitle = text; return this; }
    @Override public FragmentTransaction setReorderingAllowed(boolean allowed) { reorder = allowed; return this; }
    @Override public FragmentTransaction runOnCommit(Runnable r) {
      disallowAddToBackStack();
      after.add(Objects.requireNonNull(r, "runnable cannot be null"));
      return this;
    }

    @Override public int commit() { return commit(false); }
    @Override public int commitAllowingStateLoss() { return commit(true); }
    private int commit(boolean loss) {
      if (committed) throw new IllegalStateException("commit already called");
      committed = true;
      index = back ? entries++ : -1;
      enqueue(this::run, loss);
      return index;
    }
    @Override public void commitNow() { now(false); }
    @Override public void commitNowAllowingStateLoss() { now(true); }
    private void now(boolean loss) {
      disallowAddToBackStack();
      if (committed) throw new IllegalStateException("commit already called");
      check(loss);
      committed = true;
      executing(this::run);
    }

    void run() {
      for (Op op : ops) {
        Fragment f = op.f;
        if (f != null) f.transit = transit;
        switch (op.kind) {
          case ADD -> put(f, op.enter);
          case REPLACE -> {
            op.removed = new ArrayList<>();
            boolean there = false;
            for (int i = added.size() - 1; i >= 0; i--) {
              Fragment old = added.get(i);
              if (old.container != f.container) continue;
              if (old == f) { there = true; continue; }
              op.removed.add(old);
              if (back) old.nesting++;
              old.transit = transit;
              take(old, op.exit);
              if (!reorder) move(old);
            }
            if (!there) put(f, op.enter);
          }
          case REMOVE -> { if (back) f.nesting++; take(f, op.exit); }
          case HIDE -> hidden(f, true, op.exit);
          case SHOW -> hidden(f, false, op.enter);
          case DETACH -> off(f, op.exit);
          case ATTACH -> on(f, op.enter);
          case PRIMARY -> { op.before = primary; primary = f; }
          default -> throw new IllegalStateException();
        }
        if (back && f != null && (op.kind == ADD || op.kind == REPLACE)) f.nesting++;
        if (!reorder && f != null && op.kind != ADD && f.index >= 0) move(f);
      }
      if (!reorder) all();
      if (back) backStack.add(this);
      settled.addAll(after);
    }

    void undo() {
      for (int i = ops.size() - 1; i >= 0; i--) {
        Op op = ops.get(i);
        Fragment f = op.f;
        switch (op.kind) {
          case ADD -> { f.nesting--; take(f, op.popExit); }
          case REPLACE -> {
            f.nesting--;
            take(f, op.popExit);
            for (Fragment old : op.removed) { old.nesting--; put(old, op.popEnter); }
          }
          case REMOVE -> { f.nesting--; put(f, op.popEnter); }
          case HIDE -> hidden(f, false, op.popEnter);
          case SHOW -> hidden(f, true, op.popExit);
          case DETACH -> on(f, op.popEnter);
          case ATTACH -> off(f, op.popExit);
          case PRIMARY -> primary = op.before;
          default -> throw new IllegalStateException();
        }
        if (!reorder && f != null && f.index >= 0) move(f);
      }
    }

    @Override public int getId() { return index; }
    @Override public String getName() { return name; }
    @Override public int getBreadCrumbTitleRes() { return titleRes; }
    @Override public int getBreadCrumbShortTitleRes() { return shortRes; }
    @Override public CharSequence getBreadCrumbTitle() { return titleRes != 0 ? activity.getText(titleRes) : title; }
    @Override public CharSequence getBreadCrumbShortTitle() { return shortRes != 0 ? activity.getText(shortRes) : shortTitle; }
    @Override public String toString() {
      return "BackStackEntry{" + Integer.toHexString(System.identityHashCode(this)) + (index >= 0 ? " #" + index : "") + (name != null ? " " + name : "") + "}";
    }

    Bundle save() {
      Bundle b = new Bundle();
      ArrayList<Integer> all = new ArrayList<>();
      for (Op op : ops) {
        all.addAll(List.of(op.kind, op.f == null ? -1 : op.f.index, op.enter, op.exit, op.popEnter, op.popExit, op.before == null ? -1 : op.before.index, op.removed == null ? -1 : op.removed.size()));
        if (op.removed != null) for (Fragment f : op.removed) all.add(f.index);
      }
      b.putIntegerArrayList("ops", all);
      b.putString("name", name);
      b.putInt("index", index);
      b.putInt("transit", transit);
      b.putInt("titleRes", titleRes);
      b.putInt("shortRes", shortRes);
      b.putCharSequence("title", title);
      b.putCharSequence("short", shortTitle);
      return b;
    }
    Change load(Bundle b) {
      java.util.Iterator<Integer> all = b.getIntegerArrayList("ops").iterator();
      while (all.hasNext()) {
        Op op = new Op(all.next(), active.get(all.next()));
        op.enter = all.next();
        op.exit = all.next();
        op.popEnter = all.next();
        op.popExit = all.next();
        op.before = active.get(all.next());
        int removed = all.next();
        if (removed >= 0) op.removed = new ArrayList<>();
        for (int i = 0; i < removed; i++) op.removed.add(active.get(all.next()));
        ops.add(op);
        if (op.f != null && (op.kind == ADD || op.kind == REPLACE || op.kind == REMOVE)) op.f.nesting++;
        if (op.removed != null) for (Fragment f : op.removed) f.nesting++;
      }
      name = b.getString("name");
      index = b.getInt("index");
      transit = b.getInt("transit");
      titleRes = b.getInt("titleRes");
      shortRes = b.getInt("shortRes");
      title = b.getCharSequence("title");
      shortTitle = b.getCharSequence("short");
      back = committed = true;
      return this;
    }
  }

  private void activate(Fragment f) {
    if (f.index >= 0) return;
    f.index = next++;
    active.put(f.index, f);
  }
  // These say what is to be. move() makes it so, and animates with the last of the animations given.
  private void put(Fragment f, int animation) {
    activate(f);
    f.manager = this;
    f.animation = animation;
    if (f.detached) return;
    if (added.contains(f)) throw new IllegalStateException("Fragment already added: " + f);
    added.add(f);
    f.isAdded = true;
    f.removing = false;
    if (f.view == null) f.hiddenChanged = false;
    if (f.hasMenu && f.menuVisible) activity.invalidateOptionsMenu();
  }
  private void take(Fragment f, int animation) {
    f.animation = animation;
    if (f.detached && f.nesting > 0) return;
    if (added.remove(f) && f.hasMenu && f.menuVisible) activity.invalidateOptionsMenu();
    f.isAdded = false;
    f.removing = true;
  }
  private void hidden(Fragment f, boolean hide, int animation) {
    f.animation = animation;
    if (f.hidden == hide) return;
    f.hidden = hide;
    f.hiddenChanged = !f.hiddenChanged;
  }
  private void off(Fragment f, int animation) {
    f.animation = animation;
    if (f.detached) return;
    f.detached = true;
    if (!f.isAdded) return;
    added.remove(f);
    if (f.hasMenu && f.menuVisible) activity.invalidateOptionsMenu();
    f.isAdded = false;
  }
  private void on(Fragment f, int animation) {
    f.animation = animation;
    if (!f.detached) return;
    f.detached = false;
    if (!f.isAdded) put(f, animation);
  }

  private void check(boolean loss) {
    if (destroyed) throw new IllegalStateException("Activity has been destroyed");
    if (!loss && saved) throw new IllegalStateException("Can not perform this action after onSaveInstanceState");
  }
  private void enqueue(Runnable what, boolean loss) {
    check(loss);
    synchronized (pending) {
      pending.add(what);
      if (pending.size() == 1) {
        handler.removeCallbacks(run);
        handler.post(run);
      }
    }
  }
  private void executing(Runnable what) {
    if (executing) throw new IllegalStateException("FragmentManager is already executing transactions");
    executing = true;
    List<Change> before = new ArrayList<>(backStack);
    List<Runnable> after;
    try {
      what.run();
      settle();
    } finally {
      executing = false;
      after = new ArrayList<>(settled);
      settled.clear();
    }
    for (Runnable r : after) r.run();
    if (!before.equals(backStack)) for (OnBackStackChangedListener l : new ArrayList<>(listeners)) l.onBackStackChanged();
  }
  @Override public FragmentTransaction beginTransaction() { return new Change(); }
  @Override public boolean executePendingTransactions() {
    boolean any = false;
    while (true) {
      List<Runnable> now;
      synchronized (pending) {
        if (pending.isEmpty()) break;
        now = new ArrayList<>(pending);
        pending.clear();
        handler.removeCallbacks(run);
      }
      if (destroyed) return any; // they came too late
      executing(() -> { for (Runnable r : now) r.run(); });
      any = true;
    }
    return any;
  }

  // -- The back stack

  private boolean pop(String name, int id, int flags) {
    if (backStack.isEmpty()) return false;
    int from = backStack.size() - 1;
    if (name != null || id >= 0) {
      for (; from >= 0; from--) if (matches(backStack.get(from), name, id)) break;
      if (from < 0) return false;
      if ((flags & POP_BACK_STACK_INCLUSIVE) != 0) while (from > 0 && matches(backStack.get(from - 1), name, id)) from--;
      else from++;
    } else if ((flags & POP_BACK_STACK_INCLUSIVE) != 0) from = 0;
    if (from >= backStack.size()) return false;
    while (backStack.size() > from) backStack.remove(backStack.size() - 1).undo();
    return true;
  }
  private static boolean matches(Change c, String name, int id) { return name != null && name.equals(c.name) || id >= 0 && id == c.index; }

  private boolean popNow(String name, int id, int flags) {
    check(false);
    executePendingTransactions();
    if (primary != null && id < 0 && name == null && primary.children != null && primary.children.popBackStackImmediate()) return true;
    boolean[] done = {false};
    executing(() -> done[0] = pop(name, id, flags));
    return done[0];
  }
  @Override public void popBackStack() { enqueue(() -> pop(null, -1, 0), false); }
  @Override public boolean popBackStackImmediate() { return popNow(null, -1, 0); }
  @Override public void popBackStack(String name, int flags) { enqueue(() -> pop(name, -1, flags), false); }
  @Override public boolean popBackStackImmediate(String name, int flags) { return popNow(name, -1, flags); }
  @Override public void popBackStack(int id, int flags) {
    if (id < 0) throw new IllegalArgumentException("Bad id: " + id);
    enqueue(() -> pop(null, id, flags), false);
  }
  @Override public boolean popBackStackImmediate(int id, int flags) {
    if (id < 0) throw new IllegalArgumentException("Bad id: " + id);
    return popNow(null, id, flags);
  }
  @Override public int getBackStackEntryCount() { return backStack.size(); }
  @Override public BackStackEntry getBackStackEntryAt(int index) { return backStack.get(index); }
  @Override public void addOnBackStackChangedListener(OnBackStackChangedListener l) { listeners.add(l); }
  @Override public void removeOnBackStackChangedListener(OnBackStackChangedListener l) { listeners.remove(l); }

  // -- Lookup

  @Override public Fragment findFragmentById(int id) {
    for (int i = added.size() - 1; i >= 0; i--) if (added.get(i).id == id) return added.get(i);
    for (int i = active.size() - 1; i >= 0; i--) if (active.valueAt(i).id == id) return active.valueAt(i);
    return null;
  }
  @Override public Fragment findFragmentByTag(String tag) {
    if (tag == null) return null;
    for (int i = added.size() - 1; i >= 0; i--) if (tag.equals(added.get(i).tag)) return added.get(i);
    for (int i = active.size() - 1; i >= 0; i--) if (tag.equals(active.valueAt(i).tag)) return active.valueAt(i);
    return null;
  }
  @Override public List<Fragment> getFragments() { return new ArrayList<>(added); }
  @Override public Fragment getPrimaryNavigationFragment() { return primary; }
  @Override public void putFragment(Bundle bundle, String key, Fragment f) {
    if (f.index < 0) throw new IllegalStateException("Fragment " + f + " is not currently in the FragmentManager");
    bundle.putInt(key, f.index);
  }
  @Override public Fragment getFragment(Bundle bundle, String key) {
    int index = bundle.getInt(key, -1);
    if (index == -1) return null;
    Fragment f = active.get(index);
    if (f == null) throw new IllegalStateException("Fragment no longer exists for key " + key + ": index " + index);
    return f;
  }
  @Override public void registerFragmentLifecycleCallbacks(FragmentLifecycleCallbacks cb, boolean recursive) { callbacks.put(cb, recursive); }
  @Override public void unregisterFragmentLifecycleCallbacks(FragmentLifecycleCallbacks cb) { callbacks.remove(cb); }
  @Override public boolean isDestroyed() { return destroyed; }
  @Override public boolean isStateSaved() { return saved; }
  @Override public void invalidateOptionsMenu() { activity.invalidateOptionsMenu(); }

  void visible(Fragment f, boolean visible) {
    if (!f.deferred || !visible) return;
    f.deferred = false;
    move(f);
  }

  // -- State

  @Override public Fragment.SavedState saveFragmentInstanceState(Fragment f) {
    if (f.index < 0) throw new IllegalStateException("Fragment " + f + " is not currently in the FragmentManager");
    if (f.state == GONE) return null;
    Bundle b = stateOf(f);
    return b == null ? null : new Fragment.SavedState(b);
  }

  private Bundle stateOf(Fragment f) {
    Bundle b = new Bundle();
    f.saveTo(b);
    tell(c -> c.onFragmentSaveInstanceState(this, f, b), true);
    SparseArray<android.os.Parcelable> views = f.view != null ? f.saveView() : f.viewState;
    if (views != null) b.putSparseParcelableArray("android:view_state", views);
    if (!f.userVisible) b.putBoolean("android:user_visible_hint", false);
    return b.isEmpty() ? null : b;
  }

  Bundle save() {
    executePendingTransactions();
    saved = true;
    if (active.size() == 0) return null;
    ArrayList<Bundle> all = new ArrayList<>();
    for (int i = 0; i < active.size(); i++) {
      Fragment f = active.valueAt(i);
      Bundle b = new Bundle(), own = f.state > GONE ? stateOf(f) : f.savedState;
      if (f.target != null) {
        if (f.target.index < 0) throw new IllegalStateException("Failure saving state: " + f + " has target not in fragment manager: " + f.target);
        if (own == null) own = new Bundle();
        own.putInt("android:target_state", f.target.index);
        own.putInt("android:target_req_state", f.targetRequest);
      }
      b.putString("class", f.getClass().getName());
      b.putInt("index", f.index);
      b.putInt("id", f.id);
      b.putInt("container", f.container);
      b.putString("tag", f.tag);
      b.putBooleanArray("flags", new boolean[]{f.fromLayout, f.retain, f.detached, f.hidden, added.contains(f), f == primary});
      b.putBundle("arguments", f.arguments);
      b.putBundle("state", own);
      all.add(b);
    }
    Bundle out = new Bundle();
    out.putParcelableArrayList("active", all);
    ArrayList<Integer> order = new ArrayList<>();
    for (Fragment f : added) order.add(f.index);
    out.putIntegerArrayList("added", order);
    ArrayList<Bundle> back = new ArrayList<>();
    for (Change c : backStack) back.add(c.save());
    out.putParcelableArrayList("back", back);
    out.putInt("next", next);
    out.putInt("entries", entries);
    ArrayList<Bundle> waiting = new ArrayList<>();
    for (int i = 0; i < requests.size(); i++) {
      Object[] r = requests.valueAt(i);
      Bundle b = new Bundle();
      b.putInt("code", requests.keyAt(i));
      b.putInt("own", (int) r[1]);
      b.putIntArray("path", (int[]) r[2]);
      waiting.add(b);
    }
    out.putParcelableArrayList("requests", waiting);
    out.putInt("request", request);
    return out;
  }

  void restore(Bundle in) {
    if (in == null) return;
    ArrayList<Bundle> all = in.getParcelableArrayList("active");
    for (Bundle b : all) {
      int index = b.getInt("index");
      boolean[] flags = b.getBooleanArray("flags");
      Fragment f = null;
      if (kept != null) for (Fragment k : kept) if (k.index == index) f = k;
      if (f != null) {
        f.savedState = b.getBundle("state");
        f.nesting = 0;
        f.inLayout = f.isAdded = false;
        f.target = null;
      } else {
        f = Fragment.instantiate(activity, b.getString("class"), b.getBundle("arguments"));
        f.savedState = b.getBundle("state");
        f.index = index;
      }
      f.id = b.getInt("id");
      f.container = b.getInt("container");
      f.tag = b.getString("tag");
      f.fromLayout = flags[0];
      f.retain = flags[1];
      f.detached = flags[2];
      f.hidden = flags[3];
      f.removing = false;
      if (flags[5]) primary = f;
      f.restored = true;
      f.manager = this;
      active.put(index, f);
    }
    for (int index : in.getIntegerArrayList("added")) {
      Fragment f = active.get(index);
      f.isAdded = true;
      added.add(f);
    }
    ArrayList<Bundle> back = in.getParcelableArrayList("back");
    for (Bundle b : back) backStack.add(new Change().load(b));
    next = in.getInt("next");
    entries = in.getInt("entries");
    request = in.getInt("request");
    ArrayList<Bundle> waiting = in.getParcelableArrayList("requests");
    for (Bundle b : waiting) {
      int[] path = b.getIntArray("path");
      requests.put(b.getInt("code"), new Object[]{new Later(path), b.getInt("own"), path});
    }
  }

  /** Stands for a fragment of the activity before this one until a result comes for it. */
  private final class Later extends Fragment {
    private final int[] path;
    Later(int[] path) { this.path = path; }
    private Fragment real() {
      Fragments at = Fragments.this;
      Fragment f = null;
      for (int index : path) {
        f = at == null ? null : at.active.get(index);
        if (f == null) return new Fragment(); // it is gone, and nobody hears the result
        at = f.children;
      }
      return f;
    }
    @Override public void onActivityResult(int code, int result, Intent data) { real().onActivityResult(code, result, data); }
    @Override public void onRequestPermissionsResult(int code, String[] names, int[] results) { real().onRequestPermissionsResult(code, names, results); }
  }

  @Override public String toString() { return "FragmentManager{" + Integer.toHexString(System.identityHashCode(this)) + " in " + (parent != null ? parent : activity) + "}"; }
  @Override public void dump(String prefix, FileDescriptor fd, PrintWriter out, String[] args) {
    out.println(prefix + "Active Fragments in " + Integer.toHexString(System.identityHashCode(this)) + ":");
    for (int i = 0; i < active.size(); i++) {
      out.println(prefix + "  #" + active.keyAt(i) + ": " + active.valueAt(i));
      active.valueAt(i).dump(prefix + "    ", fd, out, args);
    }
    for (Change c : backStack) out.println(prefix + "  Back Stack: " + c);
  }

  void startSender(Fragment f, IntentSender sender, int code, Intent fill, int mask, int values, int extra, Bundle options) throws IntentSender.SendIntentException {
    activity.startIntentSenderForResult(sender, code < 0 ? -1 : request(f, code), fill, mask, values, extra, options);
  }
}
