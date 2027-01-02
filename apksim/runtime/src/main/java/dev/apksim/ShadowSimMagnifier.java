package dev.apksim;

import android.widget.Magnifier;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;

/**
 * The magnifier draws in its own SurfaceControl layer. Without SurfaceFlinger, BLASTBufferQueue
 * returns a null Surface and even the failed pixel copy's dismiss crashes destroying it. Leave
 * the lens hidden. The two-coordinate show delegates here, so the framework can still handle
 * sizing, zoom, update and dismiss with no popup, and the view handles selection as usual.
 */
@Implements(Magnifier.class)
public class ShadowSimMagnifier {
  @Implementation
  protected void show(float sourceX, float sourceY, float windowX, float windowY) {}
}
