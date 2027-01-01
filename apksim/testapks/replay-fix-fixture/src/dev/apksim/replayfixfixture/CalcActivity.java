package dev.apksim.replayfixfixture;

import android.app.Activity;
import android.content.Intent;
import android.graphics.Color;
import android.os.Bundle;
import android.util.TypedValue;
import android.view.Gravity;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;

/** Second screen of the two-APK replay fixture (issue 1025): identical in base and fixed builds. */
public final class CalcActivity extends Activity {
  @Override
  protected void onCreate(Bundle savedInstanceState) {
    super.onCreate(savedInstanceState);
    LinearLayout root = new LinearLayout(this);
    root.setOrientation(LinearLayout.VERTICAL);
    root.setGravity(Gravity.CENTER_HORIZONTAL);
    root.setBackgroundColor(Color.WHITE);
    root.setPadding(48, 96, 48, 48);

    TextView title = new TextView(this);
    title.setText("Order Summary");
    title.setTextColor(Color.BLACK);
    title.setTextSize(TypedValue.COMPLEX_UNIT_SP, 28);
    root.addView(title);

    TextView detail = new TextView(this);
    detail.setText("Items: 4 x 2.0");
    detail.setTextColor(Color.DKGRAY);
    detail.setTextSize(TypedValue.COMPLEX_UNIT_SP, 20);
    detail.setPadding(0, 24, 0, 48);
    root.addView(detail);

    Button calc = new Button(this);
    calc.setText("Calculate");
    calc.setAllCaps(false);
    calc.setTextSize(TypedValue.COMPLEX_UNIT_SP, 20);
    calc.setOnClickListener(v -> startActivity(new Intent(this, ResultActivity.class)));
    root.addView(calc);

    setContentView(root);
  }
}
