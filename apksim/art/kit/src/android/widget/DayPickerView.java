package android.widget;

import android.content.Context;
import android.content.res.ColorStateList;
import android.content.res.TypedArray;
import android.util.AttributeSet;
import android.view.MotionEvent;
import android.view.VelocityTracker;
import android.view.View;
import android.view.ViewConfiguration;
import android.view.ViewGroup;
import com.android.internal.Res;
import java.util.Calendar;

/** Months side by side, swiped or stepped with the arrows beside a month's name. */
class DayPickerView extends ViewGroup {
  interface OnDaySelectedListener { void onDaySelected(DayPickerView view, Calendar day); }

  private final SimpleMonthView[] months = {new SimpleMonthView(getContext()), new SimpleMonthView(getContext()), new SimpleMonthView(getContext())};
  private final ImageButton prev, next;
  private final Scroller scroller = new Scroller(getContext());
  private final Calendar chosen = Calendar.getInstance(), min = Calendar.getInstance(), max = Calendar.getInstance();
  private int shown, startOfWeek, shift, going; // months since year 0, pixels the shown month is moved by
  private float downX, downY, lastX;
  private boolean dragging;
  private VelocityTracker velocity;
  private OnDaySelectedListener listener;

  int dateLook, weekLook;

  public DayPickerView(Context context) { this(context, null); }
  public DayPickerView(Context context, AttributeSet attrs) { this(context, attrs, android.R.attr.calendarViewStyle, 0); }
  DayPickerView(Context context, AttributeSet attrs, int style, int res) {
    super(context, attrs, style, res);
    int[] names = {android.R.attr.firstDayOfWeek, android.R.attr.minDate, android.R.attr.maxDate, android.R.attr.weekDayTextAppearance,
        android.R.attr.dateTextAppearance, Res.dayHighlightColor, Res.daySelectorColor, Res.monthTextAppearance};
    TypedArray a = context.obtainStyledAttributes(attrs, names, style, res);
    startOfWeek = a.getInt(0, Calendar.getInstance().getFirstDayOfWeek());
    if (!date(a.getString(1), min)) min.set(1900, Calendar.JANUARY, 1);
    if (!date(a.getString(2), max)) max.set(2100, Calendar.DECEMBER, 31);
    int side = getResources().getDimensionPixelOffset(Res.dimen("day_picker_padding_horizontal")), top = getResources().getDimensionPixelOffset(Res.dimen("day_picker_padding_top"));
    for (SimpleMonthView m : months) {
      m.setPaddingRelative(side, top, side, 0);
      int look = a.getResourceId(7, 0);
      if (look != 0) m.setMonthTextAppearance(look);
      look = weekLook = a.getResourceId(3, 0);
      if (look != 0) m.setDayOfWeekTextAppearance(look);
      look = dateLook = a.getResourceId(4, 0);
      if (look != 0) m.setDayTextAppearance(look);
      ColorStateList c = a.getColorStateList(6);
      if (c != null) m.setDaySelectorColor(c);
      c = a.getColorStateList(5);
      if (c != null) m.setDayHighlightColor(c);
      m.setOnDayClickListener((view, day) -> {
        setDate(day.getTimeInMillis());
        if (listener != null) listener.onDaySelected(this, day);
      });
      m.setId(Res.id("id", "month_view"));
    }
    addView(months[1]);
    addView(months[0]);
    addView(months[2]);
    a.recycle();
    prev = arrow("ic_chevron_start", "date_picker_prev_month_button", -1);
    next = arrow("ic_chevron_end", "date_picker_next_month_button", 1);
    ColorStateList title = months[1].titleColor();
    if (title != null) { prev.setImageTintList(title); next.setImageTintList(title); }
    setDate(Math.min(Math.max(System.currentTimeMillis(), min.getTimeInMillis()), max.getTimeInMillis()));
  }
  private ImageButton arrow(String icon, String says, int by) {
    ImageButton b = new ImageButton(getContext());
    b.setId(Res.id("id", by < 0 ? "prev" : "next"));
    int size = (int) (48 * getResources().getDisplayMetrics().density);
    b.setMinimumWidth(size);
    b.setMinimumHeight(size);
    b.setImageResource(Res.drawable(icon));
    TypedArray a = getContext().obtainStyledAttributes(new int[] {android.R.attr.selectableItemBackgroundBorderless});
    b.setBackground(a.getDrawable(0));
    a.recycle();
    b.setPadding(0, 0, 0, 0);
    b.setContentDescription(getContext().getText(Res.string(says)));
    b.setOnClickListener(v -> go(shown + by, true));
    addView(b);
    return b;
  }
  static boolean date(String s, Calendar into) {
    if (s == null || s.isEmpty()) return false;
    String[] p = s.split("/");
    if (p.length != 3) return false;
    try { into.set(Integer.parseInt(p[2]), Integer.parseInt(p[0]) - 1, Integer.parseInt(p[1])); return true; }
    catch (NumberFormatException e) { return false; }
  }
  private static int index(Calendar c) { return c.get(Calendar.YEAR) * 12 + c.get(Calendar.MONTH); }

  void setOnDaySelectedListener(OnDaySelectedListener l) { listener = l; }
  long getDate() { return chosen.getTimeInMillis(); }
  void setDate(long at) { setDate(at, false); }
  void setDate(long at, boolean animate) {
    chosen.setTimeInMillis(Math.min(Math.max(at, min.getTimeInMillis()), max.getTimeInMillis()));
    go(index(chosen), animate);
    fill();
  }
  void setMinDate(long at) { min.setTimeInMillis(at); limits(); }
  long getMinDate() { return min.getTimeInMillis(); }
  void setMaxDate(long at) { max.setTimeInMillis(at); limits(); }
  long getMaxDate() { return max.getTimeInMillis(); }
  private void limits() { setDate(chosen.getTimeInMillis()); }
  void setFirstDayOfWeek(int v) { startOfWeek = v; fill(); }
  int getFirstDayOfWeek() { return startOfWeek; }
  void each(java.util.function.Consumer<SimpleMonthView> what) { for (SimpleMonthView m : months) what.accept(m); }
  boolean bounds(long date, android.graphics.Rect out) {
    Calendar c = Calendar.getInstance();
    c.setTimeInMillis(date);
    if (index(c) != shown) { out.setEmpty(); return false; }
    out.set(months[1].bounds(c.get(Calendar.DAY_OF_MONTH)));
    return true;
  }

  private void go(int month, boolean animate) {
    month = Math.min(Math.max(month, index(min)), index(max));
    if (month == shown) { if (!animate && shift != 0) { shift = 0; requestLayout(); } return; }
    if (animate && getWidth() > 0 && Math.abs(month - shown) == 1) {
      settle(month - shown);
      return;
    }
    scroller.abortAnimation();
    shown = month;
    shift = going = 0;
    fill();
  }
  private void settle(int by) {
    int width = getWidth() * (getLayoutDirection() == LAYOUT_DIRECTION_RTL ? -1 : 1);
    going = by;
    scroller.startScroll(shift, 0, -by * width - shift, 0, 300);
    invalidate();
  }
  @Override public void computeScroll() {
    if (!scroller.computeScrollOffset()) return;
    shift = scroller.getCurrX();
    if (scroller.isFinished() || shift == scroller.getFinalX()) {
      scroller.abortAnimation();
      int by = going;
      going = shift = 0;
      if (by != 0) { shown += by; fill(); }
    }
    place();
    postInvalidateOnAnimation();
  }
  private void fill() {
    for (int i = 0; i < 3; i++) {
      int m = shown + i - 1, year = Math.floorDiv(m, 12), month = Math.floorMod(m, 12);
      months[i].setMonthParams(index(chosen) == m ? chosen.get(Calendar.DAY_OF_MONTH) : -1, month, year, startOfWeek,
          index(min) == m ? min.get(Calendar.DAY_OF_MONTH) : 1, index(max) == m ? max.get(Calendar.DAY_OF_MONTH) : 31);
      months[i].setEnabled(isEnabled());
      months[i].setVisibility(m < index(min) || m > index(max) ? INVISIBLE : VISIBLE);
      months[i].setImportantForAccessibility(i == 1 ? IMPORTANT_FOR_ACCESSIBILITY_YES : IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
    }
    if (prev == null || next == null) return;
    prev.setVisibility(shown > index(min) ? VISIBLE : INVISIBLE);
    next.setVisibility(shown < index(max) ? VISIBLE : INVISIBLE);
    place();
  }
  @Override public void setEnabled(boolean v) { super.setEnabled(v); fill(); }

  @Override protected void onMeasure(int ws, int hs) {
    for (SimpleMonthView m : months) m.measure(ws, hs);
    setMeasuredDimension(months[1].getMeasuredWidth(), months[1].getMeasuredHeight());
    int w = MeasureSpec.makeMeasureSpec(getMeasuredWidth(), MeasureSpec.AT_MOST), h = MeasureSpec.makeMeasureSpec(getMeasuredHeight(), MeasureSpec.AT_MOST);
    prev.measure(w, h);
    next.measure(w, h);
  }
  @Override protected void onLayout(boolean changed, int l, int t, int r, int b) {
    place();
    SimpleMonthView m = months[1];
    boolean rtl = getLayoutDirection() == LAYOUT_DIRECTION_RTL;
    for (ImageButton v : new ImageButton[] {prev, next}) {
      int w = v.getMeasuredWidth(), h = v.getMeasuredHeight(), y = m.getPaddingTop() + (m.getMonthHeight() - h) / 2;
      int x = v == prev != rtl ? m.getPaddingLeft() + (m.getCellWidth() - w) / 2 : r - l - m.getPaddingRight() - (m.getCellWidth() - w) / 2 - w;
      v.layout(x, y, x + w, y + h);
    }
  }
  private void place() {
    int w = getWidth(), h = getHeight(), side = getLayoutDirection() == LAYOUT_DIRECTION_RTL ? -w : w;
    if (w == 0) return;
    for (int i = 0; i < 3; i++) { int x = shift + (i - 1) * side; months[i].layout(x, 0, x + w, h); }
  }

  @Override public boolean onInterceptTouchEvent(MotionEvent e) {
    switch (e.getActionMasked()) {
      case MotionEvent.ACTION_DOWN -> {
        downX = lastX = e.getX();
        downY = e.getY();
        dragging = !scroller.isFinished();
      }
      case MotionEvent.ACTION_MOVE -> {
        float dx = Math.abs(e.getX() - downX);
        if (!dragging && dx > ViewConfiguration.get(getContext()).getScaledTouchSlop() && dx > 2 * Math.abs(e.getY() - downY)) begin(e.getX());
      }
      default -> {}
    }
    return dragging;
  }
  private void begin(float x) {
    dragging = true;
    scroller.abortAnimation();
    lastX = x;
    if (getParent() != null) getParent().requestDisallowInterceptTouchEvent(true);
  }
  @Override public boolean onTouchEvent(MotionEvent e) {
    if (velocity == null) velocity = VelocityTracker.obtain();
    velocity.addMovement(e);
    switch (e.getActionMasked()) {
      case MotionEvent.ACTION_MOVE -> {
        if (!dragging && Math.abs(e.getX() - downX) > ViewConfiguration.get(getContext()).getScaledTouchSlop()) begin(e.getX());
        if (dragging) {
          int side = getLayoutDirection() == LAYOUT_DIRECTION_RTL ? -1 : 1, w = getWidth();
          shift += (int) (e.getX() - lastX);
          lastX = e.getX();
          int low = shown < index(max) ? -w : 0, high = shown > index(min) ? w : 0;
          shift = side * Math.min(Math.max(side * shift, low), high);
          place();
          invalidate();
        }
      }
      case MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
        if (dragging) {
          velocity.computeCurrentVelocity(1000);
          int side = getLayoutDirection() == LAYOUT_DIRECTION_RTL ? -1 : 1;
          float speed = side * velocity.getXVelocity();
          int by = 0, far = side * shift;
          if (Math.abs(speed) > 400 * getResources().getDisplayMetrics().density && Math.abs(far) > 0) by = speed < 0 ? 1 : -1;
          else if (Math.abs(far) > getWidth() / 2) by = far < 0 ? 1 : -1;
          if (by * far > 0 || e.getActionMasked() == MotionEvent.ACTION_CANCEL) by = 0;
          settle(by);
          dragging = false;
        }
        velocity.recycle();
        velocity = null;
      }
      default -> {}
    }
    return true;
  }
}
