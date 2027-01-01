package android.widget;

import android.content.Context;
import android.text.Editable;
import android.text.InputFilter;
import android.text.TextWatcher;
import android.util.AttributeSet;
import android.view.LayoutInflater;
import android.view.View;
import com.android.internal.Res;

/** The hour and the minute as two fields to type in. */
public class TextInputTimePickerView extends RelativeLayout {
  interface OnValueTypedListener { void onValueChanged(int inputType, int newValue); }
  static final int HOURS = 0, MINUTES = 1, AMPM = 2;

  private final EditText hour, minute;
  private final Spinner amPm;
  private final TextView error, hourLabel, minuteLabel, separator;
  private OnValueTypedListener listener;
  private boolean is24, fromZero, showing, typed;

  public TextInputTimePickerView(Context context) { this(context, null); }
  public TextInputTimePickerView(Context context, AttributeSet attrs) { this(context, attrs, 0); }
  public TextInputTimePickerView(Context context, AttributeSet attrs, int defStyleAttr) { this(context, attrs, defStyleAttr, 0); }
  public TextInputTimePickerView(Context context, AttributeSet attrs, int defStyleAttr, int defStyleRes) {
    super(context, attrs, defStyleAttr, defStyleRes);
    LayoutInflater.from(context).inflate(Res.layout("time_picker_text_input_material"), this, true);
    hour = Res.find(this, "input_hour");
    minute = Res.find(this, "input_minute");
    separator = Res.find(this, "input_separator");
    error = Res.find(this, "label_error");
    hourLabel = Res.find(this, "label_hour");
    minuteLabel = Res.find(this, "label_minute");
    for (EditText e : new EditText[] {hour, minute}) e.setFilters(new InputFilter[] {new InputFilter.LengthFilter(2)});
    amPm = Res.find(this, "am_pm_spinner");
    String[] names = new java.text.DateFormatSymbols(getResources().getConfiguration().getLocales().get(0)).getAmPmStrings();
    amPm.setAdapter(new ArrayAdapter<>(context, android.R.layout.simple_spinner_dropdown_item, names));
    hour.addTextChangedListener(new Watch(HOURS));
    minute.addTextChangedListener(new Watch(MINUTES));
    amPm.setOnItemSelectedListener(new AdapterView.OnItemSelectedListener() {
      @Override public void onItemSelected(AdapterView<?> parent, View view, int position, long id) { if (!showing && listener != null) listener.onValueChanged(AMPM, position); }
      @Override public void onNothingSelected(AdapterView<?> parent) {}
    });
  }
  private final class Watch implements TextWatcher {
    private final int kind;
    Watch(int kind) { this.kind = kind; }
    @Override public void beforeTextChanged(CharSequence s, int start, int count, int after) {}
    @Override public void onTextChanged(CharSequence s, int start, int before, int count) {}
    @Override public void afterTextChanged(Editable s) {
      if (!showing && take(kind, s.toString()) && kind == HOURS && s.length() > 1) minute.requestFocus();
    }
  }
  /** Tell of what was typed, brought into range. False when it was out of it or no number. */
  private boolean take(int kind, String s) {
    int v;
    try { v = Integer.parseInt(s); } catch (NumberFormatException e) { return false; }
    int low = kind == HOURS && !fromZero ? 1 : 0, high = kind == MINUTES ? 59 : (is24 ? 23 : 11) + low, in = Math.min(Math.max(v, low), high);
    if (in == v) typed = true;
    if (listener != null) listener.onValueChanged(kind, kind == MINUTES ? in : is24 ? in % 24 : in % 12 + (amPm.getSelectedItemPosition() == 1 ? 12 : 0));
    return in == v;
  }
  void setListener(OnValueTypedListener l) { listener = l; }
  void updateSeparator(String s) { separator.setText(s); }
  void setHourFormat(boolean is24, boolean fromZero) { this.is24 = is24; this.fromZero = fromZero; }
  void updateTextInputValues(int hourShown, int minute, boolean pm, boolean is24, boolean fromZero) {
    showing = true;
    setHourFormat(is24, fromZero);
    amPm.setVisibility(is24 ? INVISIBLE : VISIBLE);
    // The time it opens with is a hint, so that the first key replaces it.
    if (typed) {
      put(hour, String.format("%d", hourShown));
      put(this.minute, String.format("%02d", minute));
    } else {
      hour.setHint(String.format("%d", hourShown));
      this.minute.setHint(String.format("%02d", minute));
    }
    amPm.setSelection(pm ? 1 : 0);
    showing = false;
  }
  private static void put(EditText e, String s) { if (!e.getText().toString().equals(s)) e.setText(s); }
  private static String text(EditText e) { return (e.length() == 0 ? e.getHint() : e.getText()).toString(); }
  boolean validateInput() {
    boolean ok = take(HOURS, text(hour)) & take(MINUTES, text(minute));
    error.setVisibility(ok ? INVISIBLE : VISIBLE);
    hourLabel.setVisibility(ok ? VISIBLE : INVISIBLE);
    minuteLabel.setVisibility(ok ? VISIBLE : INVISIBLE);
    return ok;
  }
}
