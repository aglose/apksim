package dev.apksim.replacedfixture;

import android.app.Activity;
import android.os.Bundle;
import android.widget.TextView;

public class Child extends Activity {
  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    TextView text = new TextView(this);
    text.setText("child");
    setContentView(text);
    Say.line("child made, inside another " + isChild());
  }

  @Override
  protected void onResume() {
    super.onResume();
    Say.line("child resumed");
  }
}
