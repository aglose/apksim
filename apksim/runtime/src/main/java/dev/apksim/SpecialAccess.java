package dev.apksim;

import android.Manifest;
import android.accessibilityservice.AccessibilityService;
import android.accessibilityservice.AccessibilityServiceInfo;
import android.app.AppOpsManager;
import android.app.Application;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.ActivityInfo;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.provider.Settings;
import android.provider.Settings.Secure;
import android.view.accessibility.AccessibilityManager;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;
import org.robolectric.Shadows;
import org.robolectric.shadow.api.Shadow;
import org.robolectric.shadows.ShadowAccessibilityManager;
import org.robolectric.shadows.ShadowSettings;

/** The running APK's two special-access Settings pages. No service is bound and no host permission changes. */
final class SpecialAccess {
  private SpecialAccess() {}

  private static final ComponentName SETTINGS = new ComponentName("com.android.settings", "com.android.settings.Settings");
  private static final String OVERLAY = "apksim_overlay_allowed_";

  /** Before app code can query either manager. Secure settings are already restored from the slot. */
  static void install(Application app) {
    var pm = Shadows.shadowOf(app.getPackageManager());
    pm.addActivityIfNotPresent(SETTINGS).exported = true;
    for (String action : List.of(Settings.ACTION_ACCESSIBILITY_SETTINGS, Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
        Settings.ACTION_MANAGE_APP_OVERLAY_PERMISSION, Settings.ACTION_ACCESSIBILITY_DETAILS_SETTINGS)) {
      IntentFilter filter = new IntentFilter(action);
      filter.addCategory(Intent.CATEGORY_DEFAULT);
      filter.setPriority(-1);
      pm.addIntentFilterForActivity(SETTINGS, filter);
      if (overlay(action)) {
        IntentFilter pkg = new IntentFilter(filter);
        pkg.addDataScheme("package");
        pm.addIntentFilterForActivity(SETTINGS, pkg);
      }
    }
    if (asksOverlay(app)) applyOverlay(app, Secure.getInt(app.getContentResolver(), OVERLAY + app.getPackageName(), 0) != 0);
    List<AccessibilityServiceInfo> installed = services(app);
    if (!installed.isEmpty()) {
      ShadowAccessibilityManager manager = Shadow.extract(app.getSystemService(AccessibilityManager.class));
      manager.setInstalledAccessibilityServiceList(installed);
      updateManager(app);
    }
  }

  static boolean handles(ComponentName component, String action) {
    return SETTINGS.equals(component) && (overlay(action) || Settings.ACTION_ACCESSIBILITY_SETTINGS.equals(action)
        || Settings.ACTION_ACCESSIBILITY_DETAILS_SETTINGS.equals(action));
  }

  static boolean overlay(String action) {
    return Settings.ACTION_MANAGE_OVERLAY_PERMISSION.equals(action) || Settings.ACTION_MANAGE_APP_OVERLAY_PERMISSION.equals(action);
  }

  /** Public resolution has the system package. The local controller needs an activity in the APK's context. */
  static Intent local(Application app, Intent request) {
    ActivityInfo info = new ActivityInfo();
    info.applicationInfo = app.getApplicationInfo();
    info.packageName = app.getPackageName();
    info.name = SpecialAccessActivity.class.getName();
    info.theme = android.R.style.Theme_Material_Light_NoActionBar;
    info.flags = ActivityInfo.FLAG_HARDWARE_ACCELERATED;
    Shadows.shadowOf(app.getPackageManager()).addOrUpdateActivity(info);
    return new Intent(request).setPackage(null).setClass(app, SpecialAccessActivity.class);
  }

  static boolean asksOverlay(Context c) {
    return InstallState.requested(c).contains(Manifest.permission.SYSTEM_ALERT_WINDOW);
  }

  static void overlay(Context c, boolean allow) {
    Secure.putInt(c.getContentResolver(), OVERLAY + c.getPackageName(), allow ? 1 : 0);
    applyOverlay(c, allow);
  }

  private static void applyOverlay(Context c, boolean allow) {
    ShadowSettings.setCanDrawOverlays(allow);
    Shadows.shadowOf(c.getSystemService(AppOpsManager.class)).setMode(AppOpsManager.OPSTR_SYSTEM_ALERT_WINDOW,
        c.getApplicationInfo().uid, c.getPackageName(), allow ? AppOpsManager.MODE_ALLOWED : AppOpsManager.MODE_DEFAULT);
  }

  private static List<AccessibilityServiceInfo> services(Context c) {
    Intent query = new Intent(AccessibilityService.SERVICE_INTERFACE).setPackage(c.getPackageName());
    List<AccessibilityServiceInfo> out = new ArrayList<>();
    for (ResolveInfo r : c.getPackageManager().queryIntentServices(query, PackageManager.GET_META_DATA)) {
      if (!Manifest.permission.BIND_ACCESSIBILITY_SERVICE.equals(r.serviceInfo.permission)) continue;
      try {
        out.add(new AccessibilityServiceInfo(r, c));
      } catch (Exception e) {
        System.err.println("[apksim] cannot read accessibility service " + r.serviceInfo.name + ": " + e);
      }
    }
    return out;
  }

  static Set<ComponentName> enabled(Context c) {
    String value = Secure.getString(c.getContentResolver(), Secure.ENABLED_ACCESSIBILITY_SERVICES);
    Set<ComponentName> names = new LinkedHashSet<>();
    if (value != null) for (String s : value.split(":")) {
      ComponentName name = ComponentName.unflattenFromString(s);
      if (name != null) names.add(name);
    }
    return names;
  }

  static void service(Context c, ComponentName service, boolean allow) {
    Set<ComponentName> names = enabled(c);
    if (allow) names.add(service);
    else names.remove(service);
    Secure.putString(c.getContentResolver(), Secure.ENABLED_ACCESSIBILITY_SERVICES,
        String.join(":", names.stream().map(ComponentName::flattenToString).toList()));
    Secure.putInt(c.getContentResolver(), Secure.ACCESSIBILITY_ENABLED, names.isEmpty() ? 0 : 1);
    updateManager(c);
  }

  /** Screen reader, tree queries and the app's services can keep accessibility enabled independently. */
  static void updateManager(Context c) {
    AccessibilityManager am = c.getSystemService(AccessibilityManager.class);
    List<AccessibilityServiceInfo> active = new ArrayList<>();
    if (ScreenReader.on()) active.add(ScreenReader.serviceInfo());
    if (Secure.getInt(c.getContentResolver(), Secure.ACCESSIBILITY_ENABLED, 0) != 0) {
      Set<ComponentName> names = enabled(c);
      for (AccessibilityServiceInfo info : am.getInstalledAccessibilityServiceList()) {
        if (names.contains(info.getComponentName())) active.add(info);
      }
    }
    ShadowAccessibilityManager manager = Shadow.extract(am);
    manager.setEnabledAccessibilityServiceList(active);
    manager.setEnabled(!active.isEmpty() || Uia.connected() || LateTrees.on());
  }
}
