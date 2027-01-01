package android.preference;

import android.R.attr;
import android.app.AlertDialog;
import android.content.Context;
import android.content.res.TypedArray;
import android.os.Parcelable;
import android.util.AttributeSet;
import java.util.HashSet;
import java.util.Set;

/** Any of several values, checked in a dialog. */
public class MultiSelectListPreference extends DialogPreference {
  private CharSequence[] entries, values;
  private final Set<String> chosen = new HashSet<>(), now = new HashSet<>();
  private boolean changed;

  public MultiSelectListPreference(Context context) { this(context, null); }
  public MultiSelectListPreference(Context context, AttributeSet attrs) { this(context, attrs, attr.dialogPreferenceStyle); }
  public MultiSelectListPreference(Context context, AttributeSet attrs, int style) { this(context, attrs, style, 0); }
  public MultiSelectListPreference(Context context, AttributeSet attrs, int style, int resource) {
    super(context, attrs, style, resource);
    Values v = new Values(context, attrs, style, resource, attr.entries, attr.entryValues);
    entries = v.texts(attr.entries);
    values = v.texts(attr.entryValues);
    v.done();
  }
  public void setEntries(CharSequence[] to) { entries = to; }
  public void setEntries(int res) { entries = getContext().getResources().getTextArray(res); }
  public CharSequence[] getEntries() { return entries; }
  public void setEntryValues(CharSequence[] to) { values = to; }
  public void setEntryValues(int res) { values = getContext().getResources().getTextArray(res); }
  public CharSequence[] getEntryValues() { return values; }
  public void setValues(Set<String> to) {
    chosen.clear();
    chosen.addAll(to);
    persistStringSet(new HashSet<>(to));
  }
  public Set<String> getValues() { return chosen; }
  public int findIndexOfValue(String v) {
    if (v != null && values != null) for (int i = values.length - 1; i >= 0; i--) if (values[i].equals(v)) return i;
    return -1;
  }
  @Override protected void onPrepareDialogBuilder(AlertDialog.Builder b) {
    super.onPrepareDialogBuilder(b);
    if (entries == null || values == null) throw new IllegalStateException("MultiSelectListPreference requires an entries array and an entryValues array.");
    boolean[] checked = new boolean[values.length];
    for (int i = 0; i < checked.length; i++) checked[i] = chosen.contains(values[i].toString());
    b.setMultiChoiceItems(entries, checked, (dialog, which, on) -> changed |= on ? now.add(values[which].toString()) : now.remove(values[which].toString()));
    now.clear();
    now.addAll(chosen);
  }
  @Override protected void onDialogClosed(boolean positive) {
    super.onDialogClosed(positive);
    if (positive && changed) {
      Set<String> to = new HashSet<>(now);
      if (callChangeListener(to)) setValues(to);
    }
    changed = false;
  }
  @Override protected Object onGetDefaultValue(TypedArray a, int index) {
    Set<String> out = new HashSet<>();
    for (CharSequence s : a.getTextArray(index)) out.add(s.toString());
    return out;
  }
  @SuppressWarnings("unchecked") @Override protected void onSetInitialValue(boolean restore, Object v) { setValues(restore ? getPersistedStringSet(chosen) : (Set<String>) v); }
  @Override protected Parcelable onSaveInstanceState() {
    Parcelable above = super.onSaveInstanceState();
    return isPersistent() ? above : new Kept(above, new org.json.JSONArray(chosen).toString());
  }
  @Override protected void onRestoreInstanceState(Parcelable state) {
    if (!(state instanceof Kept k)) {
      super.onRestoreInstanceState(state);
      return;
    }
    super.onRestoreInstanceState(k.getSuperState());
    Set<String> out = new HashSet<>();
    try {
      org.json.JSONArray a = new org.json.JSONArray(k.value);
      for (int i = 0; i < a.length(); i++) out.add(a.getString(i));
    } catch (org.json.JSONException e) { throw new IllegalStateException(e); }
    setValues(out);
  }
}
