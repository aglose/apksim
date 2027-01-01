package android.widget;

import android.content.Context;
import android.content.res.ColorStateList;
import android.content.res.Configuration;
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
import com.android.internal.Res;
import java.text.DateFormatSymbols;
import java.text.SimpleDateFormat;
import java.util.Calendar;
import java.util.Locale;

/** A date: a calendar under a header that names it, or three wheels. */
public class DatePicker extends FrameLayout {
  public interface OnDateChangedListener { void onDateChanged(DatePicker view, int year, int monthOfYear, int dayOfMonth); }

  static final int SPINNER = 1, CALENDAR = 2;
  private final Calendar now = Calendar.getInstance(), min = Calendar.getInstance(), max = Calendar.getInstance();
  private final int mode;
  private OnDateChangedListener listener;
  private int startOfWeek;
  // the calendar
  private TextView yearLabel, dateLabel;
  private ViewAnimator pages;
  private DayPickerView days;
  private YearPickerView years;
  private int page = -1;
  // the wheels
  private NumberPicker day, month, year;
  private View wheels;
  private CalendarView calendar;

  public DatePicker(Context context) { this(context, null); }
  public DatePicker(Context context, AttributeSet attrs) { this(context, attrs, android.R.attr.datePickerStyle); }
  public DatePicker(Context context, AttributeSet attrs, int defStyleAttr) { this(context, attrs, defStyleAttr, 0); }
  public DatePicker(Context context, AttributeSet attrs, int defStyleAttr, int defStyleRes) {
    super(context, attrs, defStyleAttr, defStyleRes);
    int[] names = {android.R.attr.headerBackground, android.R.attr.startYear, android.R.attr.endYear, android.R.attr.minDate, android.R.attr.maxDate,
        android.R.attr.firstDayOfWeek, android.R.attr.spinnersShown, android.R.attr.calendarViewShown, android.R.attr.datePickerMode,
        Res.headerTextColor, Res.internalLayout, Res.legacyLayout};
    int[] in = names.clone();
    java.util.Arrays.sort(in);
    TypedArray a = context.obtainStyledAttributes(attrs, in, defStyleAttr, defStyleRes);
    mode = a.getInt(java.util.Arrays.binarySearch(in, android.R.attr.datePickerMode), SPINNER);
    startOfWeek = a.getInt(java.util.Arrays.binarySearch(in, android.R.attr.firstDayOfWeek), 0);
    if (!DayPickerView.date(a.getString(java.util.Arrays.binarySearch(in, android.R.attr.minDate)), min))
      min.set(a.getInt(java.util.Arrays.binarySearch(in, android.R.attr.startYear), 1900), Calendar.JANUARY, 1);
    if (!DayPickerView.date(a.getString(java.util.Arrays.binarySearch(in, android.R.attr.maxDate)), max))
      max.set(a.getInt(java.util.Arrays.binarySearch(in, android.R.attr.endYear), 2100), Calendar.DECEMBER, 31);
    clamp();
    LayoutInflater inflater = LayoutInflater.from(context);
    if (mode == CALENDAR) {
      inflater.inflate(a.getResourceId(java.util.Arrays.binarySearch(in, Res.internalLayout), Res.layout("date_picker_material")), this, true);
      View header = Res.find(this, "date_picker_header");
      yearLabel = Res.find(this, "date_picker_header_year");
      dateLabel = Res.find(this, "date_picker_header_date");
      ColorStateList colors = a.getColorStateList(java.util.Arrays.binarySearch(in, Res.headerTextColor));
      if (colors != null) { yearLabel.setTextColor(colors); dateLabel.setTextColor(colors); }
      if (a.hasValue(java.util.Arrays.binarySearch(in, android.R.attr.headerBackground)))
        header.setBackground(a.getDrawable(java.util.Arrays.binarySearch(in, android.R.attr.headerBackground)));
      pages = Res.find(this, "animator");
      days = Res.find(this, "date_picker_day_picker");
      years = Res.find(this, "date_picker_year_picker");
      yearLabel.setOnClickListener(v -> { buzz(); page(1); });
      dateLabel.setOnClickListener(v -> { buzz(); page(0); });
      days.setFirstDayOfWeek(getFirstDayOfWeek());
      days.setMinDate(min.getTimeInMillis());
      days.setMaxDate(max.getTimeInMillis());
      days.setOnDaySelectedListener((v, c) -> { now.setTimeInMillis(c.getTimeInMillis()); changed(true); });
      years.setRange(min, max);
      years.setOnYearSelectedListener((v, y) -> {
        int last = Calendar.getInstance().getActualMaximum(Calendar.DAY_OF_MONTH);
        Calendar c = Calendar.getInstance();
        c.clear();
        c.set(y, now.get(Calendar.MONTH), 1);
        last = c.getActualMaximum(Calendar.DAY_OF_MONTH);
        if (now.get(Calendar.DAY_OF_MONTH) > last) now.set(Calendar.DAY_OF_MONTH, last);
        now.set(Calendar.YEAR, y);
        clamp();
        changed(true);
        page(0);
        yearLabel.requestFocus();
      });
      page(0);
      label();
    } else {
      inflater.inflate(a.getResourceId(java.util.Arrays.binarySearch(in, Res.legacyLayout), Res.layout("date_picker_legacy")), this, true);
      wheels = Res.find(this, "pickers");
      calendar = Res.find(this, "calendar_view");
      day = Res.find(this, "day");
      month = Res.find(this, "month");
      year = Res.find(this, "year");
      NumberPicker.OnValueChangeListener turned = (picker, was, is) -> {
        Calendar c = (Calendar) now.clone();
        if (picker == day) c.add(Calendar.DAY_OF_MONTH, was > 27 && is == 1 ? 1 : was == 1 && is > 27 ? -1 : is - was);
        else if (picker == month) c.add(Calendar.MONTH, was == 11 && is == 0 ? 1 : was == 0 && is == 11 ? -1 : is - was);
        else c.set(Calendar.YEAR, is);
        now.setTimeInMillis(c.getTimeInMillis());
        clamp();
        turn();
        tell();
      };
      day.setFormatter(v -> String.format("%02d", v));
      day.setOnLongPressUpdateInterval(100);
      month.setOnLongPressUpdateInterval(200);
      year.setOnLongPressUpdateInterval(100);
      for (NumberPicker p : new NumberPicker[] {day, month, year}) p.setOnValueChangedListener(turned);
      calendar.setOnDateChangeListener((v, y, m, d) -> { now.set(y, m, d); clamp(); turn(); tell(); });
      boolean showWheels = a.getBoolean(java.util.Arrays.binarySearch(in, android.R.attr.spinnersShown), true);
      boolean showCalendar = a.getBoolean(java.util.Arrays.binarySearch(in, android.R.attr.calendarViewShown), true);
      if (!showWheels && !showCalendar) setSpinnersShown(true);
      else { setSpinnersShown(showWheels); setCalendarViewShown(showCalendar); }
      calendar.setMinDate(min.getTimeInMillis());
      calendar.setMaxDate(max.getTimeInMillis());
      order();
      turn();
    }
    a.recycle();
    if (getImportantForAccessibility() == IMPORTANT_FOR_ACCESSIBILITY_AUTO) setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_YES);
  }

  private void clamp() {
    if (now.before(min)) now.setTimeInMillis(min.getTimeInMillis());
    if (now.after(max)) now.setTimeInMillis(max.getTimeInMillis());
  }
  private Locale locale() { return getResources().getConfiguration().getLocales().get(0); }
  private void buzz() { performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY); }
  private void tell() {
    sendAccessibilityEvent(AccessibilityEvent.TYPE_VIEW_SELECTED);
    if (listener != null) listener.onDateChanged(this, getYear(), getMonth(), getDayOfMonth());
  }
  private void changed(boolean byUser) {
    if (byUser) tell();
    days.setDate(now.getTimeInMillis());
    years.setYear(getYear());
    label();
    if (byUser) buzz();
  }
  private void label() {
    yearLabel.setText(new SimpleDateFormat("y", locale()).format(now.getTime()));
    dateLabel.setText(new SimpleDateFormat(DateFormat.getBestDateTimePattern(locale(), "EMMMd"), locale()).format(now.getTime()));
  }
  private void page(int v) {
    if (v == 0) days.setDate(now.getTimeInMillis());
    else {
      years.setYear(getYear());
      post(() -> {
        years.requestFocus();
        View row = years.getSelectedView();
        if (row != null) row.requestFocus();
      });
    }
    if (page == v) return;
    dateLabel.setActivated(v == 0);
    yearLabel.setActivated(v == 1);
    pages.setDisplayedChild(v);
    page = v;
  }
  /** The wheels follow the locale's order of day, month and year. */
  private void order() {
    LinearLayout row = (LinearLayout) wheels;
    row.removeAllViews();
    char[] order = DateFormat.getDateFormatOrder(getContext());
    for (char c : order) row.addView(c == 'd' ? day : c == 'M' ? month : year);
  }
  private void turn() {
    boolean first = now.get(Calendar.YEAR) == min.get(Calendar.YEAR), last = now.get(Calendar.YEAR) == max.get(Calendar.YEAR);
    boolean start = first && getMonth() == min.get(Calendar.MONTH), end = last && getMonth() == max.get(Calendar.MONTH);
    day.setMinValue(start ? min.get(Calendar.DAY_OF_MONTH) : 1);
    day.setMaxValue(end ? max.get(Calendar.DAY_OF_MONTH) : now.getActualMaximum(Calendar.DAY_OF_MONTH));
    day.setWrapSelectorWheel(!start && !end);
    int from = first ? min.get(Calendar.MONTH) : 0, to = last ? max.get(Calendar.MONTH) : 11;
    String[] names = new DateFormatSymbols(locale()).getShortMonths();
    if (Character.isDigit(names[0].charAt(0))) for (int i = 0; i < names.length; i++) names[i] = String.format("%d", i + 1);
    month.setDisplayedValues(null);
    month.setMinValue(from);
    month.setMaxValue(to);
    month.setWrapSelectorWheel(!first && !last);
    month.setDisplayedValues(java.util.Arrays.copyOfRange(names, from, to + 1));
    year.setMinValue(min.get(Calendar.YEAR));
    year.setMaxValue(max.get(Calendar.YEAR));
    year.setWrapSelectorWheel(false);
    year.setValue(getYear());
    month.setValue(getMonth());
    day.setValue(getDayOfMonth());
    calendar.setDate(now.getTimeInMillis(), false, false);
  }

  public void init(int year, int monthOfYear, int dayOfMonth, OnDateChangedListener l) {
    set(year, monthOfYear, dayOfMonth);
    listener = l;
  }
  private void set(int y, int m, int d) {
    now.set(y, m, d);
    clamp();
    if (mode == CALENDAR) changed(false); else turn();
  }
  public void setOnDateChangedListener(OnDateChangedListener l) { listener = l; }
  public void updateDate(int y, int m, int d) {
    if (y == getYear() && m == getMonth() && d == getDayOfMonth()) return;
    set(y, m, d);
    tell();
  }
  public int getYear() { return now.get(Calendar.YEAR); }
  public int getMonth() { return now.get(Calendar.MONTH); }
  public int getDayOfMonth() { return now.get(Calendar.DAY_OF_MONTH); }
  public long getMinDate() { return min.getTimeInMillis(); }
  public void setMinDate(long at) { min.setTimeInMillis(at); limits(); }
  public long getMaxDate() { return max.getTimeInMillis(); }
  public void setMaxDate(long at) { max.setTimeInMillis(at); limits(); }
  private void limits() {
    long before = now.getTimeInMillis();
    clamp();
    if (mode == CALENDAR) {
      days.setMinDate(min.getTimeInMillis());
      days.setMaxDate(max.getTimeInMillis());
      years.setRange(min, max);
      if (before != now.getTimeInMillis()) { changed(false); tell(); }
    } else {
      calendar.setMinDate(min.getTimeInMillis());
      calendar.setMaxDate(max.getTimeInMillis());
      turn();
    }
  }
  @Override public void setEnabled(boolean v) {
    if (isEnabled() == v) return;
    super.setEnabled(v);
    if (mode == CALENDAR) {
      yearLabel.setEnabled(v);
      dateLabel.setEnabled(v);
      days.setEnabled(v);
      years.setEnabled(v);
    } else {
      day.setEnabled(v);
      month.setEnabled(v);
      year.setEnabled(v);
      calendar.setEnabled(v);
    }
  }
  @Override public boolean isEnabled() { return super.isEnabled(); }
  public CalendarView getCalendarView() {
    if (mode == CALENDAR) throw new UnsupportedOperationException("Not supported by calendar-mode DatePicker");
    return calendar;
  }
  public boolean getCalendarViewShown() { return mode != CALENDAR && calendar.getVisibility() == VISIBLE; }
  public void setCalendarViewShown(boolean v) { if (mode != CALENDAR) calendar.setVisibility(v ? VISIBLE : GONE); } // a calendar has no second one
  public boolean getSpinnersShown() { return mode != CALENDAR && wheels.isShown(); }
  public void setSpinnersShown(boolean v) { if (mode != CALENDAR) wheels.setVisibility(v ? VISIBLE : GONE); }
  public void setFirstDayOfWeek(int v) {
    if (v < Calendar.SUNDAY || v > Calendar.SATURDAY) throw new IllegalArgumentException("firstDayOfWeek must be between 1 and 7");
    startOfWeek = v;
    if (mode == CALENDAR) days.setFirstDayOfWeek(v); else calendar.setFirstDayOfWeek(v);
  }
  public int getFirstDayOfWeek() { return startOfWeek != 0 ? startOfWeek : Calendar.getInstance(locale()).getFirstDayOfWeek(); }

  @Override public boolean dispatchPopulateAccessibilityEvent(AccessibilityEvent e) {
    e.getText().add(DateUtils.formatDateTime(getContext(), now.getTimeInMillis(), DateUtils.FORMAT_SHOW_DATE | DateUtils.FORMAT_SHOW_YEAR));
    return true;
  }
  @Override public CharSequence getAccessibilityClassName() { return DatePicker.class.getName(); }
  @Override public void autofill(AutofillValue v) { if (isEnabled() && v.isDate()) { now.setTimeInMillis(v.getDateValue()); set(getYear(), getMonth(), getDayOfMonth()); tell(); } }
  @Override public int getAutofillType() { return isEnabled() ? AUTOFILL_TYPE_DATE : AUTOFILL_TYPE_NONE; }
  @Override public AutofillValue getAutofillValue() { return isEnabled() ? AutofillValue.forDate(now.getTimeInMillis()) : null; }
  @Override protected void onConfigurationChanged(Configuration c) { super.onConfigurationChanged(c); if (mode == CALENDAR) label(); else turn(); }
  @Override protected void dispatchRestoreInstanceState(android.util.SparseArray<Parcelable> in) { dispatchThawSelfOnly(in); }

  static class Saved extends BaseSavedState {
    int year, month, day, page;
    Saved(Parcelable of) { super(of); }
    Saved(Parcel in) { super(in); year = in.readInt(); month = in.readInt(); day = in.readInt(); page = in.readInt(); }
    @Override public void writeToParcel(Parcel out, int flags) {
      super.writeToParcel(out, flags);
      out.writeInt(year);
      out.writeInt(month);
      out.writeInt(day);
      out.writeInt(page);
    }
    public static final Parcelable.Creator<Saved> CREATOR = new Parcelable.Creator<Saved>() {
      @Override public Saved createFromParcel(Parcel in) { return new Saved(in); }
      @Override public Saved[] newArray(int size) { return new Saved[size]; }
    };
  }
  @Override protected Parcelable onSaveInstanceState() {
    Saved s = new Saved(super.onSaveInstanceState());
    s.year = getYear();
    s.month = getMonth();
    s.day = getDayOfMonth();
    s.page = page;
    return s;
  }
  @Override protected void onRestoreInstanceState(Parcelable state) {
    Saved s = (Saved) state;
    super.onRestoreInstanceState(s.getSuperState());
    set(s.year, s.month, s.day);
    if (mode == CALENDAR) page(s.page);
  }
}
