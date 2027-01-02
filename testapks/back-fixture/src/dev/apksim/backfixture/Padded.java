package dev.apksim.backfixture;

import android.app.Activity;
import android.os.Bundle;
import android.view.ViewGroup;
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
    fits.addView(text, new ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
    setContentView(fits);
  }
}
