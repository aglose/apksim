package dev.apksim;

import android.app.Application;
import android.app.LocaleManager;
import android.os.Handler;
import android.os.LocaleList;
import android.os.Looper;
import java.util.Locale;
import java.util.Map;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowLocaleManager;
import org.robolectric.util.ReflectionHelpers;

/**
 * LocaleManager's per-app locale (AppCompatDelegate.setApplicationLocales on API 33+). Robolectric only stores the value;
 * here the app's own package gets it as the `locale` command applies it: its configuration, resources and activities
 * change ({@link DeviceControls#setAppLocale}). That runs on the main looper, after the caller returns, as a device's
 * change does. An empty list is the device's locale. The list is also kept in the slot ({@link SlotDevice#setAppLocales}),
 * so the app's next process gets it back ({@link #restore}, from SlotDevice.take). Test runs keep Robolectric's behaviour.
 */
@Implements(LocaleManager.class)
public class ShadowSimLocaleManager extends ShadowLocaleManager {

  /**
   * The latest request made before the controls existed (an app's Application.onCreate): its package, and its locale
   * (null: the device's, an empty list). Kept until {@link #applyPending} applies it.
   */
  private static String pendingPackage;
  private static Locale pendingLocale;

  @Implementation
  @Override
  protected void setApplicationLocales(String appPackageName, LocaleList locales) {
    super.setApplicationLocales(appPackageName, locales);
    if (TestActivities.testRun()) return;
    // The field, not getApplication(): an app may set its locale before its Application exists. Then the package is
    // checked when the request is applied, against the one the Application has by then.
    Application app = RuntimeEnvironment.application;
    if (app != null && !app.getPackageName().equals(appPackageName)) return;
    if (appPackageName.equals(System.getProperty("apksim.package"))) {
      SlotDevice.setAppLocales(appPackageName, locales == null ? null : locales.toLanguageTags());
    }
    pendingPackage = appPackageName;
    pendingLocale = locales == null || locales.isEmpty() ? null : locales.get(0);
    new Handler(Looper.getMainLooper()).post(ShadowSimLocaleManager::applyPending);
  }

  /**
   * The app's locale list as the slot kept it, put where LocaleManager.getApplicationLocales reads it (Robolectric's
   * table, which is static); null removes it. From SlotDevice.take, before the app's Application is made.
   */
  static void restore(String appPackageName, String tags) {
    Map<String, LocaleList> table = ReflectionHelpers.getStaticField(ShadowLocaleManager.class, "appLocales");
    if (tags == null || tags.isEmpty()) table.remove(appPackageName);
    else table.put(appPackageName, LocaleList.forLanguageTags(tags));
  }

  /**
   * The locale list the slot kept for an app (null: none). At launch, DeviceControls.applyLaunchOptions applies its first
   * entry as the app's own locale, after the device's locale is captured.
   */
  static LocaleList stored(String appPackageName) {
    Map<String, LocaleList> table = ReflectionHelpers.getStaticField(ShadowLocaleManager.class, "appLocales");
    return table.get(appPackageName);
  }

  /**
   * Applies the pending request on the main looper once the controls exist (DeviceControls' constructor posts this too),
   * and keeps it until then. An empty request applies the device's locale.
   */
  static void applyPending() {
    Application app = RuntimeEnvironment.application;
    if (pendingPackage == null || app == null || !DeviceControls.ready()) return;
    String appPackage = pendingPackage;
    Locale target = pendingLocale != null ? pendingLocale : DeviceControls.deviceLocale();
    pendingPackage = null;
    pendingLocale = null;
    if (app.getPackageName().equals(appPackage)) DeviceControls.setAppLocale(target);
  }

  @Implementation
  @Override
  protected LocaleList getSystemLocales() {
    if (TestActivities.testRun()) return super.getSystemLocales();
    return new LocaleList(DeviceControls.deviceLocale());
  }
}
