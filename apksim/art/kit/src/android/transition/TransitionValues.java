package android.transition;

import android.view.View;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.Map;

/** What a transition noted about a view at one end of a change. */
public class TransitionValues {
  public View view;
  public final Map<String, Object> values = new HashMap<>();
  final ArrayList<Transition> takers = new ArrayList<>();

  @Deprecated public TransitionValues() {}
  public TransitionValues(View view) { this.view = view; }

  @Override public boolean equals(Object o) { return o instanceof TransitionValues && view == ((TransitionValues) o).view && values.equals(((TransitionValues) o).values); }
  @Override public int hashCode() { return 31 * System.identityHashCode(view) + values.hashCode(); }
  @Override public String toString() { return "TransitionValues@" + Integer.toHexString(hashCode()) + ":\n    view = " + view + "\n    values:" + values + "\n"; }
}
