package android.widget;

import android.content.Context;
import android.content.res.ColorStateList;
import android.content.res.Resources;
import android.content.res.TypedArray;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Rect;
import android.graphics.Typeface;
import android.os.Bundle;
import android.text.TextPaint;
import android.text.format.DateFormat;
import android.util.AttributeSet;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
import android.view.accessibility.AccessibilityNodeInfo;
import android.view.accessibility.AccessibilityNodeProvider;
import com.android.internal.Res;
import java.text.SimpleDateFormat;
import java.util.Calendar;
import java.util.Locale;

/** One month of a calendar: its name, the initials of the week days and a grid of days to tap. */
class SimpleMonthView extends View {
  interface OnDayClickListener { void onDayClick(SimpleMonthView view, Calendar day); }

  private final TextPaint monthPaint, weekPaint, dayPaint;
  private final Paint selected = paint(), highlight = paint();
  private final int wantMonth, wantWeek, wantDay, wantCell, wantRadius;
  private ColorStateList dayColors, titleColor;
  private int monthHeight, weekHeight, dayHeight, cell, radius, innerWidth, innerHeight;
  private int year, month, days = 31, firstWeekday = 1, startOfWeek = Calendar.SUNDAY, today = -1, chosen = -1, touched = -1, from = 1, to = 31;
  private String title = "";
  private final String[] weekdays = new String[7];
  private OnDayClickListener listener;
  private Nodes nodes;

  SimpleMonthView(Context context) { this(context, null); }
  SimpleMonthView(Context context, AttributeSet attrs) {
    super(context, attrs);
    Resources r = context.getResources();
    wantMonth = r.getDimensionPixelSize(Res.dimen("date_picker_month_height"));
    wantWeek = r.getDimensionPixelSize(Res.dimen("date_picker_day_of_week_height"));
    wantDay = r.getDimensionPixelSize(Res.dimen("date_picker_day_height"));
    wantCell = r.getDimensionPixelSize(Res.dimen("date_picker_day_width"));
    wantRadius = r.getDimensionPixelSize(Res.dimen("date_picker_day_selector_radius"));
    monthPaint = text(r, "month");
    weekPaint = text(r, "day_of_week");
    dayPaint = text(r, "day");
    setFocusable(true);
    setClickable(true);
    name();
  }
  private static Paint paint() { Paint p = new Paint(); p.setAntiAlias(true); return p; }
  private static TextPaint text(Resources r, String part) {
    TextPaint p = new TextPaint();
    p.setAntiAlias(true);
    p.setTextSize(r.getDimensionPixelSize(Res.dimen("date_picker_" + part + "_text_size")));
    p.setTypeface(Typeface.create(r.getString(Res.string("date_picker_" + part + "_typeface")), Typeface.NORMAL));
    p.setTextAlign(Paint.Align.CENTER);
    return p;
  }
  private ColorStateList look(TextPaint p, int style) {
    TypedArray a = getContext().obtainStyledAttributes(null, new int[] {android.R.attr.textSize, android.R.attr.textColor, android.R.attr.fontFamily}, 0, style);
    String family = a.getString(2);
    if (family != null) p.setTypeface(Typeface.create(family, Typeface.NORMAL));
    p.setTextSize(a.getDimensionPixelSize(0, (int) p.getTextSize()));
    ColorStateList colors = a.getColorStateList(1);
    if (colors != null) p.setColor(colors.getColorForState(ENABLED_STATE_SET, 0));
    a.recycle();
    return colors;
  }
  void setMonthTextAppearance(int style) { titleColor = look(monthPaint, style); invalidate(); }
  ColorStateList titleColor() { return titleColor; }
  void setDayOfWeekTextAppearance(int style) { look(weekPaint, style); invalidate(); }
  void setDayTextAppearance(int style) { ColorStateList c = look(dayPaint, style); if (c != null) dayColors = c; invalidate(); }
  void setMonthTextColor(ColorStateList c) { monthPaint.setColor(c.getColorForState(ENABLED_STATE_SET, 0)); invalidate(); }
  void setDayOfWeekTextColor(ColorStateList c) { weekPaint.setColor(c.getColorForState(ENABLED_STATE_SET, 0)); invalidate(); }
  void setDayTextColor(ColorStateList c) { dayColors = c; invalidate(); }
  void setDaySelectorColor(ColorStateList c) {
    selected.setColor(c.getColorForState(new int[] {android.R.attr.state_enabled, android.R.attr.state_activated}, 0));
    invalidate();
  }
  void setDayHighlightColor(ColorStateList c) { highlight.setColor(c.getColorForState(new int[] {android.R.attr.state_enabled, android.R.attr.state_pressed}, 0)); invalidate(); }
  void setOnDayClickListener(OnDayClickListener l) { listener = l; }
  int getMonthHeight() { return monthHeight; }
  int getCellWidth() { return cell; }
  CharSequence title() { return title; }

  void setSelectedDay(int day) { chosen = day; invalidate(); }
  void setFirstDayOfWeek(int v) {
    startOfWeek = v >= Calendar.SUNDAY && v <= Calendar.SATURDAY ? v : Calendar.getInstance().getFirstDayOfWeek();
    name();
    invalidate();
  }
  void setMonthParams(int day, int month, int year, int startOfWeek, int from, int to) {
    this.month = month;
    this.year = year;
    chosen = day;
    this.startOfWeek = startOfWeek;
    Calendar c = Calendar.getInstance();
    today = c.get(Calendar.YEAR) == year && c.get(Calendar.MONTH) == month ? c.get(Calendar.DAY_OF_MONTH) : -1;
    c.clear();
    c.set(year, month, 1);
    firstWeekday = c.get(Calendar.DAY_OF_WEEK);
    days = c.getActualMaximum(Calendar.DAY_OF_MONTH);
    this.from = Math.min(Math.max(from, 1), days);
    this.to = Math.min(Math.max(to, this.from), days);
    name();
    invalidate();
  }
  private void name() {
    Locale locale = getResources().getConfiguration().getLocales().get(0);
    Calendar c = Calendar.getInstance(locale);
    c.clear();
    c.set(year, month, 1);
    title = new SimpleDateFormat(DateFormat.getBestDateTimePattern(locale, "MMMMy"), locale).format(c.getTime());
    SimpleDateFormat initial = new SimpleDateFormat("EEEEE", locale);
    for (int i = 0; i < 7; i++) {
      c.set(2017, Calendar.JANUARY, 1 + (startOfWeek - 1 + i) % 7); // a Sunday
      weekdays[i] = initial.format(c.getTime());
    }
    setContentDescription(title);
  }
  private int blank() { return Math.floorMod(firstWeekday - startOfWeek, 7); }

  @Override protected void onMeasure(int ws, int hs) {
    setMeasuredDimension(resolveSize(wantCell * 7 + getPaddingStart() + getPaddingEnd(), ws),
        resolveSize(wantDay * 6 + wantWeek + wantMonth + getPaddingTop() + getPaddingBottom(), hs));
  }
  @Override protected void onLayout(boolean changed, int l, int t, int r, int b) {
    innerWidth = r - l - getPaddingLeft() - getPaddingRight();
    innerHeight = b - t - getPaddingTop() - getPaddingBottom();
    float scale = innerHeight / (float) (wantDay * 6 + wantWeek + wantMonth);
    if (scale > 1) scale = 1;
    monthHeight = (int) (wantMonth * scale);
    weekHeight = (int) (wantWeek * scale);
    dayHeight = (int) (wantDay * scale);
    cell = innerWidth / 7;
    radius = Math.min(wantRadius, Math.min(cell / 2 + Math.min(getPaddingLeft(), getPaddingRight()), dayHeight / 2 + getPaddingBottom()));
  }
  private boolean rtl() { return getLayoutDirection() == LAYOUT_DIRECTION_RTL; }
  private int centre(int column) { int x = cell * column + cell / 2; return rtl() ? innerWidth - x : x; }

  @Override protected void onDraw(Canvas canvas) {
    canvas.translate(getPaddingLeft(), getPaddingTop());
    canvas.drawText(title, innerWidth / 2f, (monthHeight - monthPaint.ascent() - monthPaint.descent()) / 2f, monthPaint);
    float half = (weekPaint.ascent() + weekPaint.descent()) / 2f;
    for (int i = 0; i < 7; i++) canvas.drawText(weekdays[i], centre(i), monthHeight + weekHeight / 2 - half, weekPaint);
    half = (dayPaint.ascent() + dayPaint.descent()) / 2f;
    Locale locale = getResources().getConfiguration().getLocales().get(0);
    for (int day = 1, at = blank(); day <= days; day++, at++) {
      int x = centre(at % 7), y = monthHeight + weekHeight + dayHeight / 2 + dayHeight * (at / 7);
      boolean on = isEnabled() && day >= from && day <= to;
      if (day == chosen) canvas.drawCircle(x, y, radius, selected);
      else if (day == touched && on) canvas.drawCircle(x, y, radius, highlight);
      int[] state = day == chosen ? on ? new int[] {android.R.attr.state_enabled, android.R.attr.state_activated} : new int[] {android.R.attr.state_activated}
          : on ? ENABLED_STATE_SET : EMPTY_STATE_SET;
      dayPaint.setColor(day == today && day != chosen ? selected.getColor() : dayColors == null ? 0xff000000 : dayColors.getColorForState(state, 0));
      canvas.drawText(String.format(locale, "%d", day), x, y - half, dayPaint);
    }
    canvas.translate(-getPaddingLeft(), -getPaddingTop());
  }

  private int dayAt(int x, int y) {
    x -= getPaddingLeft();
    y -= getPaddingTop() + monthHeight + weekHeight;
    if (x < 0 || x >= innerWidth || y < 0 || dayHeight == 0) return -1;
    if (rtl()) x = innerWidth - x;
    int day = Math.min(6, x * 7 / innerWidth) + y / dayHeight * 7 + 1 - blank();
    return day >= 1 && day <= days ? day : -1;
  }
  Rect bounds(int day) {
    int at = day - 1 + blank(), x = centre(at % 7) - cell / 2 + getPaddingLeft(), y = getPaddingTop() + monthHeight + weekHeight + at / 7 * dayHeight;
    return new Rect(x, y, x + cell, y + dayHeight);
  }
  @Override public boolean onTouchEvent(MotionEvent e) {
    int day = dayAt((int) (e.getX() + .5f), (int) (e.getY() + .5f));
    switch (e.getAction()) {
      case MotionEvent.ACTION_DOWN, MotionEvent.ACTION_MOVE -> {
        if (touched != day) { touched = day; invalidate(); }
        if (e.getAction() == MotionEvent.ACTION_DOWN && day < 0) return false;
      }
      case MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
        if (e.getAction() == MotionEvent.ACTION_UP) click(day);
        touched = -1;
        invalidate();
      }
      default -> {}
    }
    return true;
  }
  private boolean click(int day) {
    if (!isEnabled() || day < from || day > to) return false;
    if (listener != null) {
      Calendar c = Calendar.getInstance();
      c.set(year, month, day);
      listener.onDayClick(this, c);
    }
    return true;
  }
  @Override public boolean onKeyDown(int code, KeyEvent e) {
    int now = touched > 0 ? touched : chosen > 0 ? chosen : 1;
    int by = switch (code) {
      case KeyEvent.KEYCODE_DPAD_LEFT -> rtl() ? 1 : -1;
      case KeyEvent.KEYCODE_DPAD_RIGHT -> rtl() ? -1 : 1;
      case KeyEvent.KEYCODE_DPAD_UP -> -7;
      case KeyEvent.KEYCODE_DPAD_DOWN -> 7;
      default -> 0;
    };
    if (by != 0 && now + by >= 1 && now + by <= days) { touched = now + by; invalidate(); return true; }
    if ((code == KeyEvent.KEYCODE_DPAD_CENTER || code == KeyEvent.KEYCODE_ENTER) && touched > 0) return click(touched);
    return super.onKeyDown(code, e);
  }
  @Override protected void onFocusChanged(boolean has, int direction, Rect before) {
    if (has && touched < 0 && !isInTouchMode()) touched = chosen > 0 ? chosen : 1;
    if (!has) touched = -1;
    invalidate();
    super.onFocusChanged(has, direction, before);
  }

  @Override public AccessibilityNodeProvider getAccessibilityNodeProvider() {
    if (nodes == null) nodes = new Nodes();
    return nodes;
  }
  /** Every day is a node of its own. */
  private final class Nodes extends AccessibilityNodeProvider {
    @Override public AccessibilityNodeInfo createAccessibilityNodeInfo(int id) {
      if (id == View.NO_ID) {
        AccessibilityNodeInfo n = AccessibilityNodeInfo.obtain(SimpleMonthView.this);
        onInitializeAccessibilityNodeInfo(n);
        for (int day = 1; day <= days; day++) n.addChild(SimpleMonthView.this, day);
        return n;
      }
      if (id < 1 || id > days) return null;
      AccessibilityNodeInfo n = AccessibilityNodeInfo.obtain();
      Rect at = bounds(id);
      int[] on = new int[2];
      n.setPackageName(getContext().getPackageName());
      n.setClassName(View.class.getName());
      n.setSource(SimpleMonthView.this, id);
      n.setParent(SimpleMonthView.this);
      n.setText(String.format("%d", id));
      Calendar c = Calendar.getInstance();
      c.set(year, month, id);
      n.setContentDescription(DateFormat.format("dd MMMM yyyy", c));
      n.setBoundsInParent(at);
      getLocationOnScreen(on);
      at.offset(on[0], on[1]);
      n.setBoundsInScreen(at);
      n.setVisibleToUser(getGlobalVisibleRect(new Rect()));
      boolean enabled = isEnabled() && id >= from && id <= to;
      n.setEnabled(enabled);
      if (enabled) { n.setClickable(true); n.addAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_CLICK); }
      if (id == chosen) n.setChecked(true);
      return n;
    }
    @Override public boolean performAction(int id, int action, Bundle args) {
      if (id == View.NO_ID) return SimpleMonthView.super.performAccessibilityAction(action, args);
      return action == AccessibilityNodeInfo.ACTION_CLICK && click(id);
    }
  }
}
