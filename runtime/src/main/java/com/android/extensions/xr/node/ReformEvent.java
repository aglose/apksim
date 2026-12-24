package com.android.extensions.xr.node;

/** One step of the user moving or resizing a node by the system's handles. */
public final class ReformEvent {
  public static final int REFORM_TYPE_UNKNOWN = 0;
  public static final int REFORM_TYPE_MOVE = 1;
  public static final int REFORM_TYPE_RESIZE = 2;
  public static final int REFORM_STATE_UNKNOWN = 0;
  public static final int REFORM_STATE_START = 1;
  public static final int REFORM_STATE_ONGOING = 2;
  public static final int REFORM_STATE_END = 3;

  private final int type;
  private final int state;
  private final int id;
  private final Vec3 initialRayOrigin;
  private final Vec3 initialRayDirection;
  private final Vec3 currentRayOrigin;
  private final Vec3 currentRayDirection;
  private final Vec3 proposedPosition;
  private final Quatf proposedOrientation;
  private final Vec3 proposedScale;
  private final Vec3 proposedSize;

  public ReformEvent(int type, int state, int id, Vec3 initialRayOrigin, Vec3 initialRayDirection, Vec3 currentRayOrigin, Vec3 currentRayDirection,
      Vec3 proposedPosition, Quatf proposedOrientation, Vec3 proposedScale, Vec3 proposedSize) {
    this.type = type;
    this.state = state;
    this.id = id;
    this.initialRayOrigin = initialRayOrigin;
    this.initialRayDirection = initialRayDirection;
    this.currentRayOrigin = currentRayOrigin;
    this.currentRayDirection = currentRayDirection;
    this.proposedPosition = proposedPosition;
    this.proposedOrientation = proposedOrientation;
    this.proposedScale = proposedScale;
    this.proposedSize = proposedSize;
  }

  public int getType() {
    return type;
  }

  public int getState() {
    return state;
  }

  public int getId() {
    return id;
  }

  public Vec3 getInitialRayOrigin() {
    return initialRayOrigin;
  }

  public Vec3 getInitialRayDirection() {
    return initialRayDirection;
  }

  public Vec3 getCurrentRayOrigin() {
    return currentRayOrigin;
  }

  public Vec3 getCurrentRayDirection() {
    return currentRayDirection;
  }

  public Vec3 getProposedPosition() {
    return proposedPosition;
  }

  public Quatf getProposedOrientation() {
    return proposedOrientation;
  }

  public Vec3 getProposedScale() {
    return proposedScale;
  }

  public Vec3 getProposedSize() {
    return proposedSize;
  }
}
