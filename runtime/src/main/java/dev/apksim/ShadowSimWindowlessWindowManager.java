package dev.apksim;

import static org.robolectric.util.reflector.Reflector.reflector;

import android.view.IWindow;
import android.view.InputChannel;
import android.view.WindowManager;
import android.view.WindowRelayoutResult;
import android.view.WindowlessWindowManager;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.util.reflector.Direct;
import org.robolectric.util.reflector.ForType;

/**
 * The window manager inside a SurfaceControlViewHost, which holds a view in a window of its own for another surface to
 * show. It asks the real one for an input channel, and Robolectric's window session has none to give: the add then
 * failed and took the app with it. The window is added as one that takes no input channel, and gets no
 * touches: {@link Host} sends them to the windows of the window manager alone, and to a headset's panels (xr.XrScene).
 */
@Implements(value = WindowlessWindowManager.class, isInAndroidSdk = false)
public class ShadowSimWindowlessWindowManager {
  @RealObject private WindowlessWindowManager real;

  @Implementation
  protected int addToDisplay(IWindow window, WindowManager.LayoutParams attrs, int visibility, int display, int types,
      InputChannel channel, WindowRelayoutResult result) {
    int features = attrs.inputFeatures;
    attrs.inputFeatures |= WindowManager.LayoutParams.INPUT_FEATURE_NO_INPUT_CHANNEL;
    try {
      return reflector(Direct_.class, real).addToDisplay(window, attrs, visibility, display, types, channel, result);
    } finally {
      attrs.inputFeatures = features;
    }
  }

  @ForType(WindowlessWindowManager.class)
  interface Direct_ {
    @Direct
    int addToDisplay(IWindow window, WindowManager.LayoutParams attrs, int visibility, int display, int types,
        InputChannel channel, WindowRelayoutResult result);
  }
}
