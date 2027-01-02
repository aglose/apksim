package android.widget;

import android.content.Context;
import android.content.res.ColorStateList;
import android.content.res.TypedArray;
import android.os.Parcel;
import android.os.Parcelable;
import android.text.format.DateFormat;
import android.text.format.DateUtils;
import android.util.AttributeSet;
import android.view.HapticFeedbackConstants;
import android.view.LayoutInflater;
import android.view.View;
import android.view.accessibility.AccessibilityEvent;
import android.view.autofill.AutofillValue;
import android.view.inputmethod.InputMethodManager;
import com.android.internal.Res;
import com.android.internal.widget.NumericTextView;
import java.text.DateFormatSymbols;
import java.util.Calendar;
import java.util.Locale;

/** A time of day: a clock face under the time in large figures, fields to type it in, or wheels. */
public class TimePicker extends FrameLayout {
  public interface OnTimeChangedListener { void onTimeChanged(TimePicker view, int hourOfDay, int minute); }

  static final int SPINNER = 1, CLOCK = 2;
  private final int mode;
  private OnTimeChangedListener listener;
  private int hour, minute;
  private boolean is24;
  // the clock
  private NumericTextView hourLabel, minuteLabel;
  private TextView separator;
  private RadioGroup halves;
  private RadioButton am, pm;
  private RadialTimePickerView clock;
  private TextInputTimePickerView typing;
  private View header, typingHeader;
  private ImageButton toggle;
  private boolean clockShown = true;
  // the wheels
  private NumberPicker hours, minutes, amPm;
  private TextView divider;

  public TimePicker(Context context) { this(context, null); }
  public TimePicker(Context context, AttributeSet attrs) { this(context, attrs, android.R.attr.timePickerStyle); }
  public TimePicker(Context context, AttributeSet attrs, int defStyleAttr) { this(context, attrs, defStyleAttr, 0); }
  public TimePicker(Context context, AttributeSet attrs, int defStyleAttr, int defStyleRes) {
    super(context, attrs, defStyleAttr, defStyleRes);
    if (getImportantForAutofill() == IMPORTANT_FOR_AUTOFILL_AUTO) setImportantForAutofill(IMPORTANT_FOR_AUTOFILL_YES);
    int[] names = {android.R.attr.headerBackground, android.R.attr.timePickerMode, Res.headerTextColor, Res.internalLayout, Res.legacyLayout};
    TypedArray a = context.obtainStyledAttributes(attrs, names, defStyleAttr, defStyleRes);
    mode = a.getInt(1, SPINNER);
    is24 = DateFormat.is24HourFormat(context);
    Calendar now = Calendar.getInstance(locale());
    hour = now.get(Calendar.HOUR_OF_DAY);
    minute = now.get(Calendar.MINUTE);
    String[] halvesOfDay = new DateFormatSymbols(locale()).getAmPmStrings();
    LayoutInflater inflater = LayoutInflater.from(context);
    if (mode == CLOCK) {
      inflater.inflate(a.getResourceId(3, Res.layout("time_picker_material")), this, true).setSaveFromParentEnabled(false);
      header = Res.find(this, "time_header");
      hourLabel = Res.find(this, "hours");
      minuteLabel = Res.find(this, "minutes");
      separator = Res.find(this, "separator");
      halves = Res.find(this, "ampm_layout");
      am = Res.find(this, "am_label");
      pm = Res.find(this, "pm_label");
      clock = Res.find(this, "radial_picker");
      typing = Res.find(this, "input_mode");
      typingHeader = Res.find(this, "input_header");
      toggle = Res.find(this, "toggle_mode");
      ColorStateList colors = a.getColorStateList(2);
      if (colors != null) {
        hourLabel.setTextColor(colors);
        separator.setTextColor(colors);
        minuteLabel.setTextColor(colors);
        am.setTextColor(colors);
        pm.setTextColor(colors);
      }
      if (a.hasValue(0)) {
        header.setBackground(a.getDrawable(0));
        typingHeader.setBackground(a.getDrawable(0));
      }
      // Both stay as wide as their widest figures, so that the time does not move about.
      for (NumericTextView v : new NumericTextView[] {hourLabel, minuteLabel}) {
        int most = 0;
        for (int i = 0; i < 10; i++) {
          v.setText(String.format("%02d", i * 11));
          v.measure(0, 0);
          most = Math.max(most, v.getMeasuredWidth());
        }
        v.setMinWidth(most);
        v.setMinimumWidth(most);
      }
      am.setText(halvesOfDay[0]);
      pm.setText(halvesOfDay[1]);
      am.setOnClickListener(v -> half(false));
      pm.setOnClickListener(v -> half(true));
      hourLabel.setOnClickListener(v -> { item(false, true); buzz(); });
      minuteLabel.setOnClickListener(v -> { item(true, true); buzz(); });
      hourLabel.setOnFocusChangeListener((v, has) -> { if (has) item(false, true); });
      minuteLabel.setOnFocusChangeListener((v, has) -> { if (has) item(true, true); });
      hourLabel.setOnDigitEnteredListener((v, value, valid, done) -> { if (valid) { hour = is24 ? value % 24 : value % 12 + (hour >= 12 ? 12 : 0); clock.setCurrentHour(hour); tell(); } if (done && v.isFocused()) minuteLabel.requestFocus(); });
      minuteLabel.setOnDigitEnteredListener((v, value, valid, done) -> { if (valid) { minute = value; clock.setCurrentMinute(value); tell(); } });
      minuteLabel.setRange(0, 59);
      clock.setOnValueSelectedListener((which, value, advance) -> {
        if (which == RadialTimePickerView.HOURS) {
          boolean changed = hour != value;
          hour = value;
          show();
          if (advance) item(true, true);
          if (changed) tell();
        } else if (minute != value) {
          minute = value;
          show();
          tell();
        }
      });
      typing.setListener((which, value) -> {
        if (which == TextInputTimePickerView.HOURS) hour = value;
        else if (which == TextInputTimePickerView.MINUTES) minute = value;
        else hour = hour % 12 + value * 12;
        clock.initialize(hour, minute, is24);
        labels();
        tell();
      });
      toggle.setOnClickListener(v -> { toggle(); buzz(); });
      layoutFor();
      item(false, false);
    } else {
      inflater.inflate(a.getResourceId(4, Res.layout("time_picker_legacy")), this, true).setSaveFromParentEnabled(false);
      hours = Res.find(this, "hour");
      minutes = Res.find(this, "minute");
      amPm = Res.find(this, "amPm");
      divider = Res.find(this, "divider");
      divider.setText(colon());
      hours.setOnLongPressUpdateInterval(100);
      minutes.setOnLongPressUpdateInterval(100);
      minutes.setMinValue(0);
      minutes.setMaxValue(59);
      minutes.setFormatter(v -> String.format("%02d", v));
      hours.setFormatter(v -> zero() ? String.format("%02d", v) : String.format("%d", v));
      amPm.setMinValue(0);
      amPm.setMaxValue(1);
      amPm.setDisplayedValues(halvesOfDay);
      hours.setOnValueChangedListener((p, was, is) -> {
        boolean over = !is24 && (was == 11 && is == 12 || was == 12 && is == 11);
        boolean late = hour >= 12 != over;
        hour = is24 ? is % 24 : is % 12 + (late ? 12 : 0);
        turn();
        tell();
      });
      minutes.setOnValueChangedListener((p, was, is) -> {
        if (was == 59 && is == 0) hour = (hour + 1) % 24; else if (was == 0 && is == 59) hour = (hour + 23) % 24;
        minute = is;
        turn();
        tell();
      });
      amPm.setOnValueChangedListener((p, was, is) -> { hour = hour % 12 + is * 12; turn(); tell(); });
      layoutFor();
    }
    a.recycle();
  }

  private Locale locale() { return getResources().getConfiguration().getLocales().get(0); }
  private void buzz() { performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY); }
  private String pattern() { return DateFormat.getBestDateTimePattern(locale(), is24 ? "Hm" : "hm"); }
  private char hourLetter() { for (char c : pattern().toCharArray()) if ("HhKk".indexOf(c) >= 0) return c; return is24 ? 'H' : 'h'; }
  private boolean zero() { String p = pattern(); char c = hourLetter(); return p.indexOf("" + c + c) >= 0; }
  private boolean fromZero() { char c = hourLetter(); return c == 'K' || c == 'H'; }
  private String colon() {
    String p = pattern();
    int at = Math.max(p.lastIndexOf('H'), Math.max(p.lastIndexOf('h'), Math.max(p.lastIndexOf('K'), p.lastIndexOf('k')))), m = p.indexOf('m', at + 1);
    return at < 0 || m <= at + 1 ? ":" : p.substring(at + 1, m).replace("'", "");
  }
  private int shown(int hour) {
    if (is24) return hourLetter() == 'k' && hour == 0 ? 24 : hour;
    return fromZero() ? hour % 12 : hour % 12 == 0 ? 12 : hour % 12;
  }
  /** What depends on 12 or 24 hours. */
  private void layoutFor() {
    if (mode == CLOCK) {
      int low = fromZero() ? 0 : 1;
      hourLabel.setRange(low, (is24 ? 23 : 11) + low);
      hourLabel.setShowLeadingZeroes(zero());
      separator.setText(colon());
      typing.updateSeparator(colon());
      halves.setVisibility(is24 ? GONE : VISIBLE);
      if (!is24) {
        // Some languages name the half of the day first.
        RelativeLayout.LayoutParams lp = (RelativeLayout.LayoutParams) halves.getLayoutParams();
        boolean first = pattern().startsWith("a") || pattern().startsWith("b") || pattern().startsWith("B");
        boolean left = getLayoutDirection() == LAYOUT_DIRECTION_RTL ? !first : first;
        if (left) { lp.removeRule(RelativeLayout.RIGHT_OF); lp.addRule(RelativeLayout.LEFT_OF, hourLabel.getId()); }
        else { lp.removeRule(RelativeLayout.LEFT_OF); lp.addRule(RelativeLayout.RIGHT_OF, minuteLabel.getId()); }
        halves.setLayoutParams(lp);
      }
      clock.initialize(hour, minute, is24);
      show();
    } else {
      int low = fromZero() ? 0 : 1;
      hours.setMinValue(low);
      hours.setMaxValue((is24 ? 23 : 11) + low);
      amPm.setVisibility(is24 ? GONE : VISIBLE);
      turn();
    }
  }
  private void labels() {
    hourLabel.setValue(shown(hour));
    minuteLabel.setValue(minute);
    am.setChecked(hour < 12);
    am.setActivated(hour < 12);
    pm.setChecked(hour >= 12);
    pm.setActivated(hour >= 12);
  }
  private void show() {
    labels();
    typing.updateTextInputValues(shown(hour), minute, hour >= 12, is24, fromZero());
  }
  private void turn() {
    hours.setValue(shown(hour));
    minutes.setValue(minute);
    amPm.setValue(hour / 12);
  }
  private void item(boolean toMinutes, boolean animate) {
    clock.setCurrentItemShowing(toMinutes ? RadialTimePickerView.MINUTES : RadialTimePickerView.HOURS, animate);
    hourLabel.setActivated(!toMinutes);
    minuteLabel.setActivated(toMinutes);
  }
  private void half(boolean late) {
    if (clock.setAmOrPm(late)) { hour = clock.getCurrentHour(); show(); }
  }
  private void toggle() {
    clockShown = !clockShown;
    if (!clockShown) typing.updateTextInputValues(shown(hour), minute, hour >= 12, is24, fromZero());
    clock.setVisibility(clockShown ? VISIBLE : GONE);
    header.setVisibility(clockShown ? VISIBLE : GONE);
    typingHeader.setVisibility(clockShown ? GONE : VISIBLE);
    typing.setVisibility(clockShown ? GONE : VISIBLE);
    toggle.setImageDrawable(getContext().getDrawable(Res.drawable(clockShown ? "btn_keyboard_key_material" : "btn_clock_material")));
    toggle.setContentDescription(getContext().getString(Res.string(clockShown ? "time_picker_text_input_mode_description" : "time_picker_radial_mode_description")));
    if (clockShown) getContext().getSystemService(InputMethodManager.class).hideSoftInputFromWindow(getWindowToken(), 0);
  }
  private void tell() {
    sendAccessibilityEvent(AccessibilityEvent.TYPE_VIEW_SELECTED);
    if (listener != null) listener.onTimeChanged(this, hour, minute);
  }
  private void refresh() { if (mode == CLOCK) { clock.initialize(hour, minute, is24); show(); } else turn(); }

  public void setHour(int v) {
    v = Math.min(Math.max(v, 0), 23);
    if (hour == v) return;
    hour = v;
    refresh();
    tell();
  }
  public int getHour() { return hour; }
  public void setMinute(int v) {
    v = Math.min(Math.max(v, 0), 59);
    if (minute == v) return;
    minute = v;
    refresh();
    tell();
  }
  public int getMinute() { return minute; }
  @Deprecated public void setCurrentHour(Integer v) { setHour(v); }
  @Deprecated public Integer getCurrentHour() { return getHour(); }
  @Deprecated public void setCurrentMinute(Integer v) { setMinute(v); }
  @Deprecated public Integer getCurrentMinute() { return getMinute(); }
  public void setIs24HourView(Boolean v) {
    if (v == null || v == is24) return;
    is24 = v;
    layoutFor();
  }
  public boolean is24HourView() { return is24; }
  public void setOnTimeChangedListener(OnTimeChangedListener l) { listener = l; }
  public boolean validateInput() { return mode != CLOCK || clockShown || typing.validateInput(); }
  @Override public void setEnabled(boolean v) {
    super.setEnabled(v);
    View[] all = mode == CLOCK ? new View[] {hourLabel, minuteLabel, am, pm, clock} : new View[] {divider, hours, minutes, amPm};
    for (View w : all) w.setEnabled(v);
  }
  @Override public boolean isEnabled() { return super.isEnabled(); }
  @Override public int getBaseline() { return mode == CLOCK ? -1 : hours.getBaseline(); }
  @Override public CharSequence getAccessibilityClassName() { return TimePicker.class.getName(); }
  @Override public boolean dispatchPopulateAccessibilityEvent(AccessibilityEvent e) {
    Calendar c = Calendar.getInstance();
    c.set(Calendar.HOUR_OF_DAY, hour);
    c.set(Calendar.MINUTE, minute);
    e.getText().add(DateUtils.formatDateTime(getContext(), c.getTimeInMillis(), DateUtils.FORMAT_SHOW_TIME | (is24 ? DateUtils.FORMAT_24HOUR : DateUtils.FORMAT_12HOUR)));
    return true;
  }
  @Override public void autofill(AutofillValue v) {
    if (!isEnabled() || !v.isDate()) return;
    Calendar c = Calendar.getInstance();
    c.setTimeInMillis(v.getDateValue());
    setHour(c.get(Calendar.HOUR_OF_DAY));
    setMinute(c.get(Calendar.MINUTE));
  }
  @Override public int getAutofillType() { return isEnabled() ? AUTOFILL_TYPE_DATE : AUTOFILL_TYPE_NONE; }
  @Override public AutofillValue getAutofillValue() {
    Calendar c = Calendar.getInstance();
    c.set(Calendar.HOUR_OF_DAY, hour);
    c.set(Calendar.MINUTE, minute);
    return isEnabled() ? AutofillValue.forDate(c.getTimeInMillis()) : null;
  }

  static class Saved extends BaseSavedState {
    int hour, minute, item;
    boolean is24;
    Saved(Parcelable of) { super(of); }
    Saved(Parcel in) { super(in); hour = in.readInt(); minute = in.readInt(); is24 = in.readInt() == 1; item = in.readInt(); }
    @Override public void writeToParcel(Parcel out, int flags) {
      super.writeToParcel(out, flags);
      out.writeInt(hour);
      out.writeInt(minute);
      out.writeInt(is24 ? 1 : 0);
      out.writeInt(item);
    }
    public static final Parcelable.Creator<Saved> CREATOR = new Parcelable.Creator<Saved>() {
      @Override public Saved createFromParcel(Parcel in) { return new Saved(in); }
      @Override public Saved[] newArray(int size) { return new Saved[size]; }
    };
  }
  @Override protected Parcelable onSaveInstanceState() {
    Saved s = new Saved(super.onSaveInstanceState());
    s.hour = hour;
    s.minute = minute;
    s.is24 = is24;
    s.item = mode == CLOCK ? clock.getCurrentItemShowing() : 0;
    return s;
  }
  @Override protected void onRestoreInstanceState(Parcelable state) {
    Saved s = (Saved) state;
    super.onRestoreInstanceState(s.getSuperState());
    hour = s.hour;
    minute = s.minute;
    is24 = s.is24;
    layoutFor();
    if (mode == CLOCK) item(s.item == RadialTimePickerView.MINUTES, false);
  }
}
