package com.android.extensions.xr.space;

import android.util.Size;
import com.android.extensions.xr.environment.EnvironmentVisibilityState;
import com.android.extensions.xr.environment.PassthroughVisibilityState;
import com.android.extensions.xr.node.Mat4f;
import com.android.extensions.xr.node.Node;
import java.util.Objects;

/** The space an activity has, at one moment. */
public final class SpatialState {
  private static final Mat4f IDENTITY = new Mat4f(new float[] {1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1});

  private final Bounds bounds;
  private final SpatialCapabilities capabilities;
  private final EnvironmentVisibilityState environment;
  private final PassthroughVisibilityState passthrough;
  private final Node scene;
  private final Node windowLeash;
  private final Node environmentNode;
  private final Size mainWindow;
  private final float preferredAspectRatio;

  public SpatialState(Bounds bounds, SpatialCapabilities capabilities, EnvironmentVisibilityState environment,
      PassthroughVisibilityState passthrough, Node scene, Node windowLeash, Node environmentNode, Size mainWindow,
      float preferredAspectRatio) {
    this.bounds = bounds;
    this.capabilities = capabilities;
    this.environment = environment;
    this.passthrough = passthrough;
    this.scene = scene;
    this.windowLeash = windowLeash;
    this.environmentNode = environmentNode;
    this.mainWindow = mainWindow;
    this.preferredAspectRatio = preferredAspectRatio;
  }

  public Bounds getBounds() {
    return bounds;
  }

  public SpatialCapabilities getSpatialCapabilities() {
    return capabilities;
  }

  public EnvironmentVisibilityState getEnvironmentVisibility() {
    return environment;
  }

  public PassthroughVisibilityState getPassthroughVisibility() {
    return passthrough;
  }

  public boolean isActiveSceneNode(Node node) {
    return scene == node;
  }

  public boolean isActiveWindowLeashNode(Node node) {
    return windowLeash == node;
  }

  public boolean isActiveEnvironmentNode(Node node) {
    return environmentNode == node;
  }

  public boolean isEnvironmentInherited() {
    return false;
  }

  public Size getMainWindowSize() {
    return mainWindow;
  }

  public float getPreferredAspectRatio() {
    return preferredAspectRatio;
  }

  /** The scene's origin is the world's: nobody moves the whole scene here. */
  public Mat4f getSceneParentTransform() {
    return IDENTITY;
  }

  @Override
  public boolean equals(Object other) {
    return other instanceof SpatialState o && bounds.equals(o.bounds) && capabilities.equals(o.capabilities)
        && environment.equals(o.environment) && passthrough.equals(o.passthrough) && scene == o.scene
        && windowLeash == o.windowLeash && environmentNode == o.environmentNode && mainWindow.equals(o.mainWindow)
        && preferredAspectRatio == o.preferredAspectRatio;
  }

  @Override
  public int hashCode() {
    return Objects.hash(bounds, capabilities, environment, passthrough, mainWindow, preferredAspectRatio);
  }
}
