package dev.apksim.processes;

import android.app.Activity;
import android.os.Bundle;

/** Runs in :web and throws as it is made. */
public final class CrashActivity extends Activity {
  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    throw new IllegalStateException("as this activity does");
  }
}
