package android.app;

import android.animation.Animator;
import android.content.ComponentCallbacks2;
import android.content.Context;
import android.content.Intent;
import android.content.IntentSender;
import android.content.res.Configuration;
import android.content.res.Resources;
import android.os.Bundle;
import android.os.Parcel;
import android.os.Parcelable;
import android.transition.Transition;
import android.util.AttributeSet;
import android.util.SparseArray;
import android.view.ContextMenu;
import android.view.LayoutInflater;
import android.view.Menu;
import android.view.MenuInflater;
import android.view.MenuItem;
import android.view.View;
import android.view.ViewGroup;
import java.io.FileDescriptor;
import java.io.PrintWriter;

/** A part of an activity with its own lifecycle, layout and state. Fragments moves it between its states. */
public class Fragment implements ComponentCallbacks2, View.OnCreateContextMenuListener {
  public static class SavedState implements Parcelable {
    final Bundle state;
    SavedState(Bundle state) { this.state = state; }
    @Override public int describeContents() { return 0; }
    @Override public void writeToParcel(Parcel out, int flags) { out.writeBundle(state); }
    public static final Parcelable.ClassLoaderCreator<SavedState> CREATOR = new Parcelable.ClassLoaderCreator<>() {
      @Override public SavedState createFromParcel(Parcel in) { return new SavedState(in.readBundle()); }
      @Override public SavedState createFromParcel(Parcel in, ClassLoader loader) { return new SavedState(in.readBundle(loader)); }
      @Override public SavedState[] newArray(int size) { return new SavedState[size]; }
    };
  }

  public static class InstantiationException extends android.util.AndroidRuntimeException {
    public InstantiationException(String msg, Exception cause) { super(msg, cause); }
  }

  int state, index = -1, id, container, nesting, targetRequest, transit, animation;
  String tag;
  Bundle arguments, savedState;
  SparseArray<Parcelable> viewState;
  Fragment target, parentFragment;
  Fragments manager, children;
  LoaderManager.Owned loaders;
  Activity activity;
  View view;
  ViewGroup holder;
  boolean isAdded, removing, fromLayout, inLayout, restored, hidden, detached, retain, kept, deferred, hasMenu, hiddenChanged;
  boolean menuVisible = true, userVisible = true;
  private boolean called;
  private LayoutInflater inflater;
  private final Object[] transitions = new Object[6];
  private Boolean enterOverlap, returnOverlap;

  public static Fragment instantiate(Context context, String name) { return instantiate(context, name, null); }
  public static Fragment instantiate(Context context, String name, Bundle args) {
    try {
      Class<?> type = context.getClassLoader().loadClass(name);
      if (!Fragment.class.isAssignableFrom(type))
        throw new InstantiationException("Trying to instantiate a class " + name + " that is not a Fragment", new ClassCastException());
      Fragment f = (Fragment) type.getConstructor().newInstance();
      if (args != null) {
        args.setClassLoader(f.getClass().getClassLoader());
        f.setArguments(args);
      }
      return f;
    } catch (ClassNotFoundException | java.lang.InstantiationException | IllegalAccessException e) {
      throw new InstantiationException("Unable to instantiate fragment " + name + ": make sure class name exists, is public, and has an empty constructor that is public", e);
    } catch (NoSuchMethodException e) {
      throw new InstantiationException("Unable to instantiate fragment " + name + ": could not find Fragment constructor", e);
    } catch (java.lang.reflect.InvocationTargetException e) {
      throw new InstantiationException("Unable to instantiate fragment " + name + ": calling Fragment constructor caused an exception", e);
    }
  }

  @Override public final boolean equals(Object o) { return super.equals(o); }
  @Override public final int hashCode() { return super.hashCode(); }
  @Override public String toString() {
    return getClass().getSimpleName() + "{" + Integer.toHexString(System.identityHashCode(this)) + (index >= 0 ? " #" + index : "")
        + (id != 0 ? " id=0x" + Integer.toHexString(id) : "") + (tag != null ? " " + tag : "") + "}";
  }

  // -- What it is

  public final int getId() { return id; }
  public final String getTag() { return tag; }
  public void setArguments(Bundle args) {
    if (index >= 0 && isStateSaved()) throw new IllegalStateException("Fragment already active");
    arguments = args;
  }
  public final Bundle getArguments() { return arguments; }
  public final boolean isStateSaved() { return manager != null && manager.isStateSaved(); }
  public void setInitialSavedState(SavedState state) {
    if (index >= 0) throw new IllegalStateException("Fragment already active");
    savedState = state == null ? null : state.state;
  }
  public void setTargetFragment(Fragment fragment, int requestCode) {
    for (Fragment f = fragment; f != null; f = f.target)
      if (f == this) throw new IllegalArgumentException("Setting " + fragment + " as the target of " + this + " would create a target cycle");
    target = fragment;
    targetRequest = requestCode;
  }
  public final Fragment getTargetFragment() { return target; }
  public final int getTargetRequestCode() { return targetRequest; }
  public Context getContext() { return activity; }
  public final Activity getActivity() { return activity; }
  public final Object getHost() { return activity; }
  public final Resources getResources() { return host().getResources(); }
  private Activity host() {
    if (activity == null) throw new IllegalStateException("Fragment " + this + " not attached to Activity");
    return activity;
  }
  public final CharSequence getText(int res) { return getResources().getText(res); }
  public final String getString(int res) { return getResources().getString(res); }
  public final String getString(int res, Object... args) { return getResources().getString(res, args); }
  public final FragmentManager getFragmentManager() { return manager; }
  public final FragmentManager getChildFragmentManager() { return children(); }
  private Fragments children() {
    if (children == null) {
      children = new Fragments(host(), this);
      if (state >= Fragments.CREATED) children.dispatch(state);
    }
    return children;
  }
  public final Fragment getParentFragment() { return parentFragment; }
  public final boolean isAdded() { return activity != null && isAdded; }
  public final boolean isDetached() { return detached; }
  public final boolean isRemoving() { return removing; }
  public final boolean isInLayout() { return inLayout; }
  public final boolean isResumed() { return state >= Fragments.RESUMED; }
  public final boolean isVisible() { return isAdded() && !isHidden() && view != null && view.getWindowToken() != null && view.getVisibility() == View.VISIBLE; }
  public final boolean isHidden() { return hidden; }
  public void onHiddenChanged(boolean hidden) {}
  public void setRetainInstance(boolean retain) { this.retain = retain; }
  public final boolean getRetainInstance() { return retain; }
  public void setHasOptionsMenu(boolean has) {
    if (hasMenu == has) return;
    hasMenu = has;
    if (isAdded() && !isHidden()) activity.invalidateOptionsMenu();
  }
  public void setMenuVisibility(boolean visible) {
    if (menuVisible == visible) return;
    menuVisible = visible;
    if (hasMenu && isAdded() && !isHidden()) activity.invalidateOptionsMenu();
  }
  public void setUserVisibleHint(boolean visible) {
    boolean was = userVisible;
    userVisible = visible;
    if (!was && visible && state < Fragments.STARTED && manager != null && isAdded()) manager.visible(this, true);
    deferred = state < Fragments.STARTED && !visible;
  }
  public boolean getUserVisibleHint() { return userVisible; }
  public LoaderManager getLoaderManager() {
    if (loaders == null) loaders = new LoaderManager.Owned();
    if (state >= Fragments.STARTED) loaders.start();
    return loaders;
  }
  int[] path() {
    int[] above = parentFragment == null ? new int[0] : parentFragment.path(), all = java.util.Arrays.copyOf(above, above.length + 1);
    all[above.length] = index;
    return all;
  }

  // -- What it starts

  public void startActivity(Intent intent) { startActivity(intent, null); }
  public void startActivity(Intent intent, Bundle options) { host().startActivity(intent, options); }
  public void startActivityForResult(Intent intent, int code) { startActivityForResult(intent, code, null); }
  public void startActivityForResult(Intent intent, int code, Bundle options) {
    host().startActivityForResult(intent, code < 0 ? -1 : manager.request(this, code), options);
  }
  public void startIntentSenderForResult(IntentSender sender, int code, Intent fill, int mask, int values, int extra, Bundle options) throws IntentSender.SendIntentException {
    host();
    manager.startSender(this, sender, code, fill, mask, values, extra, options);
  }
  public void onActivityResult(int requestCode, int resultCode, Intent data) {}
  public final void requestPermissions(String[] names, int code) {
    if (code < 0) throw new IllegalArgumentException("requestCode should be >= 0");
    host().requestPermissions(names, manager.request(this, code));
  }
  public void onRequestPermissionsResult(int requestCode, String[] permissions, int[] grantResults) {}
  public boolean shouldShowRequestPermissionRationale(String permission) { return activity != null && activity.shouldShowRequestPermissionRationale(permission); }

  // -- Its layout

  public LayoutInflater onGetLayoutInflater(Bundle state) {
    LayoutInflater made = host().getLayoutInflater().cloneInContext(activity);
    if (parentFragment != null || children != null) children();
    privately(made, new Factory(this));
    return made;
  }
  private static native void privately(LayoutInflater inflater, LayoutInflater.Factory2 factory); // asked after the app's own factories
  /** Fragments that a layout names belong to the fragment that inflates it. */
  private static final class Factory implements LayoutInflater.Factory2 {
    private final Fragment owner;
    Factory(Fragment owner) { this.owner = owner; }
    @Override public View onCreateView(View up, String name, Context context, AttributeSet attrs) {
      return name.equals("fragment") ? owner.children().inflate(up, context, attrs) : owner.activity.onCreateView(up, name, context, attrs);
    }
    @Override public View onCreateView(String name, Context context, AttributeSet attrs) { return onCreateView(null, name, context, attrs); }
  }
  LayoutInflater inflater(Bundle state) { return inflater = onGetLayoutInflater(state); }
  public final LayoutInflater getLayoutInflater() { return inflater == null ? inflater(null) : inflater; }
  public View onCreateView(LayoutInflater inflater, ViewGroup container, Bundle state) { return null; }
  public void onViewCreated(View view, Bundle state) {}
  public View getView() { return view; }

  @Deprecated public void onInflate(AttributeSet attrs, Bundle state) { called = true; }
  @Deprecated public void onInflate(Activity activity, AttributeSet attrs, Bundle state) { called = true; }
  public void onInflate(Context context, AttributeSet attrs, Bundle state) {
    onInflate(attrs, state);
    called = true;
    if (activity != null) onInflate(activity, attrs, state);
  }

  // -- Its lifecycle, for the app to override

  public void onAttachFragment(Fragment child) {}
  public void onAttach(Context context) {
    called = true;
    if (activity != null) onAttach(activity);
  }
  @Deprecated public void onAttach(Activity activity) { called = true; }
  public Animator onCreateAnimator(int transit, boolean enter, int nextAnim) { return null; }
  public void onCreate(Bundle state) {
    called = true;
    if (children == null) restoreChildren(state);
    else if (children.state < Fragments.CREATED) children.dispatch(Fragments.CREATED);
  }
  public void onActivityCreated(Bundle state) { called = true; }
  public void onViewStateRestored(Bundle state) { called = true; }
  public void onStart() {
    called = true;
    if (loaders == null) loaders = manager.keptLoaders(this);
    if (loaders != null) loaders.start();
  }
  public void onResume() { called = true; }
  public void onSaveInstanceState(Bundle out) {}
  public void onPause() { called = true; }
  public void onStop() { called = true; }
  public void onDestroyView() { called = true; }
  public void onDestroy() {
    called = true;
    if (loaders != null && !activity.isChangingConfigurations()) loaders.destroy();
  }
  public void onDetach() { called = true; }
  @Override public void onConfigurationChanged(Configuration c) { called = true; }
  @Override public void onLowMemory() { called = true; }
  @Override public void onTrimMemory(int level) { called = true; }
  public void onMultiWindowModeChanged(boolean in, Configuration c) { onMultiWindowModeChanged(in); }
  @Deprecated public void onMultiWindowModeChanged(boolean in) {}
  public void onPictureInPictureModeChanged(boolean in, Configuration c) { onPictureInPictureModeChanged(in); }
  @Deprecated public void onPictureInPictureModeChanged(boolean in) {}

  public void onCreateOptionsMenu(Menu menu, MenuInflater inflater) {}
  public void onPrepareOptionsMenu(Menu menu) {}
  public void onDestroyOptionsMenu() {}
  public boolean onOptionsItemSelected(MenuItem item) { return false; }
  public void onOptionsMenuClosed(Menu menu) {}
  @Override public void onCreateContextMenu(ContextMenu menu, View v, ContextMenu.ContextMenuInfo info) { getActivity().onCreateContextMenu(menu, v, info); }
  public void registerForContextMenu(View view) { view.setOnCreateContextMenuListener(this); }
  public void unregisterForContextMenu(View view) { view.setOnCreateContextMenuListener(null); }
  public boolean onContextItemSelected(MenuItem item) { return false; }

  // -- The same, called by Fragments

  private void did(String what) { if (!called) throw new SuperNotCalledException("Fragment " + this + " did not call through to super." + what + "()"); }

  void attach(Activity to) {
    called = false;
    onAttach((Context) to);
    did("onAttach");
  }
  void create(Bundle state) {
    called = false;
    onCreate(state);
    did("onCreate");
  }
  void restoreChildren(Bundle state) {
    Bundle saved = state == null ? null : state.getBundle("android:fragments");
    if (saved == null) return;
    children = new Fragments(activity, this);
    children.restore(saved);
    children.dispatch(Fragments.CREATED);
  }
  void activityCreated(Bundle state) {
    called = false;
    onActivityCreated(state);
    did("onActivityCreated");
    if (children != null) children.dispatch(Fragments.VIEW);
  }
  void restoreView(Bundle state) {
    if (viewState != null) {
      view.restoreHierarchyState(viewState);
      viewState = null;
    }
    called = false;
    onViewStateRestored(state);
    did("onViewStateRestored");
  }
  SparseArray<Parcelable> saveView() {
    SparseArray<Parcelable> all = new SparseArray<>();
    view.saveHierarchyState(all);
    return all.size() == 0 ? null : all;
  }
  void saveTo(Bundle out) {
    onSaveInstanceState(out);
    Bundle b = children == null ? null : children.save();
    if (b != null) out.putBundle("android:fragments", b);
  }
  void start() {
    if (children != null) children.executePendingTransactions();
    called = false;
    onStart();
    did("onStart");
    if (children != null) children.dispatch(Fragments.STARTED);
  }
  void resume() {
    if (children != null) children.executePendingTransactions();
    called = false;
    onResume();
    did("onResume");
    if (children != null) {
      children.dispatch(Fragments.RESUMED);
      children.executePendingTransactions();
    }
  }
  void pause() {
    if (children != null) children.dispatch(Fragments.STARTED);
    called = false;
    onPause();
    did("onPause");
  }
  void stop(boolean retaining) {
    if (children != null) children.dispatch(Fragments.VIEW);
    called = false;
    onStop();
    did("onStop");
    if (loaders != null) { if (retaining) loaders.retain(); else loaders.stop(); }
  }
  void destroyView() {
    if (children != null) children.dispatch(Fragments.CREATED);
    called = false;
    onDestroyView();
    did("onDestroyView");
  }
  void destroy() {
    if (children != null) children.dispatch(Fragments.GONE);
    called = false;
    onDestroy();
    did("onDestroy");
    children = null;
  }
  void detach() {
    called = false;
    onDetach();
    did("onDetach");
    inflater = null;
    if (children != null) { // kept: its own children are made again
      children.dispatch(Fragments.GONE);
      children = null;
    }
  }
  void release() {
    activity = null;
    parentFragment = null;
    manager = null;
  }
  /** Removed for good: it could be added again as a new one. */
  void forget() {
    release();
    index = -1;
    id = container = nesting = 0;
    tag = null;
    isAdded = removing = fromLayout = inLayout = restored = hidden = detached = kept = false;
    loaders = null;
  }

  private boolean menus() { return hasMenu && menuVisible; }
  boolean createMenu(Menu menu, MenuInflater inflater) {
    if (hidden) return false;
    if (menus()) onCreateOptionsMenu(menu, inflater);
    return menus() | (children != null && children.createMenu(menu, inflater));
  }
  boolean prepareMenu(Menu menu) {
    if (hidden) return false;
    if (menus()) onPrepareOptionsMenu(menu);
    return menus() | (children != null && children.prepareMenu(menu));
  }
  boolean selected(MenuItem item, boolean context) {
    if (hidden) return false;
    if (context ? onContextItemSelected(item) : menus() && onOptionsItemSelected(item)) return true;
    return children != null && children.selected(item, context);
  }
  void menuClosed(Menu menu) {
    if (hidden) return;
    if (menus()) onOptionsMenuClosed(menu);
    if (children != null) children.menuClosed(menu);
  }
  void configured(Configuration c) {
    onConfigurationChanged(c);
    if (children != null) children.configured(c);
  }
  void trimmed(int level) {
    onTrimMemory(level);
    if (children != null) children.trimmed(level);
  }

  // -- Transitions. They are kept for the app to read; fragments change without one here.

  public void setEnterTransition(Transition t) { transitions[0] = t; }
  public Transition getEnterTransition() { return (Transition) transitions[0]; }
  public void setReturnTransition(Transition t) { transitions[1] = t; }
  public Transition getReturnTransition() { return (Transition) (transitions[1] == null ? transitions[0] : transitions[1]); }
  public void setExitTransition(Transition t) { transitions[2] = t; }
  public Transition getExitTransition() { return (Transition) transitions[2]; }
  public void setReenterTransition(Transition t) { transitions[3] = t; }
  public Transition getReenterTransition() { return (Transition) (transitions[3] == null ? transitions[2] : transitions[3]); }
  public void setSharedElementEnterTransition(Transition t) { transitions[4] = t; }
  public Transition getSharedElementEnterTransition() { return (Transition) transitions[4]; }
  public void setSharedElementReturnTransition(Transition t) { transitions[5] = t; }
  public Transition getSharedElementReturnTransition() { return (Transition) (transitions[5] == null ? transitions[4] : transitions[5]); }
  public void setEnterSharedElementCallback(SharedElementCallback callback) {}
  public void setExitSharedElementCallback(SharedElementCallback callback) {}
  public void setAllowEnterTransitionOverlap(boolean allow) { enterOverlap = allow; }
  public boolean getAllowEnterTransitionOverlap() { return enterOverlap == null || enterOverlap; }
  public void setAllowReturnTransitionOverlap(boolean allow) { returnOverlap = allow; }
  public boolean getAllowReturnTransitionOverlap() { return returnOverlap == null || returnOverlap; }
  public void postponeEnterTransition() {}
  public void startPostponedEnterTransition() {}

  public void dump(String prefix, FileDescriptor fd, PrintWriter out, String[] args) {
    out.println(prefix + "mFragmentId=#" + Integer.toHexString(id) + " mContainerId=#" + Integer.toHexString(container) + " mTag=" + tag);
    out.println(prefix + "mState=" + state + " mIndex=" + index + " mBackStackNesting=" + nesting);
    out.println(prefix + "mAdded=" + isAdded + " mRemoving=" + removing + " mFromLayout=" + fromLayout + " mInLayout=" + inLayout);
    out.println(prefix + "mHidden=" + hidden + " mDetached=" + detached + " mMenuVisible=" + menuVisible + " mHasMenu=" + hasMenu);
    if (arguments != null) out.println(prefix + "mArguments=" + arguments);
    if (view != null) out.println(prefix + "mView=" + view);
    if (children != null) children.dump(prefix + "  ", fd, out, args);
  }
}
