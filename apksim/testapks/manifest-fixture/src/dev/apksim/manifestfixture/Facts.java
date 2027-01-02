package dev.apksim.manifestfixture;

import android.util.Log;
import java.util.Map;
import java.util.TreeMap;

/** What was made in this process, and how: one log line a fact, which scripts/manifest-fixture-check.sh reads. */
final class Facts {
  private static final Map<String, Integer> MADE = new TreeMap<>();

  private Facts() {}

  static void say(String key, Object value) {
    Log.i("manifestfixture", key + "=" + value);
  }

  /** A component's constructor, or the factory's method for its kind ("factory.activity"). */
  static synchronized void made(String what) {
    MADE.merge(what, 1, Integer::sum);
  }

  static synchronized int count(String what) {
    return MADE.getOrDefault(what, 0);
  }
}
