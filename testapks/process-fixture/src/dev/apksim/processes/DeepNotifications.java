package dev.apksim.processes;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.content.Intent;

/** One local-only post and several individually valid posts exceeding one Binder frame together. */
public class DeepNotifications extends Deep {
  private void post(NotificationManager manager, int id, int mb) {
    Notification post = new Notification.Builder(this, "big").setSmallIcon(android.R.drawable.ic_media_play)
        .setContentTitle("post").build();
    post.extras.putByteArray("payload", new byte[mb << 20]);
    manager.notify(id, post);
  }

  @Override void checks() throws Exception {
    NotificationManager manager = getSystemService(NotificationManager.class);
    manager.createNotificationChannel(new NotificationChannel("big", "Big", NotificationManager.IMPORTANCE_LOW));
    post(manager, 1, 0);
    post(manager, 1, 9);
    for (int id = 2; id <= 4; id++) post(manager, id, 6);
    same("oversized replacement is still visible locally", "[1 post, 2 post, 3 post, 4 post]",
        () -> RemoteService.notifications(this));
    Link link = new Link();
    bindService(new Intent(this, ThirdService.class), link, BIND_AUTO_CREATE);
    IRemote third = IRemote.Stub.asInterface(link.binder());
    same("a late process gets all eligible posts across frames", "[2 post, 3 post, 4 post]",
        () -> third.ask("notifications at start"));
  }
}
