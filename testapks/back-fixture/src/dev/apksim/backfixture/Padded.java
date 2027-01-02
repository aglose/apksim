package dev.apksim.backfixture;

import android.app.Activity;
import android.app.Dialog;
import android.os.Bundle;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.Window;
import android.view.WindowManager;
import android.widget.FrameLayout;
import android.widget.TextView;

/**
 * A view with fitsSystemWindows in a window that is laid out between the bars, which an app for Android 14 or lower gets
 * (scripts/cutout-check.py). The window keeps clear of the bars and the cutout, and the view has nothing left to do.
 */
public class Padded extends Activity {
  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    FrameLayout fits = new FrameLayout(this);
    fits.setFitsSystemWindows(true);
    TextView text = new TextView(this);
    text.setText("inside");
    text.setOnClickListener(v -> next(text));
    fits.addView(text, new ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
    setContentView(fits);
  }

  /** The next kind of window: behind the navigation bar, then behind the status bar, then with a dialog at the bottom that is as tall as its text. */
  private void next(TextView text) {
    Window window = getWindow();
    switch (text.getText().toString()) {
      case "inside" -> {
        window.addFlags(WindowManager.LayoutParams.FLAG_TRANSLUCENT_NAVIGATION);
        text.setText("behind navigation");
      }
      case "behind navigation" -> {
        window.clearFlags(WindowManager.LayoutParams.FLAG_TRANSLUCENT_NAVIGATION);
        window.getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN);
        text.setText("behind status");
      }
      default -> {
        TextView low = new TextView(this);
        low.setText("low");
        Dialog dialog = new Dialog(this, android.R.style.Theme_Material_Light_NoActionBar);
        dialog.setContentView(low, new ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 200));
        dialog.getWindow().setGravity(Gravity.BOTTOM);
        dialog.getWindow().setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        dialog.show();
      }
    }
  }
}
