package dev.apksim.platformfixture;

import android.util.Log;
import java.lang.reflect.Array;
import java.util.concurrent.Callable;

/** One line per fact, "I/platformfixture: name=value", for scripts/art-check.py to compare with expected.txt. */
final class Facts {
  private Facts() {}

  static void fact(String name, Callable<Object> value) {
    String text;
    try {
      text = text(value.call());
    } catch (Throwable e) {
      text = e.getClass().getSimpleName() + (e.getMessage() == null ? "" : ": " + e.getMessage());
    }
    Log.i("platformfixture", name + "=" + text.replace("\n", "\\n").replace("\r", "\\r"));
  }

  static String text(Object value) {
    if (value == null || !value.getClass().isArray()) return String.valueOf(value);
    StringBuilder out = new StringBuilder("[");
    for (int i = 0; i < Array.getLength(value); i++) out.append(i == 0 ? "" : ", ").append(text(Array.get(value, i)));
    return out.append(']').toString();
  }
}
