package dev.apksim.peer;

import android.app.Activity;
import android.os.Bundle;

/** Not exported: no other app may start it. */
public class SecretActivity extends Activity {
  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    new Screen(this, "Secret").line("Another app should never get here.");
  }
}
