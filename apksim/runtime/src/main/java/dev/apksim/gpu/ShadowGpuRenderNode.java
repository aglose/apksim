package dev.apksim.gpu;

import static org.robolectric.util.reflector.Reflector.reflector;

import android.graphics.RenderEffect;
import android.graphics.RenderNode;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadows.ShadowNativeRenderNode;
import org.robolectric.util.reflector.Direct;
import org.robolectric.util.reflector.ForType;

/** View.setRenderEffect uses a framework node, outside the app's GpuRenderNode override. */
@Implements(value = RenderNode.class, callNativeMethodsByDefault = true)
public class ShadowGpuRenderNode extends ShadowNativeRenderNode {
  @RealObject private RenderNode node;

  @Implementation
  protected boolean setRenderEffect(RenderEffect effect) {
    boolean changed = reflector(DirectNode.class, node).setRenderEffect(effect);
    if (changed && effect != null && !(node instanceof GpuRenderNode)) GpuFallbacks.Reason.layerPlainNode.hit();
    return changed;
  }

  @ForType(RenderNode.class)
  interface DirectNode {
    @Direct boolean setRenderEffect(RenderEffect effect);
  }
}
