package dev.apksim.peer;

import android.app.Activity;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.view.Gravity;
import android.view.View;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;

/** The peer's screens, built from plain views: a title, lines of text and pill buttons, inset below the status bar. */
final class Screen {
  static final int GREEN = Color.rgb(0x0B, 0x6E, 0x4F);
  final LinearLayout root;
  private final Activity activity;

  Screen(Activity activity, String title) {
    this.activity = activity;
    float d = activity.getResources().getDisplayMetrics().density;
    root = new LinearLayout(activity);
    root.setOrientation(LinearLayout.VERTICAL);
    root.setPadding(px(24), px(72), px(24), px(24));
    root.setBackgroundColor(Color.WHITE);
    root.setOnApplyWindowInsetsListener((v, insets) -> {
      v.setPadding(px(24), insets.getSystemWindowInsetTop() + px(32), px(24), insets.getSystemWindowInsetBottom() + px(24));
      return insets;
    });
    TextView t = new TextView(activity);
    t.setText(title);
    t.setTextSize(28);
    t.setTextColor(Color.rgb(0x1B, 0x1C, 0x1A));
    root.addView(t);
    activity.setContentView(root);
  }

  TextView line(String s) {
    TextView t = new TextView(activity);
    t.setText(s);
    t.setTextSize(17);
    t.setTextColor(Color.rgb(0x40, 0x48, 0x43));
    t.setPadding(0, px(16), 0, 0);
    root.addView(t);
    return t;
  }

  Button button(String label, boolean filled, View.OnClickListener click) {
    Button b = new Button(activity);
    b.setText(label);
    b.setAllCaps(false);
    b.setTextSize(16);
    b.setTextColor(filled ? Color.WHITE : GREEN);
    GradientDrawable bg = new GradientDrawable();
    bg.setCornerRadius(px(24));
    if (filled) bg.setColor(GREEN);
    else {
      bg.setColor(Color.WHITE);
      bg.setStroke(px(1), Color.rgb(0x70, 0x79, 0x74));
    }
    b.setBackground(bg);
    b.setStateListAnimator(null);
    b.setOnClickListener(click);
    LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, px(48));
    lp.topMargin = px(16);
    b.setGravity(Gravity.CENTER);
    root.addView(b, lp);
    return b;
  }

  private int px(float dp) {
    return Math.round(dp * activity.getResources().getDisplayMetrics().density);
  }
}
