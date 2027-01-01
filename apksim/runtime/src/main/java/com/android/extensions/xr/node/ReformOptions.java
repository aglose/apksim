package com.android.extensions.xr.node;

import com.android.extensions.xr.function.Consumer;
import java.util.concurrent.Executor;

/** How the user may move or resize a node by the system's handles. */
public final class ReformOptions {
  public static final int ALLOW_MOVE = 1;
  public static final int ALLOW_RESIZE = 2;
  public static final int FLAG_SCALE_WITH_DISTANCE = 1;
  public static final int FLAG_ALLOW_SYSTEM_MOVEMENT = 2;
  public static final int FLAG_POSE_RELATIVE_TO_PARENT = 4;
  public static final int SCALE_WITH_DISTANCE_MODE_DMM = 2;
  public static final int SCALE_WITH_DISTANCE_MODE_DEFAULT = 3;

  private int enabledReform;
  private int flags;
  private Vec3 currentSize = new Vec3(0, 0, 0);
  private Vec3 minimumSize = new Vec3(0, 0, 0);
  private Vec3 maximumSize = new Vec3(Float.POSITIVE_INFINITY, Float.POSITIVE_INFINITY, Float.POSITIVE_INFINITY);
  private float fixedAspectRatio;
  private boolean forceShowResizeOverlay;
  private int scaleWithDistanceMode = SCALE_WITH_DISTANCE_MODE_DEFAULT;
  private Consumer<ReformEvent> eventCallback;
  private Executor eventExecutor;

  public ReformOptions(Executor executor, Consumer<ReformEvent> callback) {
    eventExecutor = executor;
    eventCallback = callback;
  }

  public int getEnabledReform() {
    return enabledReform;
  }

  public ReformOptions setEnabledReform(int enabledReform) {
    this.enabledReform = enabledReform;
    return this;
  }

  public int getFlags() {
    return flags;
  }

  public ReformOptions setFlags(int flags) {
    this.flags = flags;
    return this;
  }

  public Vec3 getCurrentSize() {
    return currentSize;
  }

  public ReformOptions setCurrentSize(Vec3 currentSize) {
    this.currentSize = currentSize;
    return this;
  }

  public Vec3 getMinimumSize() {
    return minimumSize;
  }

  public ReformOptions setMinimumSize(Vec3 minimumSize) {
    this.minimumSize = minimumSize;
    return this;
  }

  public Vec3 getMaximumSize() {
    return maximumSize;
  }

  public ReformOptions setMaximumSize(Vec3 maximumSize) {
    this.maximumSize = maximumSize;
    return this;
  }

  public float getFixedAspectRatio() {
    return fixedAspectRatio;
  }

  public ReformOptions setFixedAspectRatio(float fixedAspectRatio) {
    this.fixedAspectRatio = fixedAspectRatio;
    return this;
  }

  public boolean getForceShowResizeOverlay() {
    return forceShowResizeOverlay;
  }

  public ReformOptions setForceShowResizeOverlay(boolean forceShowResizeOverlay) {
    this.forceShowResizeOverlay = forceShowResizeOverlay;
    return this;
  }

  public int getScaleWithDistanceMode() {
    return scaleWithDistanceMode;
  }

  public ReformOptions setScaleWithDistanceMode(int scaleWithDistanceMode) {
    this.scaleWithDistanceMode = scaleWithDistanceMode;
    return this;
  }

  public Consumer<ReformEvent> getEventCallback() {
    return eventCallback;
  }

  public ReformOptions setEventCallback(Consumer<ReformEvent> eventCallback) {
    this.eventCallback = eventCallback;
    return this;
  }

  public Executor getEventExecutor() {
    return eventExecutor;
  }

  public ReformOptions setEventExecutor(Executor eventExecutor) {
    this.eventExecutor = eventExecutor;
    return this;
  }
}
