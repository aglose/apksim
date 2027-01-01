package android.appwidget;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.os.Bundle;

/** Turns the broadcasts about an app's widgets into calls. */
public class AppWidgetProvider extends BroadcastReceiver {
  @Override public void onReceive(Context context, Intent intent) {
    String action = intent.getAction();
    Bundle extras = intent.getExtras();
    if (action == null) return;
    int[] ids = extras == null ? null : extras.getIntArray(AppWidgetManager.EXTRA_APPWIDGET_IDS);
    boolean one = extras != null && extras.containsKey(AppWidgetManager.EXTRA_APPWIDGET_ID);
    int id = one ? extras.getInt(AppWidgetManager.EXTRA_APPWIDGET_ID) : 0;
    switch (action) {
      case AppWidgetManager.ACTION_APPWIDGET_UPDATE -> { if (ids != null && ids.length > 0) onUpdate(context, AppWidgetManager.getInstance(context), ids); }
      case AppWidgetManager.ACTION_APPWIDGET_DELETED -> { if (one) onDeleted(context, new int[]{id}); }
      case AppWidgetManager.ACTION_APPWIDGET_OPTIONS_CHANGED -> {
        if (one && extras.containsKey(AppWidgetManager.EXTRA_APPWIDGET_OPTIONS)) onAppWidgetOptionsChanged(context, AppWidgetManager.getInstance(context), id, extras.getBundle(AppWidgetManager.EXTRA_APPWIDGET_OPTIONS));
      }
      case AppWidgetManager.ACTION_APPWIDGET_ENABLED -> onEnabled(context);
      case AppWidgetManager.ACTION_APPWIDGET_DISABLED -> onDisabled(context);
      case AppWidgetManager.ACTION_APPWIDGET_RESTORED -> {
        int[] old = extras == null ? null : extras.getIntArray(AppWidgetManager.EXTRA_APPWIDGET_OLD_IDS);
        if (old != null && old.length > 0 && ids != null) {
          onRestored(context, old, ids);
          onUpdate(context, AppWidgetManager.getInstance(context), ids);
        }
      }
      default -> {}
    }
  }
  public void onUpdate(Context context, AppWidgetManager appWidgetManager, int[] appWidgetIds) {}
  public void onAppWidgetOptionsChanged(Context context, AppWidgetManager appWidgetManager, int appWidgetId, Bundle newOptions) {}
  public void onDeleted(Context context, int[] appWidgetIds) {}
  public void onEnabled(Context context) {}
  public void onDisabled(Context context) {}
  public void onRestored(Context context, int[] oldWidgetIds, int[] newWidgetIds) {}
}
