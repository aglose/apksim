package dev.apksim.processes;

import android.app.Activity;
import android.os.Bundle;
import android.util.Log;
import android.window.BackEvent;
import android.window.OnBackAnimationCallback;
import android.window.OnBackInvokedDispatcher;

/** Runs in :web and takes one back gesture with its progress, then leaves Back alone. */
public final class BackActivity extends Activity {
  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    getOnBackInvokedDispatcher().registerOnBackInvokedCallback(OnBackInvokedDispatcher.PRIORITY_DEFAULT, new OnBackAnimationCallback() {
      @Override public void onBackStarted(BackEvent e) { log("starts at " + (int) e.getTouchX()); }
      @Override public void onBackProgressed(BackEvent e) { log("is at " + e.getProgress()); }
      @Override public void onBackCancelled() { log("is cancelled"); }
      @Override
      public void onBackInvoked() {
        log("is done");
        getOnBackInvokedDispatcher().unregisterOnBackInvokedCallback(this);
      }
    });
  }

  @Override
  protected void onDestroy() {
    super.onDestroy();
    log("ends it");
  }

  private static void log(String what) {
    Log.i("Processes", "WEB BackActivity " + what);
  }
}
