package android.window;

/** Where a back gesture is. */
public final class BackEvent {
  public static final int EDGE_LEFT = 0, EDGE_NONE = 2, EDGE_RIGHT = 1;
  private final float x, y, progress;
  private final int edge;
  private final long time;
  public BackEvent(float touchX, float touchY, float progress, int swipeEdge) { this(touchX, touchY, progress, swipeEdge, 0); }
  public BackEvent(float touchX, float touchY, float progress, int swipeEdge, long frameTimeMillis) {
    x = touchX;
    y = touchY;
    this.progress = progress;
    edge = swipeEdge;
    time = frameTimeMillis;
  }
  public float getProgress() { return progress; }
  public float getTouchX() { return x; }
  public float getTouchY() { return y; }
  public int getSwipeEdge() { return edge; }
  public long getFrameTimeMillis() { return time; }
  @Override public boolean equals(Object o) {
    if (!(o instanceof BackEvent)) return false;
    BackEvent e = (BackEvent) o;
    return x == e.x && y == e.y && progress == e.progress && edge == e.edge && time == e.time;
  }
  @Override public String toString() {
    return "BackEvent{mTouchX=" + x + ", mTouchY=" + y + ", mProgress=" + progress + ", mSwipeEdge=" + edge + ", mFrameTimeMillis=" + time + "}";
  }
}
