package dev.apksim.pushfixture;

import android.app.Activity;
import android.app.KeyguardManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.os.Bundle;
import android.util.Log;
import android.view.WindowManager;
import java.util.ArrayList;
import java.util.List;

/**
 * What a locked phone shows over its lock screen. {@code push kind=lock do=...} acts on the last one started, and {@code do=say} logs which
 * activities are started (*: resumed) and what KeyguardManager says; {@code do=order} logs the callbacks since the last {@code do}, but for onStop of
 * one that has finished, as that comes whenever the next one is up. Plain: it asks for nothing until told to. Its subclasses are as the manifest has them.
 */
public class LockActivity extends Activity {
  static final List<Activity> ALL = new ArrayList<>(), STARTED = new ArrayList<>(), RESUMED = new ArrayList<>();
  private static final StringBuilder ORDER = new StringBuilder("order:");

  /** In the manifest: showWhenLocked. */
  public static class Show extends LockActivity {}

  /** Translucent, and showWhenLocked. */
  public static class Clear extends LockActivity {}

  static void act(Context context, String what) {
    String order = ORDER.toString();
    ORDER.setLength("order:".length());
    Activity top = ALL.isEmpty() ? null : ALL.get(ALL.size() - 1);
    Context from = top != null ? top : context;
    switch (what) {
      case "plain" -> start(from, LockActivity.class);
      case "show" -> start(from, Show.class);
      case "clear" -> start(from, Clear.class);
      case "ask" -> top.startActivityForResult(new Intent(top, Show.class), 1);
      case "again" -> top.startActivity(new Intent(top, LockActivity.class).addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_SINGLE_TOP));
      case "order" -> Log.i("pushfixture", order);
      case "sent" -> {  // as an alarm's, which no activity asks for
        try {
          PendingIntent.getActivity(context, 9, new Intent(context, Show.class), PendingIntent.FLAG_IMMUTABLE).send();
        } catch (PendingIntent.CanceledException e) {
          Log.i("pushfixture", "sent " + e);
        }
      }
      case "set" -> top.setShowWhenLocked(true);
      case "unset" -> top.setShowWhenLocked(false);
      case "flag" -> top.getWindow().addFlags(WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED);
      case "unflag" -> top.getWindow().clearFlags(WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED);
      case "old" -> top.getWindow().addFlags(WindowManager.LayoutParams.FLAG_DISMISS_KEYGUARD);
      case "inherit" -> top.setInheritShowWhenLocked(true);
      case "recreate" -> top.recreate();
      case "finish" -> top.finish();
      case "dismiss", "below" -> context.getSystemService(KeyguardManager.class).requestDismissKeyguard(ALL.get(ALL.size() - (what.equals("below") ? 2 : 1)), new KeyguardManager.KeyguardDismissCallback() {
        @Override public void onDismissError() { Log.i("pushfixture", "dismiss error"); }
        @Override public void onDismissSucceeded() { Log.i("pushfixture", "dismiss succeeded"); }
        @Override public void onDismissCancelled() { Log.i("pushfixture", "dismiss cancelled"); }
      });
      default -> say(context);
    }
  }

  private static void start(Context from, Class<?> activity) {
    from.startActivity(new Intent(from, activity).addFlags(from instanceof Activity ? 0 : Intent.FLAG_ACTIVITY_NEW_TASK));
  }

  private static void say(Context context) {
    StringBuilder up = new StringBuilder("up:");
    for (Activity a : ALL) if (STARTED.contains(a)) up.append(' ').append(a.getClass().getSimpleName().replace("Activity", "")).append(RESUMED.contains(a) ? "*" : "");
    KeyguardManager guard = context.getSystemService(KeyguardManager.class);
    Log.i("pushfixture", up + "; locked " + guard.isKeyguardLocked() + " " + guard.inKeyguardRestrictedInputMode() + " " + guard.isDeviceLocked()
        + "; importance " + PushReceiver.importance(context));
  }

  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    ALL.add(this);
  }

  @Override
  protected void onRestart() {
    super.onRestart();
    ORDER.append(" restart");
  }

  @Override
  protected void onNewIntent(Intent intent) {
    super.onNewIntent(intent);
    ORDER.append(" intent");
  }

  @Override
  protected void onActivityResult(int request, int result, Intent data) {
    super.onActivityResult(request, result, data);
    ORDER.append(" result");
  }

  @Override
  protected void onStart() {
    super.onStart();
    ORDER.append(" start");
    STARTED.add(this);
  }

  @Override
  protected void onResume() {
    super.onResume();
    ORDER.append(" resume");
    RESUMED.add(this);
  }

  @Override
  protected void onPause() {
    RESUMED.remove(this);
    ORDER.append(" pause");
    super.onPause();
  }

  @Override
  protected void onStop() {
    STARTED.remove(this);
    if (!isFinishing()) ORDER.append(" stop");
    super.onStop();
  }

  @Override
  protected void onDestroy() {
    ALL.remove(this);
    super.onDestroy();
  }
}
