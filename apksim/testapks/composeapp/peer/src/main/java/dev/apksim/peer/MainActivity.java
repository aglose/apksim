package dev.apksim.peer;

import android.app.Activity;
import android.content.Intent;
import android.os.Bundle;
import android.widget.TextView;

/**
 * The peer's own screen, when it is opened from the home screen. "Pick a sample" starts ACTION_PICK for a type that only the
 * test app's picker (SamplePickerActivity) has, which this app's PackageManager does not show.
 */
public class MainActivity extends Activity {
  private TextView sees;
  private TextView sample;

  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    Screen s = new Screen(this, "Peer");
    s.line("A second app. Another app can ask it a question (dev.apksim.peer.ANSWER) and get its answer back.");
    sees = s.line("");
    sample = s.line("sample: none yet");
    s.button("Pick a sample", false,
        v -> startActivityForResult(new Intent(Intent.ACTION_PICK).setType("image/vnd.apksim.sample"), 1));
  }

  @Override
  protected void onActivityResult(int request, int result, Intent data) {
    sample.setText("sample: " + (result == RESULT_OK && data != null ? data.getData() : "cancelled"));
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
