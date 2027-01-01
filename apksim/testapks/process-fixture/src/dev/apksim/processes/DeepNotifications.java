package dev.apksim.processes;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.os.ParcelFileDescriptor;

/** One local-only post and several individually valid posts exceeding one Binder frame together. */
public class DeepNotifications extends Deep {
  private void post(NotificationManager manager, int id, int mb) {
    Notification post = new Notification.Builder(this, "big").setSmallIcon(android.R.drawable.ic_media_play)
        .setContentTitle("post").build();
    post.extras.putByteArray("payload", new byte[mb << 20]);
    manager.notify(id, post);
  }

  static String replace(Context context) {
    NotificationManager manager = context.getSystemService(NotificationManager.class);
    Intent intent = new Intent(context, MainActivity.class).putExtra("large", new byte[17 << 20]);
    PendingIntent action = PendingIntent.getActivity(context, 1, intent, PendingIntent.FLAG_IMMUTABLE);
    manager.notify(5, new Notification.Builder(context, "big").setSmallIcon(android.R.drawable.ic_media_play)
        .setContentTitle("local").setContentIntent(action).build());
    // A later send through the same queue tells the test when the replacement was processed.
    manager.notify(6, new Notification.Builder(context, "big").setSmallIcon(android.R.drawable.ic_media_play)
        .setContentTitle("sent").build());
    return RemoteService.notifications(context);
  }

  private String await(IRemote peer, String expected) throws Exception {
    String posts = "";
    for (int i = 0; i < 160; i++) {
      posts = peer == null ? RemoteService.notifications(this) : peer.ask("notifications");
      if (expected.equals(posts)) break;
      Thread.sleep(50);
    }
    return posts;
  }

  @Override void checks() throws Exception {
    NotificationManager manager = getSystemService(NotificationManager.class);
    manager.createNotificationChannel(new NotificationChannel("big", "Big", NotificationManager.IMPORTANCE_LOW));
    ParcelFileDescriptor[] ends = ParcelFileDescriptor.createPipe();
    try (ParcelFileDescriptor reader = ends[0]; ParcelFileDescriptor writer = ends[1]) {
      Notification stale = new Notification.Builder(this, "big").setSmallIcon(android.R.drawable.ic_media_play)
          .setContentTitle("stale").build();
      stale.extras.putParcelable("writer", writer);
      manager.notify(0, stale);
    }
    post(manager, 1, 0);
    post(manager, 1, 9);
    for (int id = 2; id <= 4; id++) post(manager, id, 6);
    same("oversized replacement is still visible locally", "[0 stale, 1 post, 2 post, 3 post, 4 post]",
        () -> RemoteService.notifications(this));
    Link link = new Link();
    bindService(new Intent(this, ThirdService.class), link, BIND_AUTO_CREATE);
    IRemote third = IRemote.Stub.asInterface(link.binder());
    same("a late process skips the closed pipe and gets all eligible posts across frames", "[2 post, 3 post, 4 post]",
        () -> third.ask("notifications at start"));
    manager.cancelAll();
    post(manager, 5, 0);
    same("child receives original", "[5 post]", () -> await(third, "[5 post]"));
    same("large nested intent stays local", "[5 local, 6 sent]", () -> third.ask("large content intent"));
    same("peers forget old version", "[6 sent]", () -> await(null, "[6 sent]"));
    post(manager, 5, 0);
    same("next update reaches child", "[5 post, 6 sent]", () -> await(third, "[5 post, 6 sent]"));
  }
}
