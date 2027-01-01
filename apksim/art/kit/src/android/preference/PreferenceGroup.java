package android.preference;

import android.content.Context;
import android.os.Bundle;
import android.text.TextUtils;
import android.util.AttributeSet;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;

/** Preferences under one heading or on one screen. */
public abstract class PreferenceGroup extends Preference {
  private final List<Preference> all = new ArrayList<>();
  private boolean asAdded = true, attached;
  private int next;

  public PreferenceGroup(Context context, AttributeSet attrs) { this(context, attrs, 0); }
  public PreferenceGroup(Context context, AttributeSet attrs, int style) { this(context, attrs, style, 0); }
  public PreferenceGroup(Context context, AttributeSet attrs, int style, int resource) {
    super(context, attrs, style, resource);
    Values v = new Values(context, attrs, style, resource, android.R.attr.orderingFromXml);
    asAdded = v.flag(android.R.attr.orderingFromXml, true);
    v.done();
  }

  public void setOrderingAsAdded(boolean on) { asAdded = on; }
  public boolean isOrderingAsAdded() { return asAdded; }
  public void addItemFromInflater(Preference p) { addPreference(p); }
  public int getPreferenceCount() { return all.size(); }
  public Preference getPreference(int index) { return all.get(index); }

  public boolean addPreference(Preference p) {
    if (all.contains(p)) return true;
    if (p.getOrder() == DEFAULT_ORDER) {
      if (asAdded) p.setOrder(next++);
      if (p instanceof PreferenceGroup g) g.setOrderingAsAdded(asAdded);
    }
    if (!onPrepareAddPreference(p)) return false;
    synchronized (this) {
      int at = Collections.binarySearch(all, p);
      all.add(at < 0 ? -at - 1 : at, p);
    }
    p.attachedToHierarchy(getPreferenceManager(), p.id != 0 ? p.id : getPreferenceManager().nextId());
    p.assignParent(this);
    if (attached) p.onAttachedToActivity();
    notifyHierarchyChanged();
    return true;
  }
  public boolean removePreference(Preference p) {
    boolean was = drop(p);
    notifyHierarchyChanged();
    return was;
  }
  private boolean drop(Preference p) {
    synchronized (this) {
      p.onPrepareForRemoval();
      if (p.getParent() == this) p.assignParent(null);
      return all.remove(p);
    }
  }
  public void removeAll() {
    for (Preference p : new ArrayList<>(all)) drop(p);
    notifyHierarchyChanged();
  }
  protected boolean onPrepareAddPreference(Preference p) {
    p.onParentChanged(this, shouldDisableDependents());
    return true;
  }
  public Preference findPreference(CharSequence key) {
    if (TextUtils.equals(getKey(), key)) return this;
    for (Preference p : all) {
      if (p.getKey() != null && p.getKey().contentEquals(key)) return p;
      if (p instanceof PreferenceGroup g) {
        Preference found = g.findPreference(key);
        if (found != null) return found;
      }
    }
    return null;
  }
  protected boolean isOnSameScreenAsChildren() { return true; }
  @Override protected void onAttachedToActivity() {
    super.onAttachedToActivity();
    attached = true;
    for (Preference p : new ArrayList<>(all)) p.onAttachedToActivity();
  }
  @Override protected void onPrepareForRemoval() {
    super.onPrepareForRemoval();
    attached = false;
  }
  @Override public void notifyDependencyChange(boolean disable) {
    super.notifyDependencyChange(disable);
    for (Preference p : new ArrayList<>(all)) p.onParentChanged(this, disable);
  }
  void sort() { synchronized (this) { Collections.sort(all); } }
  @Override protected void dispatchSaveInstanceState(Bundle container) {
    super.dispatchSaveInstanceState(container);
    for (Preference p : all) p.dispatchSaveInstanceState(container);
  }
  @Override protected void dispatchRestoreInstanceState(Bundle container) {
    super.dispatchRestoreInstanceState(container);
    for (Preference p : all) p.dispatchRestoreInstanceState(container);
  }
}
