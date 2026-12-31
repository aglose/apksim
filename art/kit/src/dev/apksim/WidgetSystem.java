package dev.apksim;

import android.app.Activity;
import android.app.Application;
import android.appwidget.AppWidgetProviderInfo;
import android.appwidget.HomeScreenBridge;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.IntentSender;
import android.graphics.Outline;
import android.graphics.Rect;
import android.os.Bundle;
import android.util.SizeF;
import android.view.View;
import android.view.ViewOutlineProvider;
import android.widget.RemoteViews;

/** What WidgetScreen, which both engines share, asks of this one. The default engine's is beside it in runtime/. */
public final class WidgetSystem {
  private WidgetSystem() {}

  /** The `widget` command, from the engine. TOP is the activity in front, or null. */
  static String command(Application app, Activity top, String[] words) {
    return WidgetScreen.command(app, intent -> {
      if (top != null) top.startActivity(intent);
      else app.startActivity(intent);
    }, words);
  }

  /** A test run has no home screen, and nobody to ask. */
  public static native boolean testRun();

  /** AppWidgetManager.requestPinAppWidget. */
  public static boolean requestPin(Context app, ComponentName provider, Bundle extras, IntentSender result) {
    return WidgetScreen.requestPin((Application) app.getApplicationContext(), provider, extras, result);
  }

  /** The engine's `restart` calls {@link WidgetScreen#restarted} itself. */
  static void hearRestarts() {}

  static void finishChild(Activity home, int request) {
    home.finishActivity(request);
  }

  static void declare(Application app, Class<? extends Activity> home) {
    declare(home.getName(), android.R.style.Theme_DeviceDefault_NoActionBar);
  }

  private static native void declare(String activity, int theme);

  static boolean configuresFirst(AppWidgetProviderInfo info) {
    return HomeScreenBridge.configuresFirst(info);
  }

  static Intent configureIntent(AppWidgetProviderInfo info, int id) {
    return HomeScreenBridge.configureIntent(info, id);
  }

  static void configured(int id) {
    HomeScreenBridge.configured(id);
  }

  static void askForUpdate(Context c, ComponentName provider, int... ids) {
    HomeScreenBridge.askForUpdate(c, provider, ids);
  }

  static int updates(Context c, int id) {
    return HomeScreenBridge.updates(c, id);
  }

  static long lastUpdate(Context c, int id) {
    return HomeScreenBridge.lastUpdate(c, id);
  }

  static int layout(Context c, int id, SizeF size) {
    RemoteViews views = HomeScreenBridge.views(c, id);
    return views == null ? 0 : views.getLayoutId();
  }

  static ViewOutlineProvider rounded(Rect bounds, float radius) {
    return new ViewOutlineProvider() {
      @Override
      public void getOutline(View view, Outline outline) {
        outline.setRoundRect(bounds, radius);
      }
    };
  }
}
