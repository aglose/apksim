package org.robolectric.shadows;

import android.hardware.OverlayProperties;
import android.hardware.display.DisplayManagerGlobal;
import android.hardware.display.HdrConversionMode;
import android.view.Display;
import android.view.DisplayInfo;
import android.view.Surface;
import dev.apksim.Features;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;

/**
 * The default display's DisplayInfo as a device's: Robolectric fills a bare one, with no HDR capabilities (an app
 * reading display.hdrCapabilities.supportedHdrTypes threw), mode id 0 (which means "no preference" in
 * preferredDisplayModeId, so an app could not ask for the mode), no flags, an unknown type and no timing.
 *
 * <p>In this package because Robolectric's addDisplay and changeDisplay are package-private. They see every
 * DisplayInfo on its way in, so it is completed there, once, with no change of its own for DisplayListeners to hear of,
 * and at Robolectric's setup (a standby's: nothing at launch). Only what is missing is filled in: what a test sets
 * through ShadowDisplay or ShadowDisplayManager stays.
 */
@Implements(value = DisplayManagerGlobal.class, isInAndroidSdk = false)
public class ShadowSimDisplayManagerGlobal extends ShadowDisplayManagerGlobal {
  /** The screen's luminance in nits, as the emulator's SDR screen says. */
  private static final float LUMINANCE = 500f;
  private static final int AS_GIVEN = -1, KEEP = -2;
  /** The rotation the default display's next change is to have. */
  private static int next = AS_GIVEN;

  /**
   * RuntimeEnvironment.setQualifiers for a display that is turned by {@code rotation} (Surface.ROTATION_*). Robolectric
   * makes each one that is not taller than wide ROTATION_90, but a tablet's, a TV's or a watch's upright one is
   * ROTATION_0 (issue 1847), and it knows no half turn. Put right afterwards, the wrong one was heard by DisplayListeners.
   */
  public static void setQualifiers(String qualifiers, int rotation) {
    change(rotation, () -> RuntimeEnvironment.setQualifiers(qualifiers));
  }

  /**
   * RuntimeEnvironment.setQualifiers for "+night" or a locale, which the display has no part in. Robolectric makes it again
   * from the overlay alone: a tablet's came out portrait.
   */
  public static void overlay(String qualifiers) {
    setQualifiers(qualifiers, KEEP);
  }

  /** {@code change} is Robolectric's own code that sets such qualifiers (the grammatical gender): the display stays. */
  public static void keepingDisplay(Runnable change) {
    change(KEEP, change);
  }

  private static void change(int rotation, Runnable change) {
    next = rotation;
    try {
      change.run();
    } finally {
      next = AS_GIVEN;  // when it refused the qualifiers
    }
  }

  @Override
  int addDisplay(DisplayInfo info) {
    if (getNextDisplayId() == Display.DEFAULT_DISPLAY) {
      // Once: changeDisplay keeps both, so flags a test sets (or takes away) stay.
      if (info.type == Display.TYPE_UNKNOWN) info.type = Display.TYPE_INTERNAL;
      info.flags |= Display.FLAG_SECURE | Display.FLAG_SUPPORTS_PROTECTED_BUFFERS | Display.FLAG_TRUSTED;
      info.rotation = Surface.ROTATION_0;  // as in setQualifiers: Application.onCreate reads it
    }
    complete(info);
    return super.addDisplay(info);
  }

  @Override
  void changeDisplay(int displayId, DisplayInfo info) {
    if (displayId == Display.DEFAULT_DISPLAY) {
      int to = next;
      next = AS_GIVEN;
      if (to == KEEP) return;
      if (to != AS_GIVEN && info != null) info.rotation = to;
    }
    if (info != null) complete(info);
    super.changeDisplay(displayId, info);
  }

  private static void complete(DisplayInfo info) {
    Display.Mode[] modes = info.supportedModes;
    if (modes != null && modes.length > 0) {
      Display.Mode m = modes[0];
      if (modes.length == 1 && info.modeId == 0 && m.getModeId() == 0) {
        // At the rate frames are drawn at, not Robolectric's 60 Hz: an engine or a list sizes its work by it.
        info.supportedModes = new Display.Mode[] {
            new Display.Mode(1, m.getPhysicalWidth(), m.getPhysicalHeight(), Features.displayHz())};
        info.modeId = info.defaultModeId = 1;
      } else if (!has(modes, info.modeId)) {
        info.modeId = info.defaultModeId = m.getModeId();  // a test's modes: the display is in one of them
      }
    }
    if (info.hdrCapabilities == null) {
      info.hdrCapabilities = new Display.HdrCapabilities(new int[0], LUMINANCE, LUMINANCE, 0f);
    }
    if (info.appVsyncOffsetNanos == 0) info.appVsyncOffsetNanos = 1_000_000;
    if (info.presentationDeadlineNanos == 0) info.presentationDeadlineNanos = frameNanos(info);
  }

  private static long frameNanos(DisplayInfo info) {
    float rate = info.getRefreshRate();
    return (long) (1e9 / (rate > 0 ? rate : 60));
  }

  private static boolean has(Display.Mode[] modes, int id) {
    for (Display.Mode m : modes) if (m.getModeId() == id) return true;
    return false;
  }

  /** No headroom over SDR white (DisplayManagerService's answer for a display that reports none). */
  @Implementation(minSdk = 36)
  protected float getHighestHdrSdrRatio(int displayId) {
    DisplayInfo info = getInstance().getDisplayInfo(displayId);
    return info == null || Float.isNaN(info.hdrSdrRatio) ? 1f : Math.max(1f, info.hdrSdrRatio);
  }

  /** Asked for an internal display only; the constructor that reads it is skipped (Robolectric). */
  @Implementation(minSdk = 34)
  protected OverlayProperties getOverlaySupport() {
    return OverlayProperties.getDefault();
  }

  @Implementation(minSdk = 34)
  protected HdrConversionMode getHdrConversionMode() {
    return new HdrConversionMode(HdrConversionMode.HDR_CONVERSION_UNSUPPORTED);
  }

  /** Matching the content's frame rate when that is seamless, a device's default. */
  @Implementation(minSdk = 31)
  protected int getRefreshRateSwitchingType() {
    return android.hardware.display.DisplayManager.SWITCHING_TYPE_WITHIN_GROUPS;
  }
}
