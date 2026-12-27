package dev.apksim.processes;

import android.app.Activity;

/** Runs in :web, finishes once it is in front and throws as it is destroyed. */
public final class LateCrashActivity extends Activity {
  @Override
  protected void onResume() {
    super.onResume();
    finish();
  }

  @Override
  protected void onDestroy() {
    super.onDestroy();
    throw new IllegalStateException("as this activity does at its end");
  }
}
