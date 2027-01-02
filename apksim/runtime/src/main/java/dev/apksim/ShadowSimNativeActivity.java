package dev.apksim;

import android.app.NativeActivity;
import android.content.res.AssetManager;
import android.os.MessageQueue;
import android.view.Surface;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;

/**
 * NativeActivity's framework native methods through the existing ELF loader and a native ANativeActivity bridge
 * (native/nativeactivity.c): load the APK's library, call its entry point and dispatch the lifecycle and window
 * callbacks. The Java lifecycle code still runs, so manifest metadata, saved state and view setup are the framework's, and
 * so are the surface callbacks: ViewRootImpl makes them for the window NativeActivity takes
 * ({@link dev.apksim.video.TakenSurface}).
 *
 * <p>The input queue and Vulkan are separate projects (issue 1144).
 */
@Implements(NativeActivity.class)
public class ShadowSimNativeActivity extends TestActivities.ShadowSimActivity {
  @RealObject private NativeActivity realActivity;
  private String dlError;

  @Implementation
  protected long loadNativeCode(String path, String funcName, MessageQueue queue, String internalDataPath,
      String obbDir, String externalDataPath, int sdkVersion, AssetManager assets, byte[] savedState,
      ClassLoader classLoader, String ldLibraryPath) {
    dlError = null;
    long module;
    try {
      module = ElfLoader.loadFile(path, null);  // the app's own library: space 0
    } catch (UnsatisfiedLinkError e) {
      dlError = e.getMessage() != null ? e.getMessage() : e.toString();
      return 0;
    }
    long handle = NativeActivityBridge.create(module, funcName, realActivity, internalDataPath, externalDataPath,
        obbDir, sdkVersion, assets, savedState);
    if (handle == 0) {
      dlError = NativeActivityBridge.takeError();
    } else {
      KnownGaps.note("native-activity-input",
          "NativeActivity has no AInputQueue yet: its input-queue callbacks are not dispatched, so touches and keys do "
              + "not reach the library");
    }
    return handle;
  }

  @Implementation
  protected String getDlError() {
    String error = dlError != null ? dlError : NativeActivityBridge.takeError();
    dlError = null;
    return error;
  }

  @Implementation
  protected void unloadNativeCode(long handle) {
    if (handle != 0) NativeActivityBridge.destroy(handle);
  }

  @Implementation
  protected void onStartNative(long handle) {
    NativeActivityBridge.onStart(handle);
  }

  @Implementation
  protected void onResumeNative(long handle) {
    NativeActivityBridge.onResume(handle);
  }

  @Implementation
  protected byte[] onSaveInstanceStateNative(long handle) {
    return NativeActivityBridge.onSaveInstanceState(handle);
  }

  @Implementation
  protected void onPauseNative(long handle) {
    NativeActivityBridge.onPause(handle);
  }

  @Implementation
  protected void onStopNative(long handle) {
    NativeActivityBridge.onStop(handle);
  }

  @Implementation
  protected void onConfigurationChangedNative(long handle) {
    NativeActivityBridge.onConfigurationChanged(handle);
  }

  @Implementation
  protected void onLowMemoryNative(long handle) {
    NativeActivityBridge.onLowMemory(handle);
  }

  @Implementation
  protected void onWindowFocusChangedNative(long handle, boolean focused) {
    NativeActivityBridge.onWindowFocusChanged(handle, focused);
  }

  @Implementation
  protected void onContentRectChangedNative(long handle, int x, int y, int width, int height) {
    NativeActivityBridge.onContentRectChanged(handle, x, y, width, height);
  }

  @Implementation
  protected void onSurfaceCreatedNative(long handle, Surface surface) {
    NativeActivityBridge.onSurfaceCreated(handle, surface);
  }

  @Implementation
  protected void onSurfaceChangedNative(long handle, Surface surface, int format, int width, int height) {
    NativeActivityBridge.onSurfaceChanged(handle, surface);
  }

  @Implementation
  protected void onSurfaceRedrawNeededNative(long handle, Surface surface) {
    NativeActivityBridge.onSurfaceRedrawNeeded(handle);
  }

  @Implementation
  protected void onSurfaceDestroyedNative(long handle) {
    NativeActivityBridge.onSurfaceDestroyed(handle);
  }

  // No AInputQueue exists yet: the input-queue callbacks have nothing to hand to the library.
  @Implementation
  protected void onInputQueueCreatedNative(long handle, long queue) {}

  @Implementation
  protected void onInputQueueDestroyedNative(long handle, long queue) {}
}
