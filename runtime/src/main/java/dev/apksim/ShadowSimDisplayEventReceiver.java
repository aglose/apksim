package dev.apksim;

import android.os.MessageQueue;
import android.view.DisplayEventReceiver;
import java.lang.ref.WeakReference;
import org.robolectric.annotation.ClassName;
import org.robolectric.annotation.Filter;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowDisplayEventReceiver;

/**
 * Robolectric's simulated vsync, kept on Android 17: Robolectric's own shadow stops at 16 (maxSdk on the class, so none
 * of its methods are found through a subclass either, and each one used is declared here), since its Choreographer
 * runs without vsync on 17. apksim undoes that (scripts/relocate-libs.java, patchShadowChoreographer).
 */
@Implements(value = DisplayEventReceiver.class, isInAndroidSdk = false)
public class ShadowSimDisplayEventReceiver extends ShadowDisplayEventReceiver {
  /** Android 17's, with no vsync source. */
  @Implementation(minSdk = 37)
  protected static long nativeInit(WeakReference<DisplayEventReceiver> receiver, WeakReference<Object> vsyncEventData,
      MessageQueue queue, int eventRegistration, long layerHandle) {
    return nativeInit(receiver, vsyncEventData, queue, 0, eventRegistration, layerHandle);
  }

  @Implementation
  protected static void nativeScheduleVsync(long receiverPtr) {
    ShadowDisplayEventReceiver.nativeScheduleVsync(receiverPtr);
  }

  @Implementation
  protected static @ClassName("android.view.DisplayEventReceiver$VsyncEventData") Object nativeGetLatestVsyncEventData(
      long receiverPtr) {
    return ShadowDisplayEventReceiver.nativeGetLatestVsyncEventData(receiverPtr);
  }

  @Filter
  @Override
  protected void dispose() {
    super.dispose();
  }
}
