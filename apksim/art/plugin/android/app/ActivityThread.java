package android.app;

public final class ActivityThread {
  private static final ActivityThread MAIN = new ActivityThread();
  private ActivityThread() {}
  public static ActivityThread currentActivityThread() { return MAIN; }
}
