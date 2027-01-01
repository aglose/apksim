package dev.apksim.issues;

import android.app.Activity;
import android.os.Bundle;
import android.widget.LinearLayout;
import android.widget.TextView;

/** #1519. Small positive view tags from the report, outside resource package ranges. */
public class Ids extends Activity {
  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    LinearLayout root = new LinearLayout(this);
    root.setOrientation(LinearLayout.VERTICAL);
    for (int id : new int[]{1, 0x9e, 0x5b4}) {
      TextView label = new TextView(this);
      label.setId(id);
      label.setText("tag " + id);
      root.addView(label);
    }
    setContentView(root);
  }
}
