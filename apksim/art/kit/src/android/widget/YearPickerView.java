package android.widget;

import android.content.Context;
import android.util.AttributeSet;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import com.android.internal.Res;
import java.util.Calendar;

/** The list of years behind the year in a date picker's header. */
class YearPickerView extends ListView {
  interface OnYearSelectedListener { void onYearChanged(YearPickerView view, int year); }
  private int first = 1900, count = 201, chosen;
  private OnYearSelectedListener listener;
  private final BaseAdapter years = new BaseAdapter() {
    @Override public int getCount() { return count; }
    @Override public Object getItem(int i) { return first + i; }
    @Override public long getItemId(int i) { return first + i; }
    @Override public boolean hasStableIds() { return true; }
    @Override public View getView(int i, View old, ViewGroup parent) {
      TextView v = (TextView) old;
      if (v == null) {
        v = new TextView(getContext());
        v.setId(android.R.id.text1);
        android.util.TypedValue t = new android.util.TypedValue();
        getContext().getTheme().resolveAttribute(android.R.attr.listPreferredItemHeightSmall, t, true);
        v.setMinHeight((int) t.getDimension(getResources().getDisplayMetrics()));
        int pad = (int) (12 * getResources().getDisplayMetrics().density);
        v.setPadding(0, pad, 0, pad);
        v.setGravity(Gravity.CENTER);
        v.setLayoutParams(new AbsListView.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
      }
      boolean on = first + i == chosen;
      v.setTextAppearance(Res.id("style", on ? "TextAppearance.Material.DatePicker.List.YearLabel.Activated" : "TextAppearance.Material.DatePicker.List.YearLabel"));
      v.setActivated(on);
      v.setText(String.format("%d", first + i));
      return v;
    }
  };

  public YearPickerView(Context context, AttributeSet attrs) {
    super(context, attrs);
    setOnItemClickListener((parent, view, position, id) -> {
      setYear(first + position);
      if (listener != null) listener.onYearChanged(this, first + position);
    });
    setAdapter(years);
  }
  void setOnYearSelectedListener(OnYearSelectedListener l) { listener = l; }
  void setRange(Calendar min, Calendar max) {
    first = min.get(Calendar.YEAR);
    count = max.get(Calendar.YEAR) - first + 1;
    years.notifyDataSetChanged();
  }
  void setYear(int year) {
    chosen = year;
    years.notifyDataSetChanged();
    post(() -> {
      View row = getChildAt(0);
      int high = row != null ? row.getHeight() : 0;
      setSelectionFromTop(year - first, (getHeight() - high) / 2);
    });
  }
}
