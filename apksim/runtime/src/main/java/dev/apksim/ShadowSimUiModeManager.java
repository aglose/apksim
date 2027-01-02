package dev.apksim;

import android.app.Application;
import android.app.UiModeManager;
import android.content.res.Configuration;
import java.lang.ref.WeakReference;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowUIModeManager;
import org.robolectric.util.ReflectionHelpers;

/**
 * The device's UI mode, read from the system's configuration at each call (Device.configuration: the launch's, already in
 * providers and Application.onCreate), so `--device tv`, `device` and `appearance
 * dark` need no hook here. Robolectric answers UNDEFINED and AUTO until something is set: a TV app's check for
 * UI_MODE_TYPE_TELEVISION failed on apksim's TV, and an app asking nightMode == MODE_NIGHT_YES stayed light. Not the
 * caller's own resources, whose night mode AppCompat overrides. What the app or a test sets (setNightMode,
 * enableCarMode, ShadowUIModeManager.setCurrentModeType) wins; of setNightMode and `appearance`, the later one.
 */
@Implements(UiModeManager.class)
public class ShadowSimUiModeManager extends ShadowUIModeManager {
  /** The Application setNightMode was last called under: the next test's has not set one (Robolectric's reset to AUTO). */
  private static volatile WeakReference<Application> nightModeSet;

  /** The `appearance` command: what setNightMode chose before it is over, as on a device, where the last one to set it wins. */
  static void appearanceChanged() {
    nightModeSet = null;
    ReflectionHelpers.setStaticField(ShadowUIModeManager.class, "currentNightMode", UiModeManager.MODE_NIGHT_AUTO);
  }

  @Implementation
  @Override
  protected int getCurrentModeType() {
    int set = super.getCurrentModeType();
    if (set != Configuration.UI_MODE_TYPE_UNDEFINED) return set;
    int type = Device.configuration().uiMode & Configuration.UI_MODE_TYPE_MASK;
    return type == Configuration.UI_MODE_TYPE_UNDEFINED ? Configuration.UI_MODE_TYPE_NORMAL : type;
  }

  @Implementation
  @Override
  protected int getNightMode() {
    int mode = super.getNightMode();
    WeakReference<Application> set = nightModeSet;
    if (mode != UiModeManager.MODE_NIGHT_AUTO || (set != null && set.get() == RuntimeEnvironment.getApplication())) return mode;
    int night = Device.configuration().uiMode & Configuration.UI_MODE_NIGHT_MASK;
    return night == Configuration.UI_MODE_NIGHT_YES ? UiModeManager.MODE_NIGHT_YES : UiModeManager.MODE_NIGHT_NO;
  }

  @Implementation
  @Override
  protected void setNightMode(int mode) {
    nightModeSet = new WeakReference<>(RuntimeEnvironment.getApplication());
    super.setNightMode(mode);
  }
}
