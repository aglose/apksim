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
import java.util.ArrayList;
import java.util.List;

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

  /** This engine draws its launcher itself, without views: `--launcher` or not, the widgets are on {@link WidgetScreen}'s own home screen. */
  static WidgetScreen.Launcher launcher() {
    return null;
  }

  /** The app's widgets to choose from, for that launcher: what `widget add` takes, and the name, in turn. */
  static String[] choices(Application app) {
    List<String> out = new ArrayList<>();
    WidgetScreen.choices(app).forEach((provider, label) -> {
      out.add(provider);
      out.add(label.toString());
    });
    return out.toArray(new String[0]);
  }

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
