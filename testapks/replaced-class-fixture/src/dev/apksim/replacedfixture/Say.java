package dev.apksim.replacedfixture;

import android.util.Log;

/** One log line a fact, which scripts/replaced-class-check.sh reads. */
final class Say {
  private Say() {}

  static void line(String s) {
    Log.i("replacedfixture", s);
  }
}
