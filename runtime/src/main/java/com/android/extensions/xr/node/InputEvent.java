package com.android.extensions.xr.node;

/** A pointer in space: its ray, and what the ray met. */
public final class InputEvent {
  public static final int ACTION_DOWN = 0;
  public static final int ACTION_UP = 1;
  public static final int ACTION_MOVE = 2;
  public static final int ACTION_CANCEL = 3;
  public static final int ACTION_HOVER_MOVE = 4;
  public static final int ACTION_HOVER_ENTER = 5;
  public static final int ACTION_HOVER_EXIT = 6;
  public static final int DISPATCH_FLAG_NONE = 0;
  public static final int DISPATCH_FLAG_CAPTURED_POINTER = 1;
  public static final int DISPATCH_FLAG_2D = 2;
  public static final int POINTER_TYPE_DEFAULT = 0;
  public static final int POINTER_TYPE_LEFT = 1;
  public static final int POINTER_TYPE_RIGHT = 2;
  public static final int SOURCE_UNKNOWN = 0;
  public static final int SOURCE_HEAD = 1;
  public static final int SOURCE_CONTROLLER = 2;
  public static final int SOURCE_HANDS = 3;
  public static final int SOURCE_MOUSE = 4;
  public static final int SOURCE_GAZE_AND_GESTURE = 5;

  private final int action;
  private final long timestamp;
  private final Vec3 origin;
  private final Vec3 direction;
  private final HitInfo hit;
  private final int flags;

  public InputEvent(int action, long timestamp, Vec3 origin, Vec3 direction, HitInfo hit, int flags) {
    this.action = action;
    this.timestamp = timestamp;
    this.origin = origin;
    this.direction = direction;
    this.hit = hit;
    this.flags = flags;
  }

  /** A pinch of the right hand: what taps on a headset are. */
  public int getSource() {
    return SOURCE_HANDS;
  }

  public int getPointerType() {
    return POINTER_TYPE_RIGHT;
  }

  public long getTimestamp() {
    return timestamp;
  }

  public Vec3 getOrigin() {
    return origin;
  }

  public Vec3 getDirection() {
    return direction;
  }

  public HitInfo getHitInfo() {
    return hit;
  }

  public HitInfo getSecondaryHitInfo() {
    return null;
  }

  public int getDispatchFlags() {
    return flags;
  }

  public int getAction() {
    return action;
  }

  /** The node the ray met, and where on it. */
  public static final class HitInfo {
    private final int subspaceImpressNodeId;
    private final Node inputNode;
    private final Mat4f transform;
    private final Vec3 hitPosition;

    public HitInfo(int subspaceImpressNodeId, Node inputNode, Mat4f transform, Vec3 hitPosition) {
      this.subspaceImpressNodeId = subspaceImpressNodeId;
      this.inputNode = inputNode;
      this.transform = transform;
      this.hitPosition = hitPosition;
    }

    public int getSubspaceImpressNodeId() {
      return subspaceImpressNodeId;
    }

    public Node getInputNode() {
      return inputNode;
    }

    public Vec3 getHitPosition() {
      return hitPosition;
    }

    public Mat4f getTransform() {
      return transform;
    }
  }
}
