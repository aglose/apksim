package dev.apksim.steps;

import android.app.Activity;
import android.content.Intent;
import android.os.Bundle;
import android.view.View;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;

/** The same DEX in several packages. State lives only in the individual Activity instances. */
public class Steps extends Activity {
  public static final class Page extends Steps {}

  private int depth;
  private String name;
  private TextView status;
  private String phase;

  @Override protected void onCreate(Bundle saved) {
    super.onCreate(saved);
    depth = getIntent().getIntExtra("depth", 0);
    name = getPackageName().substring(getPackageName().lastIndexOf('.') + 1) + "-" + depth;
    LinearLayout layout = new LinearLayout(this);
    layout.setOrientation(LinearLayout.VERTICAL);
    status = new TextView(this);
    status.setText(name + " ready");
    layout.addView(status);
    button(layout, "Open", v -> open(new Intent(this, Page.class)));
    button(layout, "Return", v -> {
      setResult(RESULT_OK, new Intent().putExtra("answer", name));
      finish();
    });
    // All three packages handle this action. Neither the intent nor focus identifies its caller.
    button(layout, "Later", v -> v.postDelayed(() -> open(new Intent("dev.apksim.steps.NEXT")), 650));
    button(layout, "Reset", v -> startActivity(new Intent(this, Steps.class)
        .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_SINGLE_TOP)));
    setContentView(layout);
  }

  private void button(LinearLayout layout, String label, View.OnClickListener action) {
    Button button = new Button(this);
    button.setAllCaps(false);
    button.setText(name + " " + label);
    button.setOnClickListener(action);
    layout.addView(button);
  }

  private void open(Intent intent) {
    startActivityForResult(intent.putExtra("depth", depth + 1), 40 + depth);
  }

  @Override protected void onActivityResult(int request, int result, Intent data) {
    super.onActivityResult(request, result, data);
    String answer = result == RESULT_OK ? data.getStringExtra("answer") : "cancel";
    status.setText(name + " received " + answer + " " + request + " " + phase);
  }

  @Override protected void onNewIntent(Intent intent) {
    super.onNewIntent(intent);
    status.setText(name + " reset");
  }

  @Override protected void onStart() { super.onStart(); phase = "started"; }
  @Override protected void onResume() { super.onResume(); phase = "resumed"; }
  @Override protected void onPause() { phase = "paused"; super.onPause(); }
  @Override protected void onStop() { phase = "stopped"; super.onStop(); }
}
