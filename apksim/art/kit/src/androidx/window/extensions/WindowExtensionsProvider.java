package androidx.window.extensions;

/**
 * Stand-in for the system library {@code androidx.window.extensions}: Jetpack WindowManager looks this class up by name
 * and asks it for the window's display features (folds, for WindowInfoTracker).
 */
public class WindowExtensionsProvider {
  private WindowExtensionsProvider() {}

  public static WindowExtensions getWindowExtensions() {
    return ArtFoldExtensions.INSTANCE;
  }
}
