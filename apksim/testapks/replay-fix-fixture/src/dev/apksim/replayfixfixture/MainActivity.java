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

/** First screen of the two-APK replay fixture (issue 1025): identical in base and fixed builds. */
public final class MainActivity extends Activity {
  @Override
  protected void onCreate(Bundle savedInstanceState) {
    super.onCreate(savedInstanceState);
    LinearLayout root = new LinearLayout(this);
    root.setOrientation(LinearLayout.VERTICAL);
    root.setGravity(Gravity.CENTER_HORIZONTAL);
    root.setBackgroundColor(Color.WHITE);
    root.setPadding(48, 96, 48, 48);

    TextView title = new TextView(this);
    title.setText("Replay Fix Sample");
    title.setTextColor(Color.BLACK);
    title.setTextSize(TypedValue.COMPLEX_UNIT_SP, 28);
    root.addView(title);

    TextView status = new TextView(this);
    status.setText("Step 1: Home");
    status.setTextColor(Color.DKGRAY);
    status.setTextSize(TypedValue.COMPLEX_UNIT_SP, 18);
    status.setPadding(0, 24, 0, 48);
    root.addView(status);

    Button open = new Button(this);
    open.setText("Open Calculator");
    open.setAllCaps(false);
    open.setTextSize(TypedValue.COMPLEX_UNIT_SP, 20);
    open.setOnClickListener(v -> startActivity(new Intent(this, CalcActivity.class)));
    root.addView(open);

    setContentView(root);
  }
}
