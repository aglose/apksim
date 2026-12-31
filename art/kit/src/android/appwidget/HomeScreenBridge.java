package android.appwidget;

import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.widget.RemoteViews;

/** What apksim's home screen (dev.apksim.WidgetScreen) asks of the widget service, beside what the public API answers. */
public final class HomeScreenBridge {
  private HomeScreenBridge() {}

  public static boolean configuresFirst(AppWidgetProviderInfo info) {
    return AppWidgetManager.configuresFirst(info);
  }

  public static Intent configureIntent(AppWidgetProviderInfo info, int id) {
    return new Intent(AppWidgetManager.ACTION_APPWIDGET_CONFIGURE).setComponent(info.configure).putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id);
  }

  public static void configured(int id) {
    AppWidgetManager.configured(id);
  }

  public static void askForUpdate(Context c, ComponentName provider, int... ids) {
    AppWidgetManager.getInstance(c).askForUpdate(provider, ids);
  }

  public static int updates(Context c, int id) {
    return AppWidgetManager.getInstance(c).updates(id);
  }

  public static long lastUpdate(Context c, int id) {
    return AppWidgetManager.getInstance(c).lastUpdate(id);
  }

  public static RemoteViews views(Context c, int id) {
    return AppWidgetManager.getInstance(c).getAppWidgetViews(id);
  }
}
