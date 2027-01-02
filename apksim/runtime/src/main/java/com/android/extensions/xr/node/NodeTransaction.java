package com.android.extensions.xr.node;

import android.os.IBinder;
import android.view.SurfaceControl;
import android.view.SurfaceControlViewHost;
import com.android.extensions.xr.subspace.Subspace;
import dev.apksim.xr.XrScene;
import java.io.Closeable;
import java.util.ArrayList;
import java.util.List;

/** Changes to the scene, made together by {@link #apply}. */
public final class NodeTransaction implements Closeable {
  public static final int POINTER_ICON_TYPE_NONE = 0;
  public static final int POINTER_ICON_TYPE_DEFAULT = 1;
  public static final int POINTER_ICON_TYPE_CIRCLE = 2;

  private final List<Runnable> changes = new ArrayList<>();

  private NodeTransaction then(Runnable change) {
    changes.add(change);
    return this;
  }

  public NodeTransaction setName(Node node, String name) {
    return then(() -> node.state.name = name);
  }

  public NodeTransaction setParent(Node node, Node parent) {
    return then(() -> node.state.setParent(parent == null ? null : parent.state));
  }

  public NodeTransaction setPosition(Node node, float x, float y, float z) {
    return then(() -> node.state.position = new float[] {x, y, z});
  }

  public NodeTransaction setOrientation(Node node, float x, float y, float z, float w) {
    return then(() -> node.state.orientation = new float[] {x, y, z, w});
  }

  public NodeTransaction setScale(Node node, float sx, float sy, float sz) {
    return then(() -> node.state.scale = new float[] {sx, sy, sz});
  }

  public NodeTransaction setAlpha(Node node, float value) {
    return then(() -> node.state.alpha = value);
  }

  public NodeTransaction setVisibility(Node node, boolean isVisible) {
    return then(() -> node.state.visible = isVisible);
  }

  /** A surface that no view draws into, such as a video's: not shown. */
  public NodeTransaction setSurfaceControl(Node node, SurfaceControl surfaceControl) {
    return this;
  }

  public NodeTransaction setSurfacePackage(Node node, SurfaceControlViewHost.SurfacePackage surfacePackage) {
    Object content = XrScene.content(surfacePackage);  // now: the caller releases the package after the transaction
    return then(() -> node.state.content = content);
  }

  public NodeTransaction setWindowBounds(SurfaceControl surfaceControl, int widthPx, int heightPx) {
    return this;
  }

  /** The package's view has that size already: its host was laid out again before this. */
  public NodeTransaction setWindowBounds(SurfaceControlViewHost.SurfacePackage surfacePackage, int widthPx, int heightPx) {
    return this;
  }

  public NodeTransaction setPixelResolution(Node node, float pixelsPerMeter) {
    return then(() -> node.state.pixelsPerMetre = pixelsPerMeter);
  }

  public NodeTransaction setAnchorId(Node node, IBinder anchorId) {
    return then(() -> node.state.anchor = anchorId);
  }

  /** The 3D renderer's part of the scene: not drawn. */
  public NodeTransaction setSubspace(Node node, Subspace subspace) {
    return this;
  }

  public NodeTransaction setPassthroughState(Node node, float passthroughOpacity, int passthroughMode) {
    return then(() -> node.state.setPassthrough(passthroughOpacity, passthroughMode));
  }

  public NodeTransaction enableReform(Node node, ReformOptions options) {
    return then(() -> node.state.reform = options);
  }

  public NodeTransaction disableReform(Node node) {
    return then(() -> node.state.reform = null);
  }

  public NodeTransaction setCornerRadius(Node node, float cornerRadius) {
    return then(() -> node.state.cornerRadius = cornerRadius);
  }

  public NodeTransaction removeCornerRadius(Node node) {
    return setCornerRadius(node, 0);
  }

  public NodeTransaction setPointerIcon(Node node, int pointerIconType) {
    return this;
  }

  public NodeTransaction merge(NodeTransaction other) {
    changes.addAll(other.changes);
    other.changes.clear();
    return this;
  }

  public void apply() {
    List<Runnable> now = List.copyOf(changes);
    changes.clear();
    XrScene.edit(() -> now.forEach(Runnable::run));
  }

  @Override
  public void close() {
    changes.clear();
  }
}
