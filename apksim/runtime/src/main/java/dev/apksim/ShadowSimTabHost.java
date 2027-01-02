package dev.apksim;

import android.widget.TabHost;
import android.widget.TabWidget;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowLinearLayout;
import org.robolectric.shadows.ShadowViewGroup;

/**
 * The deprecated tab widgets run their own code. Robolectric's shadows of TabHost, its TabSpec and TabWidget only keep a list of
 * what was added, so a TabActivity (or an AndroidX FragmentTabHost) came up with no tabs and never showed one's
 * content. These answer nothing: each is there to take the place of Robolectric's.
 */
@SuppressWarnings("deprecation")
@Implements(TabHost.class)
public class ShadowSimTabHost extends ShadowViewGroup {
  @Implements(TabHost.TabSpec.class)
  public static class Spec {}

  @Implements(TabWidget.class)
  public static class Widget extends ShadowLinearLayout {}
}
