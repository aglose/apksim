package android.appwidget;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Context;
import android.content.Intent;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.widget.RemoteViews;
import java.util.HashMap;
import java.util.Map;

/** Hosts AppWidgets in a launcher or test activity, receiving live and missed updates. */
public class AppWidgetHost {
  private final Context context;
  private final int hostId;
  private final Handler handler;
  private final Map<Integer, AppWidgetHostView> views = new HashMap<>();

  public AppWidgetHost(Context context, int hostId) {
    this.context = context.getApplicationContext() != null ? context.getApplicationContext() : context;
    this.hostId = hostId;
    this.handler = new Handler(Looper.getMainLooper());
  }

  private AppWidgetManager manager() {
    return AppWidgetManager.getInstance(context);
  }

  public void startListening() {
    manager().startListening(this, hostId);
  }

  public void stopListening() {
    manager().stopListening(hostId);
  }

  public int allocateAppWidgetId() {
    return manager().allocateAppWidgetId(hostId);
  }

  public final void startAppWidgetConfigureActivityForResult(Activity activity, int appWidgetId, int intentFlags,
      int requestCode, Bundle options) {
    AppWidgetProviderInfo info = manager().getAppWidgetInfo(appWidgetId);
    if (info == null || info.configure == null) throw new ActivityNotFoundException("No configure activity for widget " + appWidgetId);
    Intent intent = new Intent(AppWidgetManager.ACTION_APPWIDGET_CONFIGURE)
        .setComponent(info.configure)
        .putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, appWidgetId)
        .addFlags(intentFlags);
    activity.startActivityForResult(intent, requestCode, options);
  }

  public int[] getAppWidgetIds() {
    return manager().getAppWidgetIdsForHost(hostId);
  }

  public void deleteAppWidgetId(int appWidgetId) {
    synchronized (views) {
      views.remove(appWidgetId);
    }
    manager().deleteAppWidgetId(appWidgetId);
  }

  public void deleteHost() {
    clearViews();
    manager().deleteHost(hostId);
  }

  public static void deleteAllHosts() {
    AppWidgetManager.deleteAllHosts();
  }

  public final AppWidgetHostView createView(Context context, int appWidgetId, AppWidgetProviderInfo appWidget) {
    AppWidgetHostView view = onCreateView(context, appWidgetId, appWidget);
    view.setAppWidget(appWidgetId, appWidget);
    synchronized (views) {
      views.put(appWidgetId, view);
    }
    RemoteViews latest = manager().getAppWidgetViews(appWidgetId);
    view.updateAppWidget(latest);
    return view;
  }

  protected AppWidgetHostView onCreateView(Context context, int appWidgetId, AppWidgetProviderInfo appWidget) {
    return new AppWidgetHostView(context);
  }

  protected void onProviderChanged(int appWidgetId, AppWidgetProviderInfo appWidget) {
    AppWidgetHostView view;
    synchronized (views) {
      view = views.get(appWidgetId);
    }
    if (view != null) view.setAppWidget(appWidgetId, appWidget);
  }

  protected void onProvidersChanged() {}

  public void onAppWidgetRemoved(int appWidgetId) {}

  protected void clearViews() {
    synchronized (views) {
      views.clear();
    }
  }

  void postUpdate(int appWidgetId, RemoteViews rv) {
    handler.post(() -> {
      AppWidgetHostView view;
      synchronized (views) {
        view = views.get(appWidgetId);
      }
      if (view != null) view.updateAppWidget(rv);
    });
  }

  void postProviderChanged(int appWidgetId, AppWidgetProviderInfo info) {
    handler.post(() -> onProviderChanged(appWidgetId, info));
  }

  void postProvidersChanged() {
    handler.post(this::onProvidersChanged);
  }

  void postViewDataChanged(int appWidgetId, int viewId) {
    handler.post(() -> {
      AppWidgetHostView view;
      synchronized (views) {
        view = views.get(appWidgetId);
      }
      if (view != null) view.viewDataChanged(viewId);
    });
  }

  void postRemoved(int appWidgetId) {
    handler.post(() -> {
      synchronized (views) {
        views.remove(appWidgetId);
      }
      onAppWidgetRemoved(appWidgetId);
    });
  }
}
