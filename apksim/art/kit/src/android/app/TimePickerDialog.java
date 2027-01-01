package android.app;

import android.content.Context;
import android.content.DialogInterface;
import android.content.DialogInterface.OnClickListener;
import android.os.Bundle;
import android.view.Gravity;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.TimePicker;
import android.widget.TimePicker.OnTimeChangedListener;
import com.android.internal.Res;

/** A dialog around a TimePicker. */
public class TimePickerDialog extends AlertDialog implements OnClickListener, OnTimeChangedListener {
  public interface OnTimeSetListener { void onTimeSet(TimePicker view, int hourOfDay, int minute); }

  private final TimePicker picker;
  private final OnTimeSetListener listener;
  private final int hour, minute;
  private final boolean is24;

  public TimePickerDialog(Context context, OnTimeSetListener listener, int hourOfDay, int minute, boolean is24HourView) { this(context, 0, listener, hourOfDay, minute, is24HourView); }
  public TimePickerDialog(Context context, int themeResId, OnTimeSetListener listener, int hourOfDay, int minute, boolean is24HourView) {
    super(context, DatePickerDialog.theme(context, themeResId, android.R.attr.timePickerDialogTheme));
    this.listener = listener;
    hour = hourOfDay;
    this.minute = minute;
    is24 = is24HourView;
    Context own = getContext();
    picker = new TimePicker(own);
    picker.setId(Res.id("id", "timePicker"));
    picker.setLayoutParams(new FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER_HORIZONTAL));
    setView(picker);
    setButton(BUTTON_POSITIVE, own.getString(android.R.string.ok), this);
    setButton(BUTTON_NEGATIVE, own.getString(android.R.string.cancel), this);
    picker.setIs24HourView(is24);
    picker.setCurrentHour(hour);
    picker.setCurrentMinute(minute);
    picker.setOnTimeChangedListener(this);
  }

  public TimePicker getTimePicker() { return picker; }
  @Override public void onTimeChanged(TimePicker view, int hourOfDay, int minute) {}
  @Override public void show() {
    super.show();
    getButton(BUTTON_POSITIVE).setOnClickListener(v -> {
      if (!picker.validateInput()) return;
      onClick(this, BUTTON_POSITIVE);
      picker.clearFocus();
      dismiss();
    });
  }
  @Override public void onClick(DialogInterface dialog, int which) {
    if (which == BUTTON_NEGATIVE) cancel();
    if (which == BUTTON_POSITIVE && listener != null) listener.onTimeSet(picker, picker.getCurrentHour(), picker.getCurrentMinute());
  }
  public void updateTime(int hourOfDay, int minuteOfHour) {
    picker.setCurrentHour(hourOfDay);
    picker.setCurrentMinute(minuteOfHour);
  }
  @Override public Bundle onSaveInstanceState() {
    Bundle b = super.onSaveInstanceState();
    b.putInt("hour", picker.getCurrentHour());
    b.putInt("minute", picker.getCurrentMinute());
    b.putBoolean("is24hour", picker.is24HourView());
    return b;
  }
  @Override public void onRestoreInstanceState(Bundle b) {
    super.onRestoreInstanceState(b);
    picker.setIs24HourView(b.getBoolean("is24hour"));
    picker.setCurrentHour(b.getInt("hour"));
    picker.setCurrentMinute(b.getInt("minute"));
  }
}
