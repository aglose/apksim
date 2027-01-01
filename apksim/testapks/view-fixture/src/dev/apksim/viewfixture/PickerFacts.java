package dev.apksim.viewfixture;

import android.app.Activity;
import android.app.DatePickerDialog;
import android.app.TimePickerDialog;
import android.content.Context;
import android.content.Intent;
import android.os.Bundle;
import android.os.Parcelable;
import android.util.SparseArray;
import android.view.ContextThemeWrapper;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.CalendarView;
import android.widget.DatePicker;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.NumberPicker;
import android.widget.ScrollView;
import android.widget.SearchView;
import android.widget.TextView;
import android.widget.TimePicker;
import java.util.Calendar;
import java.util.GregorianCalendar;

/** The platform's compound widgets: search, wheels, calendars and clocks. As an activity it shows one of them. */
public class PickerFacts extends Activity {
  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    show(getIntent());
  }
  @Override protected void onNewIntent(Intent i) { super.onNewIntent(i); show(i); }
  private void show(Intent i) {
    String what = i.getData() == null ? "date" : i.getData().getHost();
    if (what.equals("datedialog")) { new DatePickerDialog(this, (v, y, m, d) -> setTitle(y + "-" + m + "-" + d), 2024, 1, 29).show(); return; }
    if (what.equals("timedialog")) { new TimePickerDialog(this, (v, h, m) -> setTitle(h + ":" + m), 14, 35, false).show(); return; }
    if (what.equals("handle")) { // a finger on the handle of a long list, between two sections
      android.widget.ListView list = new android.widget.ListView(this);
      setContentView(list);
      list.setAdapter(new MoreFacts.Named(this));
      list.setFastScrollEnabled(true);
      list.postDelayed(() -> { float x = list.getWidth() - 4; MoreFacts.pull(list, 0, x, 60); MoreFacts.pull(list, 2, x, list.getHeight() * .45f); }, 300);
      return;
    }
    if (what.equals("typing")) {
      TimePickerDialog d = new TimePickerDialog(this, (v, h, m) -> setTitle(h + ":" + m), 14, 35, false);
      d.show();
      d.findViewById(getResources().getIdentifier("toggle_mode", "id", "android")).performClick();
      return;
    }
    if (what.equals("web")) {
      android.webkit.WebView w = new android.webkit.WebView(this);
      w.setWebViewClient(new android.webkit.WebViewClient() { @Override public boolean shouldOverrideUrlLoading(android.webkit.WebView v, String url) { setTitle(url); return true; } });
      StringBuilder more = new StringBuilder();
      for (int n = 0; n < 40; n++) more.append("<li>Row ").append(n).append("</li>");
      w.loadDataWithBaseURL("https://example.org/a/", "<html><head><title>T</title><style>p{color:red}</style></head><body><h1>A page</h1><p>Some <b>bold</b> and <i>italic</i> text with <a href='next.html'>a link</a>.</p><ul>" + more + "</ul></body></html>", "text/html", "utf-8", null);
      setContentView(w);
      return;
    }
    if (java.util.Arrays.asList("tabs", "video", "drag", "magnifier").contains(what)) { setContentView(SceneFacts.view(this, what)); return; }
    if (what.equals("select")) { setContentView(SmallFacts.select(this)); return; }
    if (what.equals("keys")) { // control and a letter: the view with focus, then the options menu
      told = new TextView(this) {
        @Override public boolean onKeyShortcut(int code, android.view.KeyEvent e) {
          if (code != android.view.KeyEvent.KEYCODE_K) return super.onKeyShortcut(code, e);
          append(" view");
          return true;
        }
      };
      told.setText("keys:");
      told.setFocusableInTouchMode(true);
      setContentView(told);
      told.requestFocus();
      invalidateOptionsMenu();
      return;
    }
    if (what.equals("slow")) { setContentView(slow(this)); return; }
    if (what.equals("dark")) { setContentView(SmallFacts.view(this)); return; }
    ScrollView all = new ScrollView(this);
    all.setBackgroundColor(-1);
    LinearLayout in = new LinearLayout(this);
    in.setOrientation(LinearLayout.VERTICAL);
    in.setGravity(Gravity.CENTER_HORIZONTAL);
    all.addView(in);
    for (View v : views(this, what)) in.addView(v, new LinearLayout.LayoutParams(-2, -2));
    setContentView(all);
  }
  private TextView told;
  @Override public boolean onCreateOptionsMenu(android.view.Menu m) { if (told != null) getMenuInflater().inflate(R.menu.keys, m); return true; }
  @Override public boolean onOptionsItemSelected(android.view.MenuItem i) { told.append(" " + i.getTitle()); return true; }
  @Override public boolean onKeyShortcut(int code, android.view.KeyEvent e) { if (told != null && code == android.view.KeyEvent.KEYCODE_J) told.append(" activity"); return super.onKeyShortcut(code, e); }

  /** A view that falls behind a finger, and says how fast the finger was all the same. */
  private static View slow(Activity a) {
    TextView v = new TextView(a);
    v.setText("falls behind");
    android.view.VelocityTracker pace = android.view.VelocityTracker.obtain();
    int[] moves = {0};
    v.setOnTouchListener((view, e) -> {
      pace.addMovement(e);
      if (e.getActionMasked() == 2 && ++moves[0] % 5 == 0) android.os.SystemClock.sleep(90);
      if (e.getActionMasked() == 1) {
        pace.computeCurrentVelocity(1000);
        float y = pace.getYVelocity();
        v.setText(e.getEventTime() - e.getDownTime() == 300 && y > 3000 && y < 3700 ? "kept pace" : "pace " + y + " after " + (e.getEventTime() - e.getDownTime()));
      }
      return true;
    });
    return v;
  }
  private static View[] views(Activity a, String what) {
    Context light = new ContextThemeWrapper(a, android.R.style.Theme_Material_Light);
    switch (what) {
      case "date": return new View[] {date(light, android.R.style.Widget_Material_Light_DatePicker)};
      case "wheels": return new View[] {spinner(light, true), spinner(light, false), number(light)};
      case "time": return new View[] {time(light, false), time(light, true)};
      case "calendar": return new View[] {calendar(light)};
      case "search": return new View[] {search(light, true), search(light, false)};
      default: throw new IllegalArgumentException(what);
    }
  }
  private static DatePicker date(Context c, int style) {
    DatePicker p = new DatePicker(c, null, android.R.attr.datePickerStyle, style);
    p.init(2024, 1, 29, null);
    return p;
  }
  private static View spinner(Context c, boolean date) {
    Context holo = new ContextThemeWrapper(c, android.R.style.Theme_Holo_Light);
    if (date) {
      DatePicker p = new DatePicker(holo);
      p.setCalendarViewShown(false);
      p.init(2024, 1, 29, null);
      return p;
    }
    TimePicker p = new TimePicker(holo);
    p.setHour(14);
    p.setMinute(35);
    return p;
  }
  private static NumberPicker number(Context c) {
    NumberPicker n = new NumberPicker(c);
    n.setMinValue(3);
    n.setMaxValue(40);
    n.setValue(39);
    return n;
  }
  private static TimePicker time(Context c, boolean full) {
    TimePicker p = new TimePicker(c);
    p.setIs24HourView(full);
    p.setHour(14);
    p.setMinute(35);
    return p;
  }
  private static CalendarView calendar(Context c) {
    CalendarView v = new CalendarView(c);
    v.setDate(new GregorianCalendar(2024, 1, 29).getTimeInMillis());
    return v;
  }
  private static SearchView search(Context c, boolean shut) {
    SearchView s = new SearchView(c);
    s.setIconifiedByDefault(shut);
    s.setQueryHint("Find a thing");
    return s;
  }

  private static FrameLayout stage;
  static void run(Main a) {
    a.root.removeAllViews();
    a.root.addView(stage = new FrameLayout(a)); // a pager fills itself only in a window
    Context light = new ContextThemeWrapper(a, android.R.style.Theme_Material_Light);
    SearchView s = search(light, true);
    tree("search.shut", s, 700, 300);
    s.setIconified(false);
    s.setQuery("abc", false);
    tree("search.open", s, 700, 300);
    StringBuilder said = new StringBuilder();
    s.setOnQueryTextListener(new SearchView.OnQueryTextListener() {
      @Override public boolean onQueryTextSubmit(String q) { said.append("submit ").append(q).append(';'); return true; }
      @Override public boolean onQueryTextChange(String q) { said.append("change ").append(q).append(';'); return true; }
    });
    s.setOnCloseListener(() -> { said.append("close;"); return false; });
    s.setQuery("abcd", true);
    s.setQuery("", false);
    s.setIconified(true);
    Facts.say("search.said", () -> said + "" + s.isIconified() + " " + s.getQuery() + " " + s.getQueryHint());

    NumberPicker n = number(light);
    tree("number", n, 700, 700);
    StringBuilder turned = new StringBuilder();
    n.setOnValueChangedListener((p, was, is) -> turned.append(was).append('>').append(is).append(' '));
    n.setValue(500);
    Facts.say("number.limits", () -> n.getValue() + " " + n.getMinValue() + " " + n.getMaxValue() + " " + n.getWrapSelectorWheel() + " " + turned);
    n.setMaxValue(4);
    Facts.say("number.short", () -> n.getValue() + " " + n.getWrapSelectorWheel());
    n.setDisplayedValues(new String[] {"low", "high"});
    tree("number.named", n, 700, 700);

    DatePicker d = date(light, android.R.style.Widget_Material_Light_DatePicker);
    tree("date", d, 740, 1500);
    StringBuilder dates = new StringBuilder();
    d.setOnDateChangedListener((v, y, m, day) -> dates.append(y).append('-').append(m).append('-').append(day).append(' '));
    d.updateDate(2025, 1, 31);
    d.setMaxDate(new GregorianCalendar(2025, 0, 15, 12, 0).getTimeInMillis());
    Facts.say("date.changed", () -> dates + "| " + d.getYear() + " " + d.getMonth() + " " + d.getDayOfMonth() + " " + d.getFirstDayOfWeek());
    SparseArray<Parcelable> state = new SparseArray<>();
    d.setId(77);
    d.saveHierarchyState(state);
    DatePicker again = new DatePicker(light);
    again.setId(77);
    again.restoreHierarchyState(state);
    Facts.say("date.restored", () -> again.getYear() + " " + again.getMonth() + " " + again.getDayOfMonth());
    stage.removeAllViews();
    DatePicker w = (DatePicker) spinner(light, true);
    tree("date.wheels", w, 740, 900);

    TimePicker t = time(light, false);
    tree("time", t, 740, 1500);
    StringBuilder times = new StringBuilder();
    t.setOnTimeChangedListener((v, h, m) -> times.append(h).append(':').append(m).append(' '));
    t.setHour(3);
    t.setCurrentMinute(7);
    View pm = t.findViewById(a.getResources().getIdentifier("pm_label", "id", "android"));
    pm.performClick();
    Facts.say("time.changed", () -> times + "| " + t.getHour() + ":" + t.getMinute() + " " + t.is24HourView() + " " + t.validateInput());
    tree("time.full", time(light, true), 740, 1500);
    tree("time.wheels", spinner(light, false), 740, 900);

    CalendarView c = calendar(light);
    tree("calendar", c, 740, 1500);
    Calendar was = Calendar.getInstance();
    was.setTimeInMillis(c.getDate());
    Facts.say("calendar.date", () -> was.get(Calendar.YEAR) + " " + was.get(Calendar.DAY_OF_YEAR) + " " + c.getFirstDayOfWeek() + " " + c.getWeekDayTextAppearance());
  }

  private static void tree(String name, View v, int width, int height) {
    stage.removeAllViews();
    stage.addView(v);
    v.measure(View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.AT_MOST), View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.AT_MOST));
    v.layout(0, 0, v.getMeasuredWidth(), v.getMeasuredHeight());
    StringBuilder out = new StringBuilder();
    node(v, 0, 0, out);
    Facts.say(name, () -> out.toString());
  }
  private static void node(View v, int x, int y, StringBuilder out) {
    if (v.getVisibility() == View.GONE) return;
    x += v.getLeft();
    y += v.getTop();
    String type = v.getClass().getName();
    type = type.substring(type.lastIndexOf('.') + 1);
    String id = v.getId() == View.NO_ID || v.getId() >>> 24 != 1 ? type : v.getResources().getResourceEntryName(v.getId());
    if (out.length() > 0) out.append("; ");
    out.append(id).append(' ').append(x).append(',').append(y).append(' ').append(v.getWidth()).append('x').append(v.getHeight());
    if (v instanceof TextView && ((TextView) v).length() > 0) out.append(" '").append(((TextView) v).getText()).append('\'');
    if (v.getVisibility() != View.VISIBLE) out.append(" hidden");
    if (v.isActivated()) out.append(" on");
    if (v instanceof ViewGroup) for (int i = 0; i < ((ViewGroup) v).getChildCount(); i++) node(((ViewGroup) v).getChildAt(i), x, y, out);
  }
}
