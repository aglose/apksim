package dev.apksim.backfixture;

import android.app.Activity;
import android.util.Log;

/** Opted in to platform back by its own attribute, with an onBackPressed override (which that opt-in does not call). */
public class Second extends Activity {
  @Override
  public void onBackPressed() {
    Log.i(Main.TAG, "second onBackPressed");
    super.onBackPressed();
  }

  @Override
  protected void onDestroy() {
    Log.i(Main.TAG, "second destroyed");
    super.onDestroy();
  }
}
