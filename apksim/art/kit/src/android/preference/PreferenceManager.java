package android.preference;

import android.app.Activity;
import android.app.Dialog;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import java.util.ArrayList;
import java.util.List;

/** Makes a preference screen from XML, and gives its preferences the file they keep their values in. */
public class PreferenceManager {
  public static final String KEY_HAS_SET_DEFAULT_VALUES = "_has_set_default_values";
  public static final String METADATA_KEY_PREFERENCES = "android.preference";

  public interface OnPreferenceTreeClickListener { boolean onPreferenceTreeClick(PreferenceScreen screen, Preference preference); }
  public interface OnActivityResultListener { boolean onActivityResult(int requestCode, int resultCode, Intent data); }
  public interface OnActivityStopListener { void onActivityStop(); }
  public interface OnActivityDestroyListener { void onActivityDestroy(); }

  private final Context context;
  final Activity activity;
  PreferenceFragment fragment;
  OnPreferenceTreeClickListener treeListener;
  final List<Dialog> screens = new ArrayList<>();
  final List<OnActivityResultListener> results = new ArrayList<>();
  final List<OnActivityDestroyListener> destroyed = new ArrayList<>();
  private long nextId = 1;
  private int nextRequest;
  private String name;
  private int mode;
  private boolean noCommit, protectedStorage;
  private SharedPreferences preferences;
  private SharedPreferences.Editor editor;
  private PreferenceDataStore store;
  private PreferenceScreen screen;

  PreferenceManager(Activity activity, int firstRequest) {
    this.activity = activity;
    context = activity;
    nextRequest = firstRequest;
    setSharedPreferencesName(getDefaultSharedPreferencesName(context));
  }
  private PreferenceManager(Context context) {
    activity = null;
    this.context = context;
    setSharedPreferencesName(getDefaultSharedPreferencesName(context));
  }

  synchronized long nextId() { return nextId++; }
  synchronized int nextRequestCode() { return nextRequest++; }
  public PreferenceScreen createPreferenceScreen(Context context) {
    PreferenceScreen s = new PreferenceScreen(context, null);
    s.onAttachedToHierarchy(this);
    return s;
  }
  PreferenceScreen inflate(Context context, int resource, PreferenceScreen root) {
    noCommit = true;
    PreferenceScreen made = (PreferenceScreen) new Inflater(context, this).inflate(resource, root);
    made.onAttachedToHierarchy(this);
    noCommit = false;
    if (editor != null) editor.apply();
    editor = null;
    return made;
  }

  public String getSharedPreferencesName() { return name; }
  public void setSharedPreferencesName(String name) { this.name = name; preferences = null; }
  public int getSharedPreferencesMode() { return mode; }
  public void setSharedPreferencesMode(int mode) { this.mode = mode; preferences = null; }
  public void setStorageDefault() { protectedStorage = false; preferences = null; }
  public void setStorageDeviceProtected() { protectedStorage = true; preferences = null; }
  public boolean isStorageDefault() { return !protectedStorage; }
  public boolean isStorageDeviceProtected() { return protectedStorage; }
  public void setPreferenceDataStore(PreferenceDataStore store) { this.store = store; }
  public PreferenceDataStore getPreferenceDataStore() { return store; }
  public SharedPreferences getSharedPreferences() {
    if (store != null) return null;
    if (preferences == null) preferences = (protectedStorage ? context.createDeviceProtectedStorageContext() : context).getSharedPreferences(name, mode);
    return preferences;
  }
  public static SharedPreferences getDefaultSharedPreferences(Context context) { return context.getSharedPreferences(getDefaultSharedPreferencesName(context), Context.MODE_PRIVATE); }
  public static String getDefaultSharedPreferencesName(Context context) { return context.getPackageName() + "_preferences"; }
  SharedPreferences.Editor getEditor() {
    if (store != null) return null;
    if (!noCommit) return getSharedPreferences().edit();
    return editor == null ? editor = getSharedPreferences().edit() : editor;
  }
  boolean shouldCommit() { return !noCommit; }

  PreferenceScreen getPreferenceScreen() { return screen; }
  boolean setPreferences(PreferenceScreen to) {
    if (to == screen) return false;
    screen = to;
    return true;
  }
  public Preference findPreference(CharSequence key) { return screen == null ? null : screen.findPreference(key); }

  public static void setDefaultValues(Context context, int resource, boolean again) {
    setDefaultValues(context, getDefaultSharedPreferencesName(context), Context.MODE_PRIVATE, resource, again);
  }
  public static void setDefaultValues(Context context, String name, int mode, int resource, boolean again) {
    SharedPreferences done = context.getSharedPreferences(KEY_HAS_SET_DEFAULT_VALUES, Context.MODE_PRIVATE);
    if (!again && done.getBoolean(KEY_HAS_SET_DEFAULT_VALUES, false)) return;
    PreferenceManager m = new PreferenceManager(context);
    m.setSharedPreferencesName(name);
    m.setSharedPreferencesMode(mode);
    m.inflate(context, resource, null);
    done.edit().putBoolean(KEY_HAS_SET_DEFAULT_VALUES, true).apply();
  }

  void activityResult(int request, int result, Intent data) { for (OnActivityResultListener l : new ArrayList<>(results)) if (l.onActivityResult(request, result, data)) break; }
  void activityDestroyed() {
    for (OnActivityDestroyListener l : new ArrayList<>(destroyed)) l.onActivityDestroy();
    dismissScreens();
  }
  void dismissScreens() {
    List<Dialog> open = new ArrayList<>(screens);
    screens.clear();
    for (int i = open.size() - 1; i >= 0; i--) open.get(i).dismiss();
  }
}
