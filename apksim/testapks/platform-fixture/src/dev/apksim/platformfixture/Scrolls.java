package dev.apksim.platformfixture;

import android.app.Activity;
import android.os.Bundle;
import android.os.Handler;
import android.os.SystemClock;
import android.text.Layout;
import android.text.method.ScrollingMovementMethod;
import android.util.Log;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.View;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.util.ArrayDeque;

/** Where text that is larger than its view is scrolled to before it is drawn, with and without a cursor. Nothing here has focus. */
public class Scrolls extends Activity {
  private static final String LONG = "one two three four five six seven eight nine ten eleven twelve", TALL = "1\n2\n3\n4\n5\n6\n7\n8\n9";
  private final Handler handler = new Handler();
  private final ArrayDeque<Runnable> steps = new ArrayDeque<>();
  private LinearLayout root;

  /** The scroll, across from the left edge of a line. */
  private void log(String what, TextView v, int line) {
    Layout l = v.getText().length() == 0 ? null : v.getLayout();
    String x = l == null ? v.getScrollX() > 1000 ? "far" : "near" : String.valueOf(v.getScrollX() - (int) Math.floor(l.getLineLeft(line)));
    Log.i("parts", what + " " + x + "," + v.getScrollY());
  }

  private <T extends TextView> T add(T v, int gravity, int height) {
    v.setGravity(gravity);
    v.setPadding(10, 6, 10, 6);
    v.setBackground(null);
    v.setTextSize(TypedValue.COMPLEX_UNIT_PX, 30);
    root.addView(v, new LinearLayout.LayoutParams(300, height));
    return v;
  }
  private EditText field(int gravity, int height, boolean wide) {
    EditText v = add(new EditText(this), gravity, height);
    v.setFocusable(false);
    if (wide) v.setHorizontallyScrolling(true);
    return v;
  }
  private TextView label(int gravity, int height, boolean wide) {
    TextView v = add(new TextView(this), gravity, height);
    if (wide) v.setHorizontallyScrolling(true);
    return v;
  }
  private void drag(View v, int dx, int dy) {
    long at = SystemClock.uptimeMillis();
    for (int i = 0; i <= 4; i++) {
      MotionEvent e = MotionEvent.obtain(at, at + 16 * i, i == 0 ? 0 : 2, 150 + dx * i / 4f, 40 + dy * i / 4f, 0);
      v.dispatchTouchEvent(e);
      e.recycle();
    }
    MotionEvent up = MotionEvent.obtain(at, at + 80, 1, 150 + dx, 40 + dy, 0);
    v.dispatchTouchEvent(up);
    up.recycle();
  }

  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    root = new LinearLayout(this);
    root.setOrientation(LinearLayout.VERTICAL);
    root.setFocusableInTouchMode(true);
    setContentView(root);
    int[] sides = {Gravity.LEFT, Gravity.CENTER_HORIZONTAL, Gravity.RIGHT};
    for (int side : sides) {
      EditText field = field(side, 60, true);
      TextView label = label(side, 60, true);
      field.setText("100");
      label.setText("100");
      steps.add(() -> { log("field " + side, field, 0); log("label " + side, label, 0); field.setText("5"); label.setText("5"); });
      steps.add(() -> { log("new field " + side, field, 0); log("new label " + side, label, 0); field.setText(LONG); label.setText(LONG); });
      steps.add(() -> { log("long field " + side, field, 0); log("long label " + side, label, 0); field.setSelection(LONG.length()); });
      steps.add(() -> { log("field end " + side, field, 0); field.setSelection(LONG.length() / 2); });
      steps.add(() -> { log("field middle " + side, field, 0); drag(field, 400, 0); });
      steps.add(() -> { log("dragged to start " + side, field, 0); drag(field, -4000, 0); });
      steps.add(() -> { log("dragged to end " + side, field, 0); field.setText(""); field.setHint("hint"); });
      steps.add(() -> { log("hint " + side, field, 0); root.removeView(field); root.removeView(label); });
    }
    EditText[] one = new EditText[1];
    TextView[] log = new TextView[3];
    steps.add(() -> {
      one[0] = field(Gravity.TOP, 100, false);
      one[0].setText(TALL);
      for (int i = 0; i < 3; i++) {
        log[i] = label(i == 0 ? Gravity.TOP : Gravity.BOTTOM, 100, false);
        if (i == 2) log[i].setMovementMethod(new ScrollingMovementMethod());
        log[i].setText(TALL);
      }
    });
    steps.add(() -> {
      log("tall field", one[0], 0);
      for (int i = 0; i < 3; i++) { log("tall label " + i, log[i], 0); log[i].append("\nmore"); }
      one[0].setSelection(TALL.length());
    });
    steps.add(() -> {
      log("tall field end", one[0], 0);
      for (int i = 0; i < 3; i++) log("appended label " + i, log[i], 0);
      one[0].setSelection(8);
    });
    steps.add(() -> {
      log("tall field middle", one[0], 0);
      one[0].setText("short");
      for (int i = 0; i < 3; i++) log[i].setText("short");
    });
    steps.add(() -> {
      log("short field", one[0], 0);
      for (int i = 0; i < 3; i++) log("short label " + i, log[i], 0);
      LinearLayout box = (LinearLayout) getLayoutInflater().inflate(getResources().getIdentifier("padded", "layout", getPackageName()), root, false);
      root.addView(box);
      for (int i = 0; i < box.getChildCount(); i++) {
        View v = box.getChildAt(i);
        LinearLayout.LayoutParams p = (LinearLayout.LayoutParams) v.getLayoutParams();
        Log.i("parts", "padding " + v.getPaddingLeft() + "," + v.getPaddingTop() + "," + v.getPaddingRight() + "," + v.getPaddingBottom()
            + " margins " + p.leftMargin + "," + p.rightMargin);
      }
    });
    handler.postDelayed(this::next, 300);
  }
  private void next() {
    if (steps.isEmpty()) { finish(); return; }
    steps.poll().run();
    handler.postDelayed(this::next, 200);
  }
}
