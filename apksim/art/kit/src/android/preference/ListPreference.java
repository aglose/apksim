package android.preference;

import android.R.attr;
import android.app.AlertDialog;
import android.content.Context;
import android.content.DialogInterface;
import android.content.res.TypedArray;
import android.os.Parcelable;
import android.text.TextUtils;
import android.util.AttributeSet;

/** One of several values, picked in a dialog. */
public class ListPreference extends DialogPreference {
  private CharSequence[] entries, values;
  private String value, summary;
  private int clicked;
  private boolean set;

  public ListPreference(Context context) { this(context, null); }
  public ListPreference(Context context, AttributeSet attrs) { this(context, attrs, attr.dialogPreferenceStyle); }
  public ListPreference(Context context, AttributeSet attrs, int style) { this(context, attrs, style, 0); }
  public ListPreference(Context context, AttributeSet attrs, int style, int resource) {
    super(context, attrs, style, resource);
    Values v = new Values(context, attrs, style, resource, attr.entries, attr.entryValues, attr.summary);
    entries = v.texts(attr.entries);
    values = v.texts(attr.entryValues);
    summary = v.string(attr.summary);
    v.done();
  }
  public void setEntries(CharSequence[] to) { entries = to; }
  public void setEntries(int res) { entries = getContext().getResources().getTextArray(res); }
  public CharSequence[] getEntries() { return entries; }
  public void setEntryValues(CharSequence[] to) { values = to; }
  public void setEntryValues(int res) { values = getContext().getResources().getTextArray(res); }
  public CharSequence[] getEntryValues() { return values; }
  public void setValue(String to) {
    boolean changed = !TextUtils.equals(value, to);
    if (!changed && set) return;
    value = to;
    set = true;
    persistString(to);
    if (changed) notifyChanged();
  }
  /** The summary, with the entry in place of %s. */
  @Override public CharSequence getSummary() {
    if (summary == null) return super.getSummary();
    CharSequence entry = getEntry();
    return String.format(summary, entry == null ? "" : entry);
  }
  @Override public void setSummary(CharSequence s) {
    super.setSummary(s);
    if (s == null && summary != null) summary = null;
    else if (s != null && !s.equals(summary)) summary = s.toString();
  }
  public void setValueIndex(int index) { if (values != null) setValue(values[index].toString()); }
  public String getValue() { return value; }
  public CharSequence getEntry() {
    int at = findIndexOfValue(value);
    return at >= 0 && entries != null ? entries[at] : null;
  }
  public int findIndexOfValue(String v) {
    if (v != null && values != null) for (int i = values.length - 1; i >= 0; i--) if (values[i].equals(v)) return i;
    return -1;
  }
  @Override protected void onPrepareDialogBuilder(AlertDialog.Builder b) {
    super.onPrepareDialogBuilder(b);
    if (entries == null || values == null) throw new IllegalStateException("ListPreference requires an entries array and an entryValues array.");
    clicked = findIndexOfValue(value);
    b.setSingleChoiceItems(entries, clicked, (dialog, which) -> {
      clicked = which;
      onClick(dialog, DialogInterface.BUTTON_POSITIVE);
      dialog.dismiss();
    });
    b.setPositiveButton(null, null);
  }
  @Override protected void onDialogClosed(boolean positive) {
    super.onDialogClosed(positive);
    if (!positive || clicked < 0 || values == null) return;
    String to = values[clicked].toString();
    if (callChangeListener(to)) setValue(to);
  }
  @Override protected Object onGetDefaultValue(TypedArray a, int index) { return a.getString(index); }
  @Override protected void onSetInitialValue(boolean restore, Object v) { setValue(restore ? getPersistedString(value) : (String) v); }
  @Override protected Parcelable onSaveInstanceState() {
    Parcelable above = super.onSaveInstanceState();
    return isPersistent() ? above : new Kept(above, getValue());
  }
  @Override protected void onRestoreInstanceState(Parcelable state) {
    if (state instanceof Kept k) {
      super.onRestoreInstanceState(k.getSuperState());
      setValue(k.value);
    } else super.onRestoreInstanceState(state);
  }
}
