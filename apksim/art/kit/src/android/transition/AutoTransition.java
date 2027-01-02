package android.transition;

import android.content.Context;
import android.util.AttributeSet;

/** What goes fades, what stays moves, then what is new fades in. */
public class AutoTransition extends TransitionSet {
  public AutoTransition() { fill(); }
  public AutoTransition(Context context, AttributeSet attrs) { super(context, attrs); fill(); }
  private void fill() { setOrdering(ORDERING_SEQUENTIAL); addTransition(new Fade(Fade.OUT)).addTransition(new ChangeBounds()).addTransition(new Fade(Fade.IN)); }
}
