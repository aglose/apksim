package android.preference;

import android.content.Context;
import android.util.AttributeSet;
import android.widget.FrameLayout;

/** What the platform's preference layouts put a fragment into. */
public class PreferenceFrameLayout extends FrameLayout {
  public PreferenceFrameLayout(Context context) { super(context); }
  public PreferenceFrameLayout(Context context, AttributeSet attrs) { super(context, attrs); }
}
