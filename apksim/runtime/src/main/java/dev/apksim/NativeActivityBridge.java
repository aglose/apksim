package dev.apksim;

import static org.robolectric.util.reflector.Reflector.reflector;

import android.app.NativeActivity;
import android.os.Handler;
import android.os.Looper;
import android.view.Surface;
import org.robolectric.util.reflector.Accessor;
import org.robolectric.util.reflector.ForType;

/**
 * The Java side of NativeActivity's framework native methods and of libandroid's {@code ANativeActivity_*}
 * (native/nativeactivity.c, issue 1144).
 *
 * <p>One native ANativeActivity and its callback table per activity: the entry point is called with the saved state
 * when the library loads, and the lifecycle and surface methods call the callbacks the library set. The library itself
 * is loaded by {@link ElfLoader}; its module handle is the first argument to {@link #create}.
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

  static native void onSurfaceCreated(long handle, Surface surface);

  static native void onSurfaceChanged(long handle, Surface surface);

  static native void onSurfaceRedrawNeeded(long handle);

  static native void onSurfaceDestroyed(long handle);

  // nativeactivity.c's constants of the same names.
  private static final int FINISH = 0, SET_WINDOW_FORMAT = 1, SET_WINDOW_FLAGS = 2, SHOW_SOFT_INPUT = 3, HIDE_SOFT_INPUT = 4;

  /**
   * An {@code ANativeActivity_*} call, from any thread: done by a later message of the main thread's, in the order of the
   * calls, as on a device (the framework reads them from a pipe there), and not once the activity is destroyed.
   */
  static void request(Object of, int command, int a, int b) {
    NativeActivity activity = (NativeActivity) of;
    new Handler(Looper.getMainLooper()).post(() -> {
      NativeActivityReflector framework = reflector(NativeActivityReflector.class, activity);
      if (framework.getDestroyed()) return;
      switch (command) {
        case FINISH -> activity.finish();
        case SET_WINDOW_FORMAT -> framework.setWindowFormat(a);
        case SET_WINDOW_FLAGS -> framework.setWindowFlags(a, b);
        case SHOW_SOFT_INPUT -> framework.showIme(a);
        case HIDE_SOFT_INPUT -> framework.hideIme(a);
      }
    });
  }

  // Bind to the framework class even if the app's subclass has its own field named mDestroyed.
  @ForType(NativeActivity.class)
  interface NativeActivityReflector {
    @Accessor("mDestroyed")
    boolean getDestroyed();

    void setWindowFormat(int format);
    void setWindowFlags(int flags, int mask);
    void showIme(int mode);
    void hideIme(int mode);
  }
}
