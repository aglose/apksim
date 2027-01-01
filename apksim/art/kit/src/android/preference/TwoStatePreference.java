package android.preference;

import android.R.attr;
import android.content.Context;
import android.content.res.TypedArray;
import android.os.Parcel;
import android.os.Parcelable;
import android.text.TextUtils;
import android.util.AttributeSet;
import android.view.View;
import android.widget.TextView;

/** A preference that is on or off, with a summary for each. */
public abstract class TwoStatePreference extends Preference {
  private CharSequence on, off;
  boolean checked;
  private boolean set, disables;

  public TwoStatePreference(Context context) { this(context, null); }
  public TwoStatePreference(Context context, AttributeSet attrs) { this(context, attrs, 0); }
  public TwoStatePreference(Context context, AttributeSet attrs, int style) { this(context, attrs, style, 0); }
  public TwoStatePreference(Context context, AttributeSet attrs, int style, int resource) {
    super(context, attrs, style, resource);
    Values v = new Values(context, attrs, style, resource, attr.summaryOn, attr.summaryOff, attr.disableDependentsState);
    on = v.text(attr.summaryOn);
    off = v.text(attr.summaryOff);
    disables = v.flag(attr.disableDependentsState, false);
    v.done();
  }

  @Override protected void onClick() {
    super.onClick();
    boolean to = !isChecked();
    if (callChangeListener(to)) setChecked(to);
  }
  public void setChecked(boolean to) {
    boolean changed = checked != to;
    if (!changed && set) return;
    checked = to;
    set = true;
    persistBoolean(to);
    if (!changed) return;
    notifyDependencyChange(shouldDisableDependents());
    notifyChanged();
  }
  public boolean isChecked() { return checked; }
  @Override public boolean shouldDisableDependents() { return (disables ? checked : !checked) || super.shouldDisableDependents(); }
  public void setSummaryOn(CharSequence s) { on = s; if (checked) notifyChanged(); }
  public void setSummaryOn(int res) { setSummaryOn(getContext().getString(res)); }
  public CharSequence getSummaryOn() { return on; }
  public void setSummaryOff(CharSequence s) { off = s; if (!checked) notifyChanged(); }
  public void setSummaryOff(int res) { setSummaryOff(getContext().getString(res)); }
  public CharSequence getSummaryOff() { return off; }
  public boolean getDisableDependentsState() { return disables; }
  public void setDisableDependentsState(boolean state) { disables = state; }
  @Override protected Object onGetDefaultValue(TypedArray a, int index) { return a.getBoolean(index, false); }
  @Override protected void onSetInitialValue(boolean restore, Object value) { setChecked(restore ? getPersistedBoolean(checked) : (Boolean) value); }

  void bindSummary(View view) {
    TextView s = view.findViewById(android.R.id.summary);
    if (s == null) return;
    CharSequence text = checked && !TextUtils.isEmpty(on) ? on : !checked && !TextUtils.isEmpty(off) ? off : getSummary();
    if (!TextUtils.isEmpty(text)) s.setText(text);
    s.setVisibility(TextUtils.isEmpty(text) ? View.GONE : View.VISIBLE);
  }

  @Override protected Parcelable onSaveInstanceState() {
    Parcelable above = super.onSaveInstanceState();
    if (isPersistent()) return above;
    State s = new State(above);
    s.checked = checked;
    return s;
  }
  @Override protected void onRestoreInstanceState(Parcelable state) {
    if (!(state instanceof State s)) {
      super.onRestoreInstanceState(state);
      return;
    }
    super.onRestoreInstanceState(s.getSuperState());
    setChecked(s.checked);
  }
  static final class State extends BaseSavedState {
    boolean checked;
    State(Parcelable above) { super(above); }
    State(Parcel in) { super(in); checked = in.readInt() == 1; }
    @Override public void writeToParcel(Parcel out, int flags) { super.writeToParcel(out, flags); out.writeInt(checked ? 1 : 0); }
    public static final Parcelable.Creator<State> CREATOR = new Parcelable.Creator<>() {
      @Override public State createFromParcel(Parcel in) { return new State(in); }
      @Override public State[] newArray(int size) { return new State[size]; }
    };
  }
}
