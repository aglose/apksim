package dev.apksim.portable;

import com.google.firebase.messaging.FirebaseMessagingService;
import com.google.firebase.messaging.RemoteMessage;

public final class Messages extends FirebaseMessagingService {
  @Override public void onMessageReceived(RemoteMessage message) {
    if ("apksim".equals(message.getFrom()) && message.getMessageId() != null && message.getSentTime() > 0) {
      MainActivity.show("FCM " + message.getData().get("sample"));
    }
  }
}
