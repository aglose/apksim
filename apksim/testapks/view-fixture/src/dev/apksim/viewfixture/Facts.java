package dev.apksim.viewfixture;

import android.util.Log;
import android.view.View;
import android.view.ViewGroup;

/** One line of the log per fact. */
final class Facts {
  interface Ask { Object get() throws Throwable; }
  static void say(String name, Ask ask) {
    String text;
    try { text = String.valueOf(ask.get()); }
    catch (Throwable e) { text = "threw " + e.getClass().getName(); Log.w("viewfixture-error", name + " " + e); }
    Log.i("viewfixture", name + "=" + text.replace("\n", "\\n"));
  }
  static String box(View v) { return v.getLeft() + "," + v.getTop() + "," + v.getRight() + "," + v.getBottom(); }
  /** The bounds of every view with an id, and of those without one by class. */
  static String tree(View v) {
    StringBuilder out = new StringBuilder();
    tree(v, out);
    return out.toString();
  }
  private static void tree(View v, StringBuilder out) {
    String id = v.getId() == View.NO_ID ? v.getClass().getSimpleName() : v.getResources().getResourceEntryName(v.getId());
    out.append(id).append('[').append(box(v)).append(']');
    if (v instanceof ViewGroup) {
      ViewGroup g = (ViewGroup) v;
      if (g.getChildCount() > 0) {
        out.append('{');
        for (int i = 0; i < g.getChildCount(); i++) { if (i > 0) out.append(' '); tree(g.getChildAt(i), out); }
        out.append('}');
      }
    }
  }
}
