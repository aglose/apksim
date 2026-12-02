package dev.apksim.peer;

import android.app.Activity;
import android.os.Bundle;
import android.widget.TextView;

/** The peer's own screen, when it is opened from the home screen. */
public class MainActivity extends Activity {
  private TextView sees;

  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    Screen s = new Screen(this, "Peer");
    s.line("A second app. Another app can ask it a question (dev.apksim.peer.ANSWER) and get its answer back.");
    sees = s.line("");
  }

  @Override
  protected void onResume() {
    super.onResume();
    // No <queries> here: the test app should stay invisible to this app. Read on each resume: the system tells an
    // instance about the other apps after it starts.
    boolean seesTestApp;
    try {
      getPackageManager().getPackageInfo("dev.apksim.composeapp", 0);
      seesTestApp = true;
    } catch (Exception e) {
      seesTestApp = false;
    }
    sees.setText("sees the test app: " + (seesTestApp ? "yes" : "no"));
  }
}
