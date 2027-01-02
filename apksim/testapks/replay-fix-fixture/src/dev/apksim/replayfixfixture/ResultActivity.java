package dev.apksim.replayfixfixture;

import android.app.Activity;
import android.graphics.Color;
import android.graphics.Typeface;
import android.os.Bundle;
import android.util.TypedValue;
import android.view.Gravity;
import android.widget.LinearLayout;
import android.widget.TextView;

/**
 * Third screen of the two-APK replay fixture (issue 1025). Base and fixed builds differ only in
 * {@link #CALCULATED_TOTAL}.
 */
public final class ResultActivity extends Activity {
  static final String CALCULATED_TOTAL = "Total: 1.0";

  @Override
  protected void onCreate(Bundle savedInstanceState) {
    super.onCreate(savedInstanceState);
    LinearLayout root = new LinearLayout(this);
    root.setOrientation(LinearLayout.VERTICAL);
    root.setGravity(Gravity.CENTER_HORIZONTAL);
    root.setBackgroundColor(Color.WHITE);
    root.setPadding(48, 96, 48, 48);

    TextView title = new TextView(this);
    title.setText("Calculated Result");
    title.setTextColor(Color.BLACK);
    title.setTextSize(TypedValue.COMPLEX_UNIT_SP, 28);
    root.addView(title);

    TextView result = new TextView(this);
    result.setText(CALCULATED_TOTAL);
    result.setTextColor(Color.BLACK);
    result.setTypeface(Typeface.DEFAULT_BOLD);
    result.setTextSize(TypedValue.COMPLEX_UNIT_SP, 32);
    result.setPadding(0, 32, 0, 32);
    root.addView(result);

    setContentView(root);
  }
}
