package dev.apksim;

/**
 * The Java side of NativeActivity's framework native methods (native/nativeactivity.c, issue 1144).
 *
 * <p>One native ANativeActivity and its callback table per activity: the entry point is called with the saved state
 * when the library loads, and the lifecycle methods call the callbacks the library set. The library itself is loaded
 * by {@link ElfLoader}; its module handle is the first argument to {@link #create}.
 */
final class NativeActivityBridge {
  private NativeActivityBridge() {}

  static native long create(long module, String funcName, Object activity, String internalDataPath,
      String externalDataPath, String obbPath, int sdkVersion, Object assetManager, byte[] savedState);

  /** The last create error, cleared as AOSP's getDlError does. */
  static native String takeError();

  static native void destroy(long handle);

  static native void onStart(long handle);

  static native void onResume(long handle);

  static native byte[] onSaveInstanceState(long handle);

  static native void onPause(long handle);

  static native void onStop(long handle);

  static native void onConfigurationChanged(long handle);

  static native void onLowMemory(long handle);

  static native void onWindowFocusChanged(long handle, boolean focused);

  static native void onContentRectChanged(long handle, int x, int y, int width, int height);
}
