package android.app;

import android.content.Context;
import android.content.DialogInterface;
import android.content.DialogInterface.OnClickListener;
import android.os.Bundle;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.ViewGroup;
import android.widget.DatePicker;
import android.widget.DatePicker.OnDateChangedListener;
import android.widget.FrameLayout;
import com.android.internal.Res;
import java.util.Calendar;

/** A dialog around a DatePicker. */
public class DatePickerDialog extends AlertDialog implements OnClickListener, OnDateChangedListener {
  public interface OnDateSetListener { void onDateSet(DatePicker view, int year, int month, int dayOfMonth); }

  private final DatePicker picker;
  private OnDateSetListener listener;

  public DatePickerDialog(Context context) { this(context, 0, null, Calendar.getInstance(), -1, -1, -1); }
  public DatePickerDialog(Context context, int themeResId) { this(context, themeResId, null, Calendar.getInstance(), -1, -1, -1); }
  public DatePickerDialog(Context context, OnDateSetListener listener, int year, int month, int dayOfMonth) { this(context, 0, listener, null, year, month, dayOfMonth); }
  public DatePickerDialog(Context context, int themeResId, OnDateSetListener listener, int year, int monthOfYear, int dayOfMonth) {
    this(context, themeResId, listener, null, year, monthOfYear, dayOfMonth);
  }
  private DatePickerDialog(Context context, int theme, OnDateSetListener listener, Calendar now, int year, int month, int day) {
    super(context, theme(context, theme, android.R.attr.datePickerDialogTheme));
    Context own = getContext();
    picker = new DatePicker(own);
    picker.setId(Res.id("id", "datePicker"));
    picker.setSpinnersShown(true);
    picker.setCalendarViewShown(false);
    picker.setLayoutParams(new FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER_HORIZONTAL));
    setView(picker);
    setButton(BUTTON_POSITIVE, own.getString(android.R.string.ok), this);
    setButton(BUTTON_NEGATIVE, own.getString(android.R.string.cancel), this);
    if (now != null) { year = now.get(Calendar.YEAR); month = now.get(Calendar.MONTH); day = now.get(Calendar.DAY_OF_MONTH); }
    picker.init(year, month, day, this);
    this.listener = listener;
  }
  static int theme(Context context, int given, int attr) {
    if (given != 0) return given;
    TypedValue v = new TypedValue();
    context.getTheme().resolveAttribute(attr, v, true);
    return v.resourceId;
  }

  @Override public void onDateChanged(DatePicker view, int year, int month, int dayOfMonth) { picker.init(year, month, dayOfMonth, this); }
  public void setOnDateSetListener(OnDateSetListener l) { listener = l; }
  @Override public void onClick(DialogInterface dialog, int which) {
    if (which == BUTTON_NEGATIVE) cancel();
    if (which != BUTTON_POSITIVE || listener == null) return;
    picker.clearFocus(); // so that a value being typed counts
    listener.onDateSet(picker, picker.getYear(), picker.getMonth(), picker.getDayOfMonth());
  }
  public DatePicker getDatePicker() { return picker; }
  public void updateDate(int year, int month, int dayOfMonth) { picker.updateDate(year, month, dayOfMonth); }
  @Override public Bundle onSaveInstanceState() {
    Bundle b = super.onSaveInstanceState();
    b.putInt("year", picker.getYear());
    b.putInt("month", picker.getMonth());
    b.putInt("day", picker.getDayOfMonth());
    return b;
  }
  @Override public void onRestoreInstanceState(Bundle b) {
    super.onRestoreInstanceState(b);
    picker.init(b.getInt("year"), b.getInt("month"), b.getInt("day"), this);
  }
}
