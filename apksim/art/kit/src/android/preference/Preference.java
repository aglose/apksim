package android.preference;

import android.R.attr;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.res.TypedArray;
import android.graphics.drawable.Drawable;
import android.os.Bundle;
import android.os.Parcel;
import android.os.Parcelable;
import android.text.TextUtils;
import android.util.AttributeSet;
import android.view.AbsSavedState;
import android.view.LayoutInflater;
import android.view.View;
import android.view.ViewGroup;
import android.widget.ImageView;
import android.widget.TextView;
import java.util.ArrayList;
import java.util.List;
import java.util.Set;

/** One row of a settings screen, and the value it keeps. */
public class Preference implements Comparable<Preference> {
  public static final int DEFAULT_ORDER = Integer.MAX_VALUE;

  public interface OnPreferenceChangeListener { boolean onPreferenceChange(Preference preference, Object newValue); }
  public interface OnPreferenceClickListener { boolean onPreferenceClick(Preference preference); }

  public static class BaseSavedState extends AbsSavedState {
    public BaseSavedState(Parcel source) { super(source); }
    public BaseSavedState(Parcelable superState) { super(superState); }
    public static final Parcelable.Creator<BaseSavedState> CREATOR = new Parcelable.Creator<>() {
      @Override public BaseSavedState createFromParcel(Parcel in) { return new BaseSavedState(in); }
      @Override public BaseSavedState[] newArray(int size) { return new BaseSavedState[size]; }
    };
  }

  private final Context context;
  private PreferenceManager manager;
  private PreferenceDataStore store;
  private OnPreferenceChangeListener changeListener;
  private OnPreferenceClickListener clickListener;
  private int order = DEFAULT_ORDER, titleRes, iconRes, layout, widget;
  private CharSequence title, summary;
  private Drawable icon;
  private String key, fragment, dependency;
  private Intent intent;
  private Bundle extras;
  private boolean enabled = true, selectable = true, required, persistent = true, dependencyMet = true, parentMet = true, shade = true, singleLine = true, iconSpace, recycle = true;
  private Object defaultValue;
  private List<Preference> dependents;
  private PreferenceGroup parent;
  private boolean called;
  Runnable changed, rebuilt; // what the list that shows it does
  long id;

  public Preference(Context context) { this(context, null); }
  public Preference(Context context, AttributeSet attrs) { this(context, attrs, attr.preferenceStyle); }
  public Preference(Context context, AttributeSet attrs, int style) { this(context, attrs, style, 0); }
  public Preference(Context context, AttributeSet attrs, int style, int resource) {
    this.context = context;
    Values v = new Values(context, attrs, style, resource, attr.icon, attr.key, attr.title, attr.summary, attr.order, attr.fragment, attr.layout, attr.widgetLayout,
        attr.enabled, attr.selectable, attr.persistent, attr.dependency, attr.defaultValue, attr.shouldDisableView, attr.singleLineTitle, attr.iconSpaceReserved, attr.recycleEnabled);
    iconRes = v.res(attr.icon);
    key = v.string(attr.key);
    titleRes = v.res(attr.title);
    title = v.text(attr.title);
    summary = v.text(attr.summary);
    order = v.number(attr.order, order);
    fragment = v.string(attr.fragment);
    layout = v.res(attr.layout);
    if (layout == 0) layout = android.R.layout.preference_category;
    widget = v.res(attr.widgetLayout);
    enabled = v.flag(attr.enabled, true);
    selectable = v.flag(attr.selectable, true);
    persistent = v.flag(attr.persistent, true);
    dependency = v.string(attr.dependency);
    if (v.has(attr.defaultValue)) defaultValue = onGetDefaultValue(v.array, v.at(attr.defaultValue));
    shade = v.flag(attr.shouldDisableView, true);
    singleLine = v.flag(attr.singleLineTitle, true);
    iconSpace = v.flag(attr.iconSpaceReserved, false);
    recycle = v.flag(attr.recycleEnabled, true);
    v.done();
  }

  protected Object onGetDefaultValue(TypedArray a, int index) { return null; }

  public Context getContext() { return context; }
  public void setIntent(Intent intent) { this.intent = intent; }
  public Intent getIntent() { return intent; }
  public void setFragment(String fragment) { this.fragment = fragment; }
  public String getFragment() { return fragment; }
  public Bundle getExtras() { return extras == null ? extras = new Bundle() : extras; }
  public Bundle peekExtras() { return extras; }
  public void setLayoutResource(int id) {
    if (id != layout) recycle = false;
    layout = id;
  }
  public int getLayoutResource() { return layout; }
  public void setWidgetLayoutResource(int id) {
    if (id != widget) recycle = false;
    widget = id;
  }
  public int getWidgetLayoutResource() { return widget; }

  public View getView(View reuse, ViewGroup parent) {
    if (reuse == null) reuse = onCreateView(parent);
    onBindView(reuse);
    return reuse;
  }
  protected View onCreateView(ViewGroup parent) {
    LayoutInflater inflater = (LayoutInflater) context.getSystemService(Context.LAYOUT_INFLATER_SERVICE);
    View view = inflater.inflate(layout, parent, false);
    ViewGroup frame = view.findViewById(android.R.id.widget_frame);
    if (frame != null) {
      if (widget != 0) inflater.inflate(widget, frame);
      else frame.setVisibility(View.GONE);
    }
    return view;
  }
  protected void onBindView(View view) {
    TextView t = view.findViewById(android.R.id.title);
    if (t != null) {
      t.setVisibility(TextUtils.isEmpty(getTitle()) ? View.GONE : View.VISIBLE);
      if (!TextUtils.isEmpty(getTitle())) {
        t.setText(getTitle());
        t.setSingleLine(singleLine);
      }
    }
    TextView s = view.findViewById(android.R.id.summary);
    if (s != null) {
      s.setVisibility(TextUtils.isEmpty(getSummary()) ? View.GONE : View.VISIBLE);
      if (!TextUtils.isEmpty(getSummary())) s.setText(getSummary());
    }
    ImageView i = view.findViewById(android.R.id.icon);
    if (iconRes != 0 && icon == null) icon = context.getDrawable(iconRes);
    int hidden = iconSpace ? View.INVISIBLE : View.GONE;
    if (i != null) {
      if (icon != null) i.setImageDrawable(icon);
      i.setVisibility(icon != null ? View.VISIBLE : hidden);
    }
    View frame = view.findViewById(android.R.id.icon_frame);
    if (frame != null) frame.setVisibility(icon != null ? View.VISIBLE : hidden);
    if (shade) enable(view, isEnabled());
  }
  private static void enable(View v, boolean on) {
    v.setEnabled(on);
    if (v instanceof ViewGroup g) for (int i = g.getChildCount() - 1; i >= 0; i--) enable(g.getChildAt(i), on);
  }

  public void setOrder(int order) {
    if (order == this.order) return;
    this.order = order;
    notifyHierarchyChanged();
  }
  public int getOrder() { return order; }
  public void setTitle(CharSequence title) {
    if (TextUtils.equals(title, this.title) && (title == null) == (this.title == null)) return;
    titleRes = 0;
    this.title = title;
    notifyChanged();
  }
  public void setTitle(int res) {
    setTitle(context.getString(res));
    titleRes = res;
  }
  public int getTitleRes() { return titleRes; }
  public CharSequence getTitle() { return title; }
  public void setIcon(Drawable icon) {
    if (icon == null && this.icon == null || icon != null && this.icon == icon) return;
    this.icon = icon;
    iconRes = 0;
    notifyChanged();
  }
  public void setIcon(int res) {
    if (iconRes == res) return;
    setIcon(context.getDrawable(res));
    iconRes = res;
  }
  public Drawable getIcon() {
    if (icon == null && iconRes != 0) icon = context.getDrawable(iconRes);
    return icon;
  }
  public CharSequence getSummary() { return summary; }
  public void setSummary(CharSequence summary) {
    if (TextUtils.equals(summary, this.summary) && (summary == null) == (this.summary == null)) return;
    this.summary = summary;
    notifyChanged();
  }
  public void setSummary(int res) { setSummary(context.getString(res)); }
  public void setEnabled(boolean on) {
    if (enabled == on) return;
    enabled = on;
    notifyDependencyChange(shouldDisableDependents());
    notifyChanged();
  }
  public boolean isEnabled() { return enabled && dependencyMet && parentMet; }
  public void setSelectable(boolean on) {
    if (selectable == on) return;
    selectable = on;
    notifyChanged();
  }
  public boolean isSelectable() { return selectable; }
  public void setShouldDisableView(boolean on) {
    shade = on;
    notifyChanged();
  }
  public boolean getShouldDisableView() { return shade; }
  public void setRecycleEnabled(boolean on) {
    recycle = on;
    notifyChanged();
  }
  public boolean isRecycleEnabled() { return recycle; }
  public void setSingleLineTitle(boolean on) {
    singleLine = on;
    notifyChanged();
  }
  public boolean isSingleLineTitle() { return singleLine; }
  public void setIconSpaceReserved(boolean on) {
    iconSpace = on;
    notifyChanged();
  }
  public boolean isIconSpaceReserved() { return iconSpace; }

  protected void onClick() {}
  public void setKey(String key) {
    this.key = key;
    if (required && !hasKey()) requireKey();
  }
  public String getKey() { return key; }
  void requireKey() {
    if (key == null) throw new IllegalStateException("Preference does not have a key assigned.");
    required = true;
  }
  public boolean hasKey() { return !TextUtils.isEmpty(key); }
  public boolean isPersistent() { return persistent; }
  protected boolean shouldPersist() { return manager != null && persistent && hasKey(); }
  public void setPersistent(boolean on) { persistent = on; }

  protected boolean callChangeListener(Object value) { return changeListener == null || changeListener.onPreferenceChange(this, value); }
  public void setOnPreferenceChangeListener(OnPreferenceChangeListener l) { changeListener = l; }
  public OnPreferenceChangeListener getOnPreferenceChangeListener() { return changeListener; }
  public void setOnPreferenceClickListener(OnPreferenceClickListener l) { clickListener = l; }
  public OnPreferenceClickListener getOnPreferenceClickListener() { return clickListener; }

  void performClick(PreferenceScreen screen) {
    if (!isEnabled()) return;
    onClick();
    if (clickListener != null && clickListener.onPreferenceClick(this)) return;
    PreferenceManager m = getPreferenceManager();
    if (m != null && screen != null && m.treeListener != null && m.treeListener.onPreferenceTreeClick(screen, this)) return;
    if (intent != null) getContext().startActivity(intent);
  }

  public SharedPreferences getSharedPreferences() { return manager == null || getPreferenceDataStore() != null ? null : manager.getSharedPreferences(); }
  public SharedPreferences.Editor getEditor() { return manager == null || getPreferenceDataStore() != null ? null : manager.getEditor(); }
  public boolean shouldCommit() { return manager != null && manager.shouldCommit(); }
  public void setPreferenceDataStore(PreferenceDataStore store) { this.store = store; }
  public PreferenceDataStore getPreferenceDataStore() { return store != null ? store : manager == null ? null : manager.getPreferenceDataStore(); }

  @Override public int compareTo(Preference other) {
    if (order != other.order) return Integer.compare(order, other.order);
    if (title == other.title) return 0;
    if (title == null) return 1;
    if (other.title == null) return -1;
    return title.toString().compareToIgnoreCase(other.title.toString());
  }

  protected void notifyChanged() { if (changed != null) changed.run(); }
  protected void notifyHierarchyChanged() { if (rebuilt != null) rebuilt.run(); }
  public PreferenceManager getPreferenceManager() { return manager; }
  protected void onAttachedToHierarchy(PreferenceManager manager) {
    this.manager = manager;
    if (id == 0) id = manager.nextId();
    initial();
  }
  void attachedToHierarchy(PreferenceManager manager, long id) {
    this.id = id;
    onAttachedToHierarchy(manager);
  }
  protected void onAttachedToActivity() { registerDependency(); }
  void assignParent(PreferenceGroup parent) { this.parent = parent; }
  public PreferenceGroup getParent() { return parent; }

  private void registerDependency() {
    if (TextUtils.isEmpty(dependency)) return;
    Preference on = findPreferenceInHierarchy(dependency);
    if (on == null) throw new IllegalStateException("Dependency \"" + dependency + "\" not found for preference \"" + key + "\" (title: \"" + title + "\"");
    if (on.dependents == null) on.dependents = new ArrayList<>();
    on.dependents.add(this);
    onDependencyChanged(on, on.shouldDisableDependents());
  }
  private void unregisterDependency() {
    Preference on = dependency == null ? null : findPreferenceInHierarchy(dependency);
    if (on != null && on.dependents != null) on.dependents.remove(this);
  }
  protected Preference findPreferenceInHierarchy(String key) { return TextUtils.isEmpty(key) || manager == null ? null : manager.findPreference(key); }
  public void notifyDependencyChange(boolean disable) {
    if (dependents != null) for (Preference p : new ArrayList<>(dependents)) p.onDependencyChanged(this, disable);
  }
  public void onDependencyChanged(Preference on, boolean disable) {
    if (dependencyMet != disable) return;
    dependencyMet = !disable;
    notifyDependencyChange(shouldDisableDependents());
    notifyChanged();
  }
  public void onParentChanged(Preference parent, boolean disable) {
    if (parentMet != disable) return;
    parentMet = !disable;
    notifyDependencyChange(shouldDisableDependents());
    notifyChanged();
  }
  public boolean shouldDisableDependents() { return !isEnabled(); }
  public void setDependency(String key) {
    unregisterDependency();
    dependency = key;
    registerDependency();
  }
  public String getDependency() { return dependency; }
  protected void onPrepareForRemoval() { unregisterDependency(); }

  public void setDefaultValue(Object value) { defaultValue = value; }
  private void initial() {
    if (getPreferenceDataStore() != null) onSetInitialValue(true, defaultValue);
    else if (shouldPersist() && getSharedPreferences().contains(key)) onSetInitialValue(true, null);
    else if (defaultValue != null) onSetInitialValue(false, defaultValue);
  }
  protected void onSetInitialValue(boolean restore, Object value) {}

  private boolean save(java.util.function.Consumer<PreferenceDataStore> into, java.util.function.Consumer<SharedPreferences.Editor> edit) {
    PreferenceDataStore s = getPreferenceDataStore();
    if (s != null) {
      into.accept(s);
      return true;
    }
    SharedPreferences.Editor e = manager.getEditor();
    edit.accept(e);
    if (manager.shouldCommit()) e.apply();
    return true;
  }
  protected boolean persistString(String v) {
    if (!shouldPersist()) return false;
    if (TextUtils.equals(v, getPersistedString(null))) return true;
    return save(s -> s.putString(key, v), e -> e.putString(key, v));
  }
  protected String getPersistedString(String otherwise) {
    if (!shouldPersist()) return otherwise;
    PreferenceDataStore s = getPreferenceDataStore();
    return s != null ? s.getString(key, otherwise) : manager.getSharedPreferences().getString(key, otherwise);
  }
  public boolean persistStringSet(Set<String> v) {
    if (!shouldPersist()) return false;
    if (v.equals(getPersistedStringSet(null))) return true;
    return save(s -> s.putStringSet(key, v), e -> e.putStringSet(key, v));
  }
  public Set<String> getPersistedStringSet(Set<String> otherwise) {
    if (!shouldPersist()) return otherwise;
    PreferenceDataStore s = getPreferenceDataStore();
    return s != null ? s.getStringSet(key, otherwise) : manager.getSharedPreferences().getStringSet(key, otherwise);
  }
  protected boolean persistInt(int v) {
    if (!shouldPersist()) return false;
    if (v == getPersistedInt(~v)) return true;
    return save(s -> s.putInt(key, v), e -> e.putInt(key, v));
  }
  protected int getPersistedInt(int otherwise) {
    if (!shouldPersist()) return otherwise;
    PreferenceDataStore s = getPreferenceDataStore();
    return s != null ? s.getInt(key, otherwise) : manager.getSharedPreferences().getInt(key, otherwise);
  }
  protected boolean persistFloat(float v) {
    if (!shouldPersist()) return false;
    if (v == getPersistedFloat(Float.NaN)) return true;
    return save(s -> s.putFloat(key, v), e -> e.putFloat(key, v));
  }
  protected float getPersistedFloat(float otherwise) {
    if (!shouldPersist()) return otherwise;
    PreferenceDataStore s = getPreferenceDataStore();
    return s != null ? s.getFloat(key, otherwise) : manager.getSharedPreferences().getFloat(key, otherwise);
  }
  protected boolean persistLong(long v) {
    if (!shouldPersist()) return false;
    if (v == getPersistedLong(~v)) return true;
    return save(s -> s.putLong(key, v), e -> e.putLong(key, v));
  }
  protected long getPersistedLong(long otherwise) {
    if (!shouldPersist()) return otherwise;
    PreferenceDataStore s = getPreferenceDataStore();
    return s != null ? s.getLong(key, otherwise) : manager.getSharedPreferences().getLong(key, otherwise);
  }
  protected boolean persistBoolean(boolean v) {
    if (!shouldPersist()) return false;
    if (v == getPersistedBoolean(!v)) return true;
    return save(s -> s.putBoolean(key, v), e -> e.putBoolean(key, v));
  }
  protected boolean getPersistedBoolean(boolean otherwise) {
    if (!shouldPersist()) return otherwise;
    PreferenceDataStore s = getPreferenceDataStore();
    return s != null ? s.getBoolean(key, otherwise) : manager.getSharedPreferences().getBoolean(key, otherwise);
  }

  @Override public String toString() {
    StringBuilder s = new StringBuilder();
    if (!TextUtils.isEmpty(getTitle())) s.append(getTitle()).append(' ');
    if (!TextUtils.isEmpty(getSummary())) s.append(getSummary()).append(' ');
    if (s.length() > 0) s.setLength(s.length() - 1);
    return s.toString();
  }

  public void saveHierarchyState(Bundle container) { dispatchSaveInstanceState(container); }
  void dispatchSaveInstanceState(Bundle container) {
    if (!hasKey()) return;
    called = false;
    Parcelable state = onSaveInstanceState();
    if (!called) throw new IllegalStateException("Derived class did not call super.onSaveInstanceState()");
    if (state != null) container.putParcelable(key, state);
  }
  protected Parcelable onSaveInstanceState() {
    called = true;
    return BaseSavedState.EMPTY_STATE;
  }
  public void restoreHierarchyState(Bundle container) { dispatchRestoreInstanceState(container); }
  void dispatchRestoreInstanceState(Bundle container) {
    Parcelable state = hasKey() ? container.getParcelable(key) : null;
    if (state == null) return;
    called = false;
    onRestoreInstanceState(state);
    if (!called) throw new IllegalStateException("Derived class did not call super.onRestoreInstanceState()");
  }
  protected void onRestoreInstanceState(Parcelable state) {
    called = true;
    if (state != BaseSavedState.EMPTY_STATE && state != null) throw new IllegalArgumentException("Wrong state class -- expecting Preference State");
  }
}
