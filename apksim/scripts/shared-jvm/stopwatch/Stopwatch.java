package dev.apksim.stopwatchfixture;

import android.app.Activity;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.os.SystemClock;
import android.view.Gravity;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.util.Locale;

/** A local clock for machines without an SDK Clock APK. Advance across Home without posting hidden ticks. */
public final class Stopwatch extends Activity {
  private long elapsed, started;
  private TextView display;
  private Button toggle;
  private final Runnable tick = this::refresh;

  @Override protected void onCreate(Bundle saved) {
    super.onCreate(saved);
    LinearLayout page = new LinearLayout(this);
    page.setOrientation(LinearLayout.VERTICAL);
    page.setGravity(Gravity.CENTER);
    page.setBackgroundColor(0xff142a36);
    TextView title = new TextView(this);
    title.setText("Stopwatch");
    title.setTextColor(0xff95e8cd);
    title.setTextSize(24);
    title.setGravity(Gravity.CENTER);
    page.addView(title);
    display = new TextView(this);
    display.setTextSize(50);
    display.setGravity(Gravity.CENTER);
    display.setTextColor(0xfff4fff8);
    display.setTypeface(Typeface.MONOSPACE);
    display.setPadding(0, 24, 0, 34);
    page.addView(display);
    toggle = new Button(this);
    toggle.setAllCaps(false);
    toggle.setTextSize(20);
    toggle.setTextColor(0xff142a36);
    GradientDrawable pill = new GradientDrawable();
    pill.setCornerRadius(36);
    pill.setColor(0xff95e8cd);
    toggle.setBackground(pill);
    toggle.setText("Start");
    toggle.setOnClickListener(v -> {
      if (started == 0) started = SystemClock.elapsedRealtime();
      else {
        elapsed += SystemClock.elapsedRealtime() - started;
        started = 0;
      }
      toggle.setText(started == 0 ? "Start" : "Pause");
      refresh();
    });
    page.addView(toggle, 156, 64);
    setContentView(page);
  }

  private void refresh() {
    display.removeCallbacks(tick);
    long ms = elapsed + (started == 0 ? 0 : SystemClock.elapsedRealtime() - started);
    display.setText(String.format(Locale.ROOT, "%02d:%02d.%d", ms / 60000, ms / 1000 % 60, ms / 100 % 10));
    if (started != 0) display.postDelayed(tick, 100 - ms % 100);
  }

  @Override protected void onResume() {
    super.onResume();
    refresh();
  }

  @Override protected void onPause() {
    display.removeCallbacks(tick);
    super.onPause();
  }
}
