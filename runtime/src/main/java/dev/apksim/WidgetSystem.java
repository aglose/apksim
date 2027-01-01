package dev.apksim;

import android.app.Activity;
import android.app.Application;
import android.appwidget.AppWidgetProviderInfo;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.graphics.Outline;
import android.graphics.Rect;
import android.util.SizeF;
import android.view.View;
import android.view.ViewOutlineProvider;
import java.util.function.Consumer;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.Shadows;

/** What {@link WidgetScreen} asks of this engine: {@link AppWidgets}, mostly. The ART engine's is in art/kit/src/dev/apksim. */
final class WidgetSystem {
  private WidgetSystem() {}

  /** From now on {@link WidgetScreen#restarted} runs with each `restart`. */
  static void hearRestarts() {
    Host.onRestart = WidgetScreen::restarted;
  }

  /** The phone's home screen ({@link PhoneHome}), or null: there is none on this device, or without --launcher. */
  static WidgetScreen.Launcher launcher() {
    return DeviceControls.phoneLauncher() ? PHONE : null;
  }

  private static final WidgetScreen.Launcher PHONE = new WidgetScreen.Launcher() {
    @Override
    public int below() {
      return PhoneHome.BOTTOM;
    }

    @Override
    public boolean appInFront() {
      return Host.hiddenBy() == null;
    }

    @Override
    public boolean locked() {
      return "lock".equals(Host.hiddenBy());
    }

    @Override
    public void showHome() {
      Host.showHome();
    }

    @Override
    public void showApp() {
      Host.showApp();
    }

    @Override
    public void configure(Intent intent, Consumer<Boolean> settled) {
      int token = ActivityResults.forHome(code -> settled.accept(code == Activity.RESULT_OK));
      RuntimeEnvironment.getApplication().startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK).putExtra(SystemLink.TOKEN_EXTRA, token));
    }
  };

  /** Finishes what HOME started for the result REQUEST. (Robolectric's Activity.finishActivity does nothing.) */
  static void finishChild(Activity home, int request) {
    Host.finishChild(home, request);
  }

  /** Makes HOME one of the app's activities. */
  static void declare(Application app, Class<? extends Activity> home) {
    ActivityInfo info = new ActivityInfo();
    info.applicationInfo = app.getApplicationInfo();
    info.packageName = app.getPackageName();
    info.name = home.getName();
    info.theme = android.R.style.Theme_DeviceDefault_NoActionBar;
    info.flags = ActivityInfo.FLAG_HARDWARE_ACCELERATED;  // without it the window does not clip to outlines, as a widget's round corners
    Shadows.shadowOf(app.getPackageManager()).addOrUpdateActivity(info);
  }

  static boolean configuresFirst(AppWidgetProviderInfo info) {
    return AppWidgets.configuresFirst(info);
  }

  static Intent configureIntent(AppWidgetProviderInfo info, int id) {
    return AppWidgets.configureIntent(info, id);
  }

  /** The user has saved widget ID's first settings. */
  static void configured(int id) {
    AppWidgets.SERVICE.setConfigActivityComplete(id);
  }

  static void askForUpdate(Context c, ComponentName provider, int... ids) {
    AppWidgets.SERVICE.askForUpdate(provider, ids);
  }

  /** How often the app has sent views for widget ID. */
  static int updates(Context c, int id) {
    AppWidgets.Widget w = AppWidgets.SERVICE.widget(id);
    return w == null ? 0 : w.updates;
  }

  /** When it last did, in uptime, or -1. */
  static long lastUpdate(Context c, int id) {
    AppWidgets.Widget w = AppWidgets.SERVICE.widget(id);
    return w == null ? -1 : w.lastUpdate;
  }

  /** The layout of those views at SIZE, or 0. */
  static int layout(Context c, int id, SizeF size) {
    AppWidgets.Widget w = AppWidgets.SERVICE.widget(id);
    return w == null || w.views == null ? 0 : w.views.getRemoteViewsToApply(c, size).getLayoutId();
  }

  static ViewOutlineProvider rounded(Rect bounds, float radius) {
    return new ViewOutlineProvider() {
      @Override
      public void getOutline(View view, Outline outline) {
        outline.setRoundRect(bounds, radius);
      }

      @Override
      public Object $$robo$getData() {  // Robolectric's, which javac asks of a class that extends an abstract one of the framework
        return null;
      }
    };
  }
}
