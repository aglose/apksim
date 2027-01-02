package dev.apksim.platformfixture;

import static dev.apksim.platformfixture.Facts.fact;

import android.app.Activity;
import android.app.LocaleManager;
import android.app.UiModeManager;
import android.content.Context;
import android.content.pm.ActivityInfo;
import android.content.res.Configuration;
import android.graphics.Point;
import android.graphics.Rect;
import android.hardware.display.DisplayManager;
import android.os.LocaleList;
import android.util.DisplayMetrics;
import android.view.Display;
import java.util.Locale;

final class Device {
  private Device() {}

  static void configuration(Activity activity) {
    fact("config.blank", () -> { Configuration c = new Configuration(); return c.fontScale + " " + c.locale + c.getLocales().size() + c.orientation + c.densityDpi + c.uiMode + c.screenLayout + " " + c.fontWeightAdjustment + c.isNightModeActive(); });
    fact("config.defaults", () -> { Configuration c = new Configuration(); c.setToDefaults(); return c.fontScale + " " + c.compareTo(new Configuration()) + c.equals(new Configuration()); });
    fact("config.locale", () -> {
      Configuration c = new Configuration();
      c.setLocale(new Locale("ar", "EG"));
      String rtl = c.getLayoutDirection() + " " + c.locale + c.getLocales();
      c.setLocales(new LocaleList(Locale.FRANCE, Locale.US));
      return rtl + c.getLayoutDirection() + c.getLocales().get(1) + c.locale;
    });
    fact("config.update", () -> {
      Configuration a = new Configuration(activity.getResources().getConfiguration()), d = new Configuration();
      d.setLocale(Locale.GERMANY);
      d.uiMode = Configuration.UI_MODE_NIGHT_YES;
      d.fontScale = 1.3f;
      int hidden = 0x20000000; // the window configuration, which is no public part
      int diff = a.diff(d) & ~hidden, changed = a.updateFrom(d) & ~hidden;
      return Integer.toHexString(diff) + " " + (diff == changed) + a.locale + a.isNightModeActive() + ((a.uiMode & Configuration.UI_MODE_TYPE_MASK) == Configuration.UI_MODE_TYPE_NORMAL) + a.fontScale + (a.diff(d) & ~hidden);
    });
    fact("config.current", () -> {
      Configuration c = activity.getResources().getConfiguration();
      return c.orientation + " " + c.densityDpi + " " + c.screenWidthDp + " " + c.smallestScreenWidthDp + " " + c.fontScale + " " + c.locale + " " + c.touchscreen + c.keyboard + c.navigation + " " + Integer.toHexString(c.uiMode)
          + " " + c.isLayoutSizeAtLeast(Configuration.SCREENLAYOUT_SIZE_NORMAL) + c.isLayoutSizeAtLeast(Configuration.SCREENLAYOUT_SIZE_LARGE) + c.isScreenRound() + c.getLayoutDirection();
    });
    fact("config.same", () -> activity.getResources().getConfiguration().equals(new Configuration(activity.getResources().getConfiguration())) + " " + Configuration.needNewResources(ActivityInfo.CONFIG_LOCALE, ActivityInfo.CONFIG_LOCALE));
    fact("config.context", () -> {
      Configuration night = new Configuration();
      night.uiMode = Configuration.UI_MODE_NIGHT_YES;
      night.setLocale(Locale.FRANCE);
      Context other = activity.createConfigurationContext(night);
      return other.getResources().getConfiguration().isNightModeActive() + " " + other.getResources().getConfiguration().locale + " " + activity.getResources().getConfiguration().isNightModeActive() + activity.getResources().getConfiguration().locale
          + " " + (other.getResources().getConfiguration().densityDpi == activity.getResources().getConfiguration().densityDpi) + " " + (other.getApplicationInfo() != null);
    });
  }

  static void display(Activity activity) {
    Display display = activity.getWindowManager().getDefaultDisplay();
    fact("display", () -> display.getDisplayId() + " " + display.getRotation() + display.isValid() + display.getState() + display.isHdr() + display.isWideColorGamut() + (display.getCutout() == null));
    fact("display.sizes", () -> {
      Point size = new Point(), real = new Point();
      display.getSize(size); display.getRealSize(real);
      DisplayMetrics m = new DisplayMetrics();
      display.getRealMetrics(m);
      Rect r = new Rect();
      display.getRectSize(r);
      return (real.x == m.widthPixels) + " " + (real.y == m.heightPixels) + (size.x <= real.x) + m.density + m.densityDpi + (r.width() == size.x) + (m.xdpi > 0);
    });
    fact("display.mode", () -> {
      Display.Mode mode = display.getMode();
      return (display.getSupportedModes().length > 0) + " " + (mode.getPhysicalWidth() > 0) + (mode.getRefreshRate() == display.getRefreshRate()) + (display.getSupportedRefreshRates().length > 0);
    });
    fact("display.manager", () -> {
      DisplayManager m = activity.getSystemService(DisplayManager.class);
      return m.getDisplays().length + " " + (m.getDisplay(0) != null) + (m.getDisplay(7) == null) + m.getDisplays(DisplayManager.DISPLAY_CATEGORY_PRESENTATION).length;
    });
    fact("metrics", () -> {
      DisplayMetrics m = activity.getResources().getDisplayMetrics(), c = new DisplayMetrics();
      c.setTo(m);
      return m.density + " " + m.scaledDensity + " " + m.densityDpi + c.equals(m) + (new DisplayMetrics().density) + (c.hashCode() == m.hashCode());
    });
    fact("window.metrics", () -> {
      Rect r = activity.getWindowManager().getCurrentWindowMetrics().getBounds();
      return r.left + " " + r.top + (r.width() == activity.getWindowManager().getMaximumWindowMetrics().getBounds().width());
    });
    fact("uiMode", () -> { UiModeManager m = activity.getSystemService(UiModeManager.class); return m.getCurrentModeType() + " " + m.getContrast(); });
    fact("locales", () -> { LocaleManager m = activity.getSystemService(LocaleManager.class); return m.getApplicationLocales().isEmpty() + " " + m.getSystemLocales(); });
  }
}
