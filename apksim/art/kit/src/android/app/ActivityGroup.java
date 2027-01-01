package android.app;

import android.os.Bundle;

/** The embedded activities share their parent's task and window. */
@Deprecated
public class ActivityGroup extends Activity {
  private static final String STATES = "android:states";
  private final LocalActivityManager manager;

  public ActivityGroup() { this(true); }
  public ActivityGroup(boolean singleActivityMode) { manager = new LocalActivityManager(this, singleActivityMode); }
  public Activity getCurrentActivity() { return manager.getCurrentActivity(); }
  public final LocalActivityManager getLocalActivityManager() { return manager; }

  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    manager.dispatchCreate(state == null ? null : state.getBundle(STATES));
  }
  @Override protected void onResume() { super.onResume(); manager.dispatchResume(); }
  @Override protected void onPause() { super.onPause(); manager.dispatchPause(isFinishing()); }
  @Override protected void onStop() { super.onStop(); manager.dispatchStop(); }
  @Override protected void onDestroy() { super.onDestroy(); manager.dispatchDestroy(isFinishing()); }
  @Override protected void onSaveInstanceState(Bundle state) {
    super.onSaveInstanceState(state);
    Bundle children = manager.saveInstanceState();
    if (children != null) state.putBundle(STATES, children);
  }
}
