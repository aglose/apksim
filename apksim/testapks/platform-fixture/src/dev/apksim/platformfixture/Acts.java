package dev.apksim.platformfixture;

import static dev.apksim.platformfixture.Facts.fact;

import android.app.Activity;
import android.app.ActivityManager;
import android.app.PendingIntent;
import android.app.PictureInPictureParams;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.pm.PackageManager;

import android.media.AudioManager;
import android.os.Build;
import android.util.Rational;
import java.io.PrintWriter;
import java.io.StringWriter;

/** What an activity answers about its task, window mode and callers, and the requests that change them. */
final class Acts {
  private Acts() {}

  static void check(Activity a) {
    fact("act.names", () -> a.getLocalClassName() + " " + a.getComponentName().flattenToShortString() + " " + a.getTitle() + " " + a.getTitleColor() + " " + a.getPackageName());
    fact("act.task", () -> a.isTaskRoot() + " " + (a.getTaskId() > 0) + " " + a.getCallingActivity() + " " + a.getCallingPackage() + " " + a.isChild() + " " + a.getParent());
    fact("act.modes", () -> a.isInMultiWindowMode() + " " + a.isInPictureInPictureMode() + " " + a.isImmersive() + " " + a.isVoiceInteraction() + " " + a.isVoiceInteractionRoot()
        + " " + a.isLocalVoiceInteractionSupported() + " " + a.isActivityTransitionRunning());
    fact("act.finishing", () -> a.isFinishing() + " " + a.isDestroyed() + " " + a.isChangingConfigurations() + " " + a.getChangingConfigurations());
    fact("act.orientation", () -> {
      int before = a.getRequestedOrientation();
      a.setRequestedOrientation(ActivityInfo.SCREEN_ORIENTATION_PORTRAIT);
      int now = a.getRequestedOrientation();
      a.setRequestedOrientation(before);
      return before + " " + now + " " + a.getRequestedOrientation();
    });
    fact("act.volume", () -> { int b = a.getVolumeControlStream(); a.setVolumeControlStream(AudioManager.STREAM_MUSIC); return b + " " + a.getVolumeControlStream(); });
    fact("act.up", () -> a.getParentActivityIntent() + " " + a.onNavigateUp());
    fact("act.uptask", () -> a.shouldUpRecreateTask(new Intent(a, Note.class)));
    fact("act.pending", () -> {
      PendingIntent p = a.createPendingResult(5, new Intent("x"), PendingIntent.FLAG_ONE_SHOT | PendingIntent.FLAG_IMMUTABLE);
      return p.getCreatorPackage() + " " + p.isImmutable();
    });
    fact("act.title", () -> { CharSequence old = a.getTitle(); a.setTitle("Now"); String s = a.getTitle() + ""; a.setTitle(old); return s; });
    fact("act.taskdesc", () -> { a.setTaskDescription(new ActivityManager.TaskDescription("Task")); return "set"; });
    fact("act.lock", () -> { a.setShowWhenLocked(true); a.setTurnScreenOn(true); a.setShowWhenLocked(false); a.setTurnScreenOn(false); return "set"; });
    fact("act.focus", () -> a.getCurrentFocus() + " " + a.hasWindowFocus());
    fact("act.menu", () -> { a.invalidateOptionsMenu(); a.closeOptionsMenu(); a.closeContextMenu(); return "done"; });
    fact("act.prefs", () -> { a.getPreferences(0).edit().putString("k", "v").commit(); return a.getSharedPreferences(a.getLocalClassName(), 0).getString("k", null); });
    fact("act.drawn", () -> { a.reportFullyDrawn(); return "reported"; });
    fact("act.anim", () -> { a.overridePendingTransition(0, 0); if (Build.VERSION.SDK_INT >= 34) a.overrideActivityTransition(Activity.OVERRIDE_TRANSITION_OPEN, 0, 0); return "set"; });
    fact("act.recents", () -> { if (Build.VERSION.SDK_INT >= 33) a.setRecentsScreenshotEnabled(true); return "set"; });
    fact("act.pip", () -> { a.setPictureInPictureParams(new PictureInPictureParams.Builder().setAspectRatio(new Rational(16, 9)).build()); return a.getPackageManager().hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE); });
    fact("act.pip.max", () -> a.getMaxNumPictureInPictureActions());
    fact("act.dump", () -> { StringWriter w = new StringWriter(); a.dump("", null, new PrintWriter(w, true), new String[0]); return w.toString().length() > 0; });
    fact("act.locktask", () -> a.getSystemService(ActivityManager.class).getLockTaskModeState());
    fact("act.finishResult", () -> { a.setResult(Activity.RESULT_OK, new Intent("r")); a.setResult(Activity.RESULT_CANCELED); return "set"; });
    fact("act.missing.action", () -> { a.startActivity(new Intent("no.such.ACTION")); return "started"; });
    fact("act.ifNeeded", () -> { Intent i = new Intent(a, Main.class).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP); return a.getIntent().getAction() + " " + i.filterEquals(a.getIntent()); });
    fact("act.matching", () -> a.startNextMatchingActivity(new Intent("no.such.ACTION")));
    fact("act.back", () -> a.getOnBackInvokedDispatcher() == a.getWindow().getOnBackInvokedDispatcher());
    fact("act.uithread", () -> { StringBuilder s = new StringBuilder(); a.runOnUiThread(() -> s.append("now")); return s; });
    fact("act.media", () -> { a.setMediaController(null); return a.getMediaController() + ""; });
    fact("act.search", () -> a.getSearchEvent() + "");
    fact("act.splash", () -> a.getSplashScreen() != null);
    fact("act.loaders", () -> a.getLoaderManager() != null);
    fact("act.content", () -> a.getContentScene() + "");
    fact("act.referrer", () -> a.getReferrer() + "");
    fact("act.cap", () -> a.isLaunchedFromBubble() + " " + (Build.VERSION.SDK_INT >= 34 ? a.getLaunchedFromUid() + a.getLaunchedFromPackage() : ""));
    fact("act.instance", () -> a.getLastNonConfigurationInstance() + "");
    fact("act.app", () -> (a.getApplication() == a.getApplicationContext()) + " " + (a.getBaseContext() != a));
    fact("act.drag", () -> { a.setFinishOnTouchOutside(false); a.setDefaultKeyMode(Activity.DEFAULT_KEYS_DISABLE); a.setProgressBarVisibility(false); return "set"; });
  }
}
