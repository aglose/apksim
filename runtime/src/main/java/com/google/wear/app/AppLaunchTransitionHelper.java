package com.google.wear.app;

import android.app.ActivityOptions;
import android.app.PendingIntent;
import android.content.Context;
import java.util.concurrent.Executor;

/**
 * What a watch face opens a complication's app with, from Android 16 on (androidx.wear.watchface 1.3 and the Watch Face
 * Format's runtime): on a watch the app grows out of the complication. Here it opens as any other activity.
 */
public final class AppLaunchTransitionHelper {
  private final Context context;

  public AppLaunchTransitionHelper(Context context, Executor executor) {
    this.context = context;
  }

  public void startAppFromWatchface(AbstractComplicationLaunchUi complication, PendingIntent app, PendingIntent.OnFinished finished) {
    ActivityOptions options = ActivityOptions.makeBasic();
    options.setPendingIntentBackgroundActivityStartMode(ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED);
    try {
      app.send(context, 0, null, finished, null, null, options.toBundle());
    } catch (PendingIntent.CanceledException e) {
      // Nothing opens, as on a watch.
    }
  }

  public void close() {}
}
