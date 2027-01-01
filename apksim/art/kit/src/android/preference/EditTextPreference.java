package android.preference;

import android.content.Context;
import android.content.res.TypedArray;
import android.os.Bundle;
import android.os.Parcelable;
import android.text.TextUtils;
import android.util.AttributeSet;
import android.view.View;
import android.view.ViewGroup;
import android.view.ViewParent;
import android.widget.EditText;

/** A text, typed in a dialog. */
public class EditTextPreference extends DialogPreference {
  private final EditText edit;
  private String text;
  private boolean set;

  public EditTextPreference(Context context) { this(context, null); }
  public EditTextPreference(Context context, AttributeSet attrs) { this(context, attrs, android.R.attr.editTextPreferenceStyle); }
  public EditTextPreference(Context context, AttributeSet attrs, int style) { this(context, attrs, style, 0); }
  public EditTextPreference(Context context, AttributeSet attrs, int style, int resource) {
    super(context, attrs, style, resource);
    edit = new EditText(context, attrs);
    edit.setId(android.R.id.edit);
    edit.setEnabled(true); // the attribute is the preference's
  }
  public void setText(String to) {
    boolean changed = !TextUtils.equals(text, to);
    if (!changed && set) return;
    text = to;
    set = true;
    persistString(to);
    if (!changed) return;
    notifyDependencyChange(shouldDisableDependents());
    notifyChanged();
  }
  public String getText() { return text; }
  @Override protected void onBindDialogView(View view) {
    super.onBindDialogView(view);
    edit.setText(getText());
    ViewParent at = edit.getParent();
    if (at == view) return;
    if (at != null) ((ViewGroup) at).removeView(edit);
    onAddEditTextToDialogView(view, edit);
  }
  protected void onAddEditTextToDialogView(View view, EditText edit) {
    ViewGroup container = view.findViewById(0x01020311); // com.android.internal.R.id.edittext_container
    if (container != null) container.addView(edit, ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
  }
  @Override protected void onDialogClosed(boolean positive) {
    super.onDialogClosed(positive);
    if (!positive) return;
    String value = edit.getText().toString();
    if (callChangeListener(value)) setText(value);
  }
  @Override protected Object onGetDefaultValue(TypedArray a, int index) { return a.getString(index); }
  @Override protected void onSetInitialValue(boolean restore, Object value) { setText(restore ? getPersistedString(text) : (String) value); }
  @Override public boolean shouldDisableDependents() { return TextUtils.isEmpty(text) || super.shouldDisableDependents(); }
  public EditText getEditText() { return edit; }
  @Override boolean typed() { return true; }
  @Override protected void showDialog(Bundle state) { super.showDialog(state); }
  @Override protected Parcelable onSaveInstanceState() {
    Parcelable above = super.onSaveInstanceState();
    return isPersistent() ? above : new Kept(above, getText());
  }
  @Override protected void onRestoreInstanceState(Parcelable state) {
    if (state instanceof Kept k) {
      super.onRestoreInstanceState(k.getSuperState());
      setText(k.value);
    } else super.onRestoreInstanceState(state);
  }
}
