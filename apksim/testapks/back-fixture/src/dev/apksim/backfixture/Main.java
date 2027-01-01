package dev.apksim.backfixture;

import android.app.Activity;
import android.content.Context;
import android.os.Bundle;
import android.os.Handler;
import android.util.AttributeSet;
import android.util.Log;
import android.view.KeyEvent;
import android.view.ViewGroup;
import android.widget.ArrayAdapter;
import android.widget.AutoCompleteTextView;
import android.widget.LinearLayout;

/**
 * An AutoCompleteTextView with its dropdown open. The first Back closes the dropdown in the field's onKeyPreIme and
 * leaves the activity; a Back after that leaves the activity. Logs what each step saw (scripts/back-fixture-check.sh).
 */
public class Main extends Activity {
  static final String TAG = "backfixture";

  /** Logs the pre-IME Back it gets, and whether its dropdown is open before and after its own handling. */
  public static class Field extends AutoCompleteTextView {
    public Field(Context c, AttributeSet a) { super(c, a); }

    @Override
    public boolean onKeyPreIme(int keyCode, KeyEvent event) {
      if (keyCode == KeyEvent.KEYCODE_BACK && event.getAction() == KeyEvent.ACTION_UP) {
        Log.i(TAG, "pre-IME back: dropdown open=" + isPopupShowing());
        boolean used = super.onKeyPreIme(keyCode, event);
        Log.i(TAG, "pre-IME back used=" + used + " dropdown open after=" + isPopupShowing());
        return used;
      }
      return super.onKeyPreIme(keyCode, event);
    }
  }

  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    LinearLayout root = new LinearLayout(this);
    root.setOrientation(LinearLayout.VERTICAL);
    Field field = new Field(this, null);
    android.widget.Button open = new android.widget.Button(this);
    open.setText("Open second");
    open.setOnClickListener(v -> startActivity(new android.content.Intent(this, Second.class)));
    root.addView(open);
    field.setId(1);
    field.setHint("place");
    field.setThreshold(0);
    field.setAdapter(new ArrayAdapter<>(this, android.R.layout.simple_list_item_1,
        new String[] {"Lisbon", "Lagos", "Lima"}));
    root.addView(field, new ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
    setContentView(root);
    field.requestFocus();
    new Handler().postDelayed(() -> {
      field.showDropDown();
      Log.i(TAG, "ready dropdown open=" + field.isPopupShowing());
    }, 300);
  }

  @Override
  public void onBackPressed() {
    Log.i(TAG, "activity onBackPressed");
    super.onBackPressed();
  }

  @Override
  protected void onDestroy() {
    Log.i(TAG, "activity destroyed");
    super.onDestroy();
  }
}
