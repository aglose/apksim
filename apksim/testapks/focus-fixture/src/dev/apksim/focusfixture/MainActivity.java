package dev.apksim.focusfixture;

import android.app.Activity;
import android.os.Bundle;
import android.util.Log;
import android.view.Gravity;
import android.view.KeyEvent;
import android.widget.LinearLayout;
import android.widget.TextView;

/**
 * Three rows of three focusable Views; logs which one is focused or clicked. Only cell12 handles a key itself: it takes
 * the up arrow, as a list or a game does, so the focus must stay on it.
 */
public class MainActivity extends Activity {
  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    LinearLayout grid = new LinearLayout(this);
    grid.setOrientation(LinearLayout.VERTICAL);
    for (int r = 0; r < 3; r++) {
      LinearLayout row = new LinearLayout(this);
      for (int c = 0; c < 3; c++) {
        String name = "cell" + r + c;
        TextView cell = new TextView(this);
        cell.setText(name);
        cell.setGravity(Gravity.CENTER);
        cell.setFocusable(true);
        cell.setOnFocusChangeListener((v, focused) -> {
          v.setBackgroundColor(focused ? 0xffffcc00 : 0);
          if (focused) Log.i("focusfixture", "focus " + name);
        });
        cell.setOnClickListener(v -> Log.i("focusfixture", "click " + name));
        if (r == 1 && c == 2) {
          cell.setOnKeyListener((v, code, event) -> {
            if (code != KeyEvent.KEYCODE_DPAD_UP) return false;
            if (event.getAction() == KeyEvent.ACTION_DOWN) Log.i("focusfixture", "key " + name);
            return true;
          });
        }
        row.addView(cell, new LinearLayout.LayoutParams(0, 200, 1));
      }
      grid.addView(row);
    }
    setContentView(grid);
  }
}
