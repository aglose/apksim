package android.app;

/**
 * Hidden framework entry point that libraries query by reflection for the current process name
 * and Application instance.
 */
public final class ActivityThread {
  private static final ActivityThread CURRENT = new ActivityThread();

  private ActivityThread() {}

  public static ActivityThread currentActivityThread() { return CURRENT; }
  public static String currentProcessName() { return Application.getProcessName(); }
  public static String currentPackageName() { return packageName(); }
  public static Application currentApplication() { return application(); }

  public String getProcessName() { return Application.getProcessName(); }
  public Application getApplication() { return application(); }

  private static native String packageName();
  private static native Application application();
}
