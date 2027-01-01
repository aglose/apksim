package dev.apksim.replacedfixture;

import android.app.ActivityGroup;
import android.os.Bundle;
import android.widget.TextView;

/** The deprecated ActivityGroup by itself: made, shown and finished, with no activity inside. */
@SuppressWarnings("deprecation")
public class GroupActivity extends ActivityGroup {
  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    TextView text = new TextView(this);
    text.setText("group");
    setContentView(text);
    Say.line("ActivityGroup made, its activity manager " + (getLocalActivityManager() != null) + ", inside it " + getCurrentActivity());
    text.postDelayed(this::finishAndRemoveTask, 300);
  }
}
