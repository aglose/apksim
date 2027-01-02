package android.widget;

import android.content.Context;
import android.graphics.Rect;
import android.graphics.drawable.Drawable;
import android.util.AttributeSet;
import java.util.Calendar;

/** A month to pick a day from. */
public class CalendarView extends FrameLayout {
  public interface OnDateChangeListener { void onSelectedDayChange(CalendarView view, int year, int month, int dayOfMonth); }

  private final DayPickerView days;
  private OnDateChangeListener listener;

  public CalendarView(Context context) { this(context, null); }
  public CalendarView(Context context, AttributeSet attrs) { this(context, attrs, android.R.attr.calendarViewStyle); }
  public CalendarView(Context context, AttributeSet attrs, int defStyleAttr) { this(context, attrs, defStyleAttr, 0); }
  public CalendarView(Context context, AttributeSet attrs, int defStyleAttr, int defStyleRes) {
    super(context, attrs, defStyleAttr, defStyleRes);
    days = new DayPickerView(context, attrs, defStyleAttr, defStyleRes);
    days.setOnDaySelectedListener((view, day) -> {
      if (listener != null) listener.onSelectedDayChange(this, day.get(Calendar.YEAR), day.get(Calendar.MONTH), day.get(Calendar.DAY_OF_MONTH));
    });
    addView(days);
  }

  public void setDate(long at) { days.setDate(at); }
  public void setDate(long at, boolean animate, boolean center) { days.setDate(at, animate); }
  public long getDate() { return days.getDate(); }
  public void setMinDate(long at) { days.setMinDate(at); }
  public long getMinDate() { return days.getMinDate(); }
  public void setMaxDate(long at) { days.setMaxDate(at); }
  public long getMaxDate() { return days.getMaxDate(); }
  public void setFirstDayOfWeek(int v) { days.setFirstDayOfWeek(v); }
  public int getFirstDayOfWeek() { return days.getFirstDayOfWeek(); }
  public void setOnDateChangeListener(OnDateChangeListener l) { listener = l; }
  @Override public void setEnabled(boolean v) { super.setEnabled(v); days.setEnabled(v); }
  public void setDateTextAppearance(int res) { days.each(m -> m.setDayTextAppearance(res)); days.dateLook = res; }
  public int getDateTextAppearance() { return days.dateLook; }
  public void setWeekDayTextAppearance(int res) { days.each(m -> m.setDayOfWeekTextAppearance(res)); days.weekLook = res; }
  public int getWeekDayTextAppearance() { return days.weekLook; }

  // The Material calendar draws none of these, on a phone too: they belong to the older look and keep no value.
  public void setShownWeekCount(int v) {}
  public int getShownWeekCount() { return 0; }
  public void setSelectedWeekBackgroundColor(int v) {}
  public int getSelectedWeekBackgroundColor() { return 0; }
  public void setFocusedMonthDateColor(int v) {}
  public int getFocusedMonthDateColor() { return 0; }
  public void setUnfocusedMonthDateColor(int v) {}
  public int getUnfocusedMonthDateColor() { return 0; }
  public void setWeekNumberColor(int v) {}
  public int getWeekNumberColor() { return 0; }
  public void setWeekSeparatorLineColor(int v) {}
  public int getWeekSeparatorLineColor() { return 0; }
  public void setSelectedDateVerticalBar(int v) {}
  public void setSelectedDateVerticalBar(Drawable v) {}
  public Drawable getSelectedDateVerticalBar() { return null; }
  public void setShowWeekNumber(boolean v) {}
  public boolean getShowWeekNumber() { return false; }

  public boolean getBoundsForDate(long date, Rect out) { return days.bounds(date, out); }
  @Override public CharSequence getAccessibilityClassName() { return CalendarView.class.getName(); }
}
