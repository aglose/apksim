package com.android.extensions.xr.node;

/** Where a node is in the world, as {@link Node#subscribeToTransform} tells it. */
public final class NodeTransform {
  private final Mat4f transform;
  private final long timestamp;
  private final boolean renderable;
  private final boolean attached;

  public NodeTransform(Mat4f transform, long timestamp, boolean renderable, boolean attached) {
    this.transform = transform;
    this.timestamp = timestamp;
    this.renderable = renderable;
    this.attached = attached;
  }

  public Mat4f getTransform() {
    return transform;
  }

  public long getTimestamp() {
    return timestamp;
  }

  public boolean isRenderable() {
    return renderable;
  }

  public boolean isAttached() {
    return attached;
  }
}
