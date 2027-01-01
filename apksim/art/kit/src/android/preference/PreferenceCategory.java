package android.preference;

import android.content.Context;
import android.util.AttributeSet;

/** A heading with the preferences under it. */
public class PreferenceCategory extends PreferenceGroup {
  public PreferenceCategory(Context context) { this(context, null); }
  public PreferenceCategory(Context context, AttributeSet attrs) { this(context, attrs, android.R.attr.preferenceCategoryStyle); }
  public PreferenceCategory(Context context, AttributeSet attrs, int style) { this(context, attrs, style, 0); }
  public PreferenceCategory(Context context, AttributeSet attrs, int style, int resource) { super(context, attrs, style, resource); }
  @Override protected boolean onPrepareAddPreference(Preference p) {
    if (p instanceof PreferenceCategory) throw new IllegalArgumentException("Cannot add a PreferenceCategory directly to a PreferenceCategory");
    return super.onPrepareAddPreference(p);
  }
  @Override public boolean isEnabled() { return false; } // it is a heading, and nobody selects it
  @Override public boolean shouldDisableDependents() { return !super.isEnabled(); }
}
