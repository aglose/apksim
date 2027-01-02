package dalvik.system;

/** Mocking libraries ask by it to see hidden members, which nothing hides here. */
public final class VMDebug {
  private VMDebug() {}
  public static void allowHiddenApiReflectionFrom(Class<?> type) {}
}
