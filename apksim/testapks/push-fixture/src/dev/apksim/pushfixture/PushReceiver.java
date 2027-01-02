package dev.apksim.pushfixture;

import android.app.ActivityManager;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.os.Process;
import android.util.Log;

/**
 * Takes a push as a push library does: asks on a worker thread how important the process is, logs it, and posts a
 * notification whose tap starts what the push's {@code kind} names: activity, broadcast,
 * service, main (the app's singleTask activity), ask (the same, which starts one for a result then), stack (one of another
 * task, and over it one that ends its own task), elsewhere (another app's) or cancelled (one that is cancelled then). Its button always starts the activity.
 * Kind lock is {@link LockActivity}'s.
 */
public class PushReceiver extends BroadcastReceiver {
  @Override
  public void onReceive(Context context, Intent push) {
    String kind = push.getStringExtra("kind");
    if (kind.equals("lock")) {
      LockActivity.act(context, push.getStringExtra("do"));
      return;
    }
    PendingResult result = goAsync();
    new Thread(() -> {
      Log.i("pushfixture", "push " + kind + " importance " + importance(context));
      NotificationManager manager = context.getSystemService(NotificationManager.class);
      manager.createNotificationChannel(new NotificationChannel("push", "Push", NotificationManager.IMPORTANCE_DEFAULT));
      Intent opened = new Intent(context, OpenedActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
      PendingIntent tap = kind.equals("broadcast") ? PendingIntent.getBroadcast(context, 1, new Intent(context, TapReceiver.class), PendingIntent.FLAG_IMMUTABLE)
          : kind.equals("service") ? PendingIntent.getService(context, 2, new Intent(context, TapService.class), PendingIntent.FLAG_IMMUTABLE)
          : kind.equals("main") || kind.equals("ask") ? PendingIntent.getActivity(context, kind.equals("main") ? 6 : 8, new Intent(context, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP).putExtra("kind", kind), PendingIntent.FLAG_IMMUTABLE)
          : kind.equals("stack") ? PendingIntent.getActivities(context, 7, new Intent[] {new Intent(context, AsideActivity.class),
              new Intent(context, OpenedActivity.class).putExtra("kind", "stack")}, PendingIntent.FLAG_IMMUTABLE)
          : kind.equals("elsewhere") ? PendingIntent.getActivity(context, 5, new Intent().setClassName("other.app", "other.app.Main"), PendingIntent.FLAG_IMMUTABLE)
          : kind.equals("cancelled") ? PendingIntent.getActivity(context, 9, opened, PendingIntent.FLAG_IMMUTABLE)
          : PendingIntent.getActivity(context, 3, new Intent(opened).putExtra("kind", "tap"), PendingIntent.FLAG_IMMUTABLE);
      PendingIntent button = PendingIntent.getActivity(context, 4, new Intent(opened).putExtra("kind", "button"), PendingIntent.FLAG_IMMUTABLE);
      manager.notify(kind, 1, new Notification.Builder(context, "push").setSmallIcon(android.R.drawable.ic_dialog_info)
          .setContentTitle("Push").setContentText(kind).setContentIntent(tap).setAutoCancel(true)
          .addAction(new Notification.Action.Builder(null, "Open", button).build()).build());
      if (kind.equals("cancelled")) tap.cancel();
      result.finish();
    }).start();
  }

  /** Both of ActivityManager's answers, as one number when they agree. */
  static String importance(Context context) {
    ActivityManager.RunningAppProcessInfo mine = new ActivityManager.RunningAppProcessInfo();
    ActivityManager.getMyMemoryState(mine);
    for (ActivityManager.RunningAppProcessInfo p : context.getSystemService(ActivityManager.class).getRunningAppProcesses()) {
      if (p.pid == Process.myPid()) return p.importance == mine.importance ? "" + p.importance : p.importance + "/" + mine.importance;
    }
    return "none";
  }
}
