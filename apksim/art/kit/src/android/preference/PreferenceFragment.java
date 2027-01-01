package android.preference;

import android.R.attr;
import android.app.Fragment;
import android.content.Context;
import android.content.Intent;
import android.os.Bundle;
import android.os.Handler;
import android.view.LayoutInflater;
import android.view.View;
import android.view.ViewGroup;
import android.widget.ListView;

/** A fragment that shows preferences. */
public abstract class PreferenceFragment extends Fragment implements PreferenceManager.OnPreferenceTreeClickListener {
  public interface OnPreferenceStartFragmentCallback { boolean onPreferenceStartFragment(PreferenceFragment caller, Preference pref); }

  private static final String TAG = "android:preferences";
  private final Handler handler = new Handler();
  private final Runnable bind = this::bind;
  private PreferenceManager manager;
  private ListView list;
  private boolean ready, shown;
  private int layout;

  @Override public void onCreate(Bundle state) {
    super.onCreate(state);
    manager = new PreferenceManager(getActivity(), 100);
    manager.fragment = this;
    Values v = new Values(getActivity(), null, attr.preferenceFragmentStyle, 0, attr.layout);
    layout = v.res(attr.layout);
    v.done();
    if (layout == 0) layout = getResources().getIdentifier("preference_list_fragment", "layout", "android");
  }
  @Override public View onCreateView(LayoutInflater inflater, ViewGroup container, Bundle state) { return inflater.inflate(layout, container, false); }
  @Override public void onViewCreated(View view, Bundle state) { super.onViewCreated(view, state); }
  @Override public void onActivityCreated(Bundle state) {
    super.onActivityCreated(state);
    if (ready) bind();
    shown = true;
    if (state == null) return;
    Bundle kept = state.getBundle(TAG);
    PreferenceScreen s = getPreferenceScreen();
    if (kept != null && s != null) s.restoreHierarchyState(kept);
  }
  @Override public void onStart() {
    super.onStart();
    manager.treeListener = this;
  }
  @Override public void onStop() {
    super.onStop();
    manager.treeListener = null;
  }
  @Override public void onDestroyView() {
    if (list != null) list.setOnKeyListener(null);
    list = null;
    handler.removeCallbacks(bind);
    super.onDestroyView();
  }
  @Override public void onDestroy() {
    super.onDestroy();
    manager.activityDestroyed();
  }
  @Override public void onSaveInstanceState(Bundle out) {
    super.onSaveInstanceState(out);
    PreferenceScreen s = getPreferenceScreen();
    if (s == null) return;
    Bundle b = new Bundle();
    s.saveHierarchyState(b);
    out.putBundle(TAG, b);
  }
  @Override public void onActivityResult(int request, int result, Intent data) {
    super.onActivityResult(request, result, data);
    manager.activityResult(request, result, data);
  }

  public PreferenceManager getPreferenceManager() { return manager; }
  public void setPreferenceScreen(PreferenceScreen screen) {
    if (!manager.setPreferences(screen) || screen == null) return;
    ready = true;
    if (!shown || handler.hasCallbacks(bind)) return;
    handler.post(bind);
  }
  public PreferenceScreen getPreferenceScreen() { return manager.getPreferenceScreen(); }
  public void addPreferencesFromIntent(Intent intent) { throw new UnsupportedOperationException("PreferenceFragment.addPreferencesFromIntent"); }
  public void addPreferencesFromResource(int resource) {
    if (manager == null) throw new RuntimeException("This should be called after super.onCreate.");
    setPreferenceScreen(manager.inflate(getActivity(), resource, getPreferenceScreen()));
  }
  @Override public boolean onPreferenceTreeClick(PreferenceScreen screen, Preference p) {
    return p.getFragment() != null && getActivity() instanceof OnPreferenceStartFragmentCallback to && to.onPreferenceStartFragment(this, p);
  }
  public Preference findPreference(CharSequence key) { return manager == null ? null : manager.findPreference(key); }

  private void bind() {
    PreferenceScreen s = getPreferenceScreen();
    View root = getView();
    if (s == null || root == null) return;
    if (list == null && !(root.findViewById(android.R.id.list) instanceof ListView)) throw new RuntimeException("Your content must have a ListView whose id attribute is 'android.R.id.list'");
    list = root.findViewById(android.R.id.list);
    s.bind(list);
  }
}
