package android.util;

import java.util.Calendar;

/** The days of a month as a calendar page of six weeks shows them. */
public class MonthDisplayHelper {
  private final int weekStart;
  private final Calendar month;
  private int days, before, offset;

  public MonthDisplayHelper(int year, int month) { this(year, month, Calendar.SUNDAY); }
  public MonthDisplayHelper(int year, int month, int weekStart) {
    if (weekStart < Calendar.SUNDAY || weekStart > Calendar.SATURDAY) throw new IllegalArgumentException();
    this.weekStart = weekStart;
    this.month = Calendar.getInstance();
    this.month.clear();
    this.month.set(year, month, 1);
    measure();
  }
  private void measure() {
    days = month.getActualMaximum(Calendar.DAY_OF_MONTH);
    Calendar last = (Calendar) month.clone();
    last.add(Calendar.MONTH, -1);
    before = last.getActualMaximum(Calendar.DAY_OF_MONTH);
    offset = (getFirstDayOfMonth() - weekStart + 7) % 7;
  }
  public int getYear() { return month.get(Calendar.YEAR); }
  public int getMonth() { return month.get(Calendar.MONTH); }
  public int getWeekStartDay() { return weekStart; }
  public int getFirstDayOfMonth() { return month.get(Calendar.DAY_OF_WEEK); }
  public int getNumberOfDaysInMonth() { return days; }
  public int getOffset() { return offset; }
  public int[] getDigitsForRow(int row) {
    if (row < 0 || row > 5) throw new IllegalArgumentException("row " + row + " out of range (0-5)");
    int[] digits = new int[7];
    for (int i = 0; i < 7; i++) digits[i] = getDayAt(row, i);
    return digits;
  }
  public int getDayAt(int row, int column) {
    if (row == 0 && column < offset) return before + column - offset + 1;
    int day = 7 * row + column - offset + 1;
    return day > days ? day - days : day;
  }
  public int getRowOf(int day) { return (day + offset - 1) / 7; }
  public int getColumnOf(int day) { return (day + offset - 1) % 7; }
  public void previousMonth() { month.add(Calendar.MONTH, -1); measure(); }
  public void nextMonth() { month.add(Calendar.MONTH, 1); measure(); }
  public boolean isWithinCurrentMonth(int row, int column) {
    if (row < 0 || column < 0 || row > 5 || column > 6 || row == 0 && column < offset) return false;
    return 7 * row + column - offset + 1 <= days;
  }
}
