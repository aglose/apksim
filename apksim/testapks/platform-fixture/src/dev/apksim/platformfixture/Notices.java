package dev.apksim.platformfixture;

import static dev.apksim.platformfixture.Facts.fact;

import android.app.*;
import android.content.Context;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.drawable.Icon;
import android.net.Uri;
import android.os.Bundle;
import android.os.Parcel;
import android.service.notification.StatusBarNotification;
import android.util.Log;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.TreeSet;

final class Notices {
  private Notices() {}

  private static String extras(Bundle b) {
    StringBuilder out = new StringBuilder();
    for (String key : new TreeSet<>(b.keySet())) {
      Object value = b.get(key);
      if (key.equals("android.appInfo")) value = "app";
      if (value instanceof Object[]) value = value.getClass().getComponentType().getSimpleName() + Array.length(value) + (value instanceof CharSequence[] ? Arrays.toString((Object[]) value) : "");
      else if (value instanceof Bundle) value = "bundle";
      else if (value != null && !(value instanceof CharSequence || value instanceof Number || value instanceof Boolean)) value = value.getClass().getSimpleName();
      out.append(key.replace("android.", "")).append('=').append(value).append(' ');
    }
    return out.toString().trim();
  }
  private static final class Array { static int length(Object a) { return ((Object[]) a).length; } }

  private static Notification round(Notification n) {
    Parcel p = Parcel.obtain();
    n.writeToParcel(p, 0);
    p.setDataPosition(0);
    Notification out = Notification.CREATOR.createFromParcel(p);
    p.recycle();
    return out;
  }

  static void run(Context context) {
    NotificationManager m = context.getSystemService(NotificationManager.class);
    PendingIntent open = PendingIntent.getActivity(context, 1, new Intent(context, Main.class), PendingIntent.FLAG_IMMUTABLE);
    fact("channel", () -> {
      NotificationChannel c = new NotificationChannel("news", "News", NotificationManager.IMPORTANCE_DEFAULT);
      return c.getId() + c.getName() + c.getImportance() + " " + c.getSound() + " " + c.shouldVibrate() + c.shouldShowLights() + c.canShowBadge() + c.canBypassDnd() + c.getLockscreenVisibility() + c.canBubble()
          + c.getLightColor() + c.getDescription() + c.getGroup() + c.isConversation() + c.hasUserSetImportance() + (c.getAudioAttributes().getUsage() == 5) + (c.getVibrationPattern() == null);
    });
    fact("channel.change", () -> {
      NotificationChannel c = new NotificationChannel("x", "X", 4);
      c.setVibrationPattern(new long[]{0, 5}); c.setSound(null, null); c.setBypassDnd(true);
      c.setLightColor(Color.RED); c.enableLights(true);
      Parcel p = Parcel.obtain(); c.writeToParcel(p, 0); p.setDataPosition(0);
      NotificationChannel copy = NotificationChannel.CREATOR.createFromParcel(p);
      return c.shouldVibrate() + " " + c.getSound() + c.equals(copy) + (c.hashCode() == copy.hashCode()) + Arrays.toString(copy.getVibrationPattern()) + copy.getLightColor();
    });
    fact("channels", () -> {
      m.createNotificationChannelGroup(new NotificationChannelGroup("g", "Group"));
      NotificationChannel c = new NotificationChannel("news", "News", 3); c.setGroup("g"); c.setDescription("first");
      m.createNotificationChannels(Arrays.asList(c, new NotificationChannel("quiet", "Quiet", 2)));
      NotificationChannel again = new NotificationChannel("news", "Renamed", 5);
      m.createNotificationChannel(again);
      NotificationChannel now = m.getNotificationChannel("news");
      return now.getName() + " " + now.getImportance() + now.getDescription() + now.getGroup() + m.getNotificationChannels().size() + (m.getNotificationChannel("none") == null)
          + m.getNotificationChannelGroup("g").getChannels().size() + m.getNotificationChannelGroups().size();
    });
    fact("channel.noGroup", () -> { NotificationChannel c = new NotificationChannel("bad", "Bad", 3); c.setGroup("none"); m.createNotificationChannel(c); return "made"; });
    fact("build.plain", () -> {
      Notification n = new Notification.Builder(context, "news").setSmallIcon(android.R.drawable.ic_dialog_info).setContentTitle("Title").setContentText("Text")
          .setAutoCancel(true).setOngoing(true).setNumber(3).setColor(0x123456).setWhen(5).setShowWhen(true).setCategory(Notification.CATEGORY_MESSAGE).setContentIntent(open).build();
      return n.getChannelId() + " " + n.flags + " " + n.number + " " + Integer.toHexString(n.color) + " " + n.when + n.category + n.priority + n.visibility + n.defaults + (n.contentIntent == open)
          + (n.icon == android.R.drawable.ic_dialog_info) + (n.actions == null) + n.getGroup() + n.getTimeoutAfter() + n.getBadgeIconType() + n.getGroupAlertBehavior() + n.audioStreamType + " | " + extras(n.extras);
    });
    fact("build.more", () -> {
      Bundle more = new Bundle(); more.putString("mine", "yes");
      Notification n = new Notification.Builder(context, "news").setSmallIcon(17301659).setProgress(100, 40, false).setSubText("sub").setTicker("tick").setGroup("k").setGroupSummary(true).setSortKey("a")
          .addExtras(more).setUsesChronometer(true).setDefaults(Notification.DEFAULT_ALL).setVibrate(new long[]{1, 2}).setLights(1, 2, 3).setTimeoutAfter(9000).setOnlyAlertOnce(true).setLocalOnly(true).setVisibility(1).setPriority(2)
          .addPerson(new Person.Builder().setName("Ann").setKey("a").build()).build();
      return n.flags + " " + n.getGroup() + n.getSortKey() + n.tickerText + n.defaults + n.ledARGB + n.ledOnMS + n.ledOffMS + n.getTimeoutAfter() + n.visibility + n.priority + " | " + extras(n.extras);
    });
    fact("build.actions", () -> {
      RemoteInput input = new RemoteInput.Builder("reply").setLabel("Reply").setChoices(new CharSequence[]{"yes", "no"}).build();
      RemoteInput data = new RemoteInput.Builder("data").setAllowFreeFormInput(false).setAllowDataType("image/png", true).build();
      Notification.Action a = new Notification.Action.Builder(Icon.createWithResource(context, 17301659), "Answer", open).addRemoteInput(input).addRemoteInput(data)
          .setSemanticAction(1).setAllowGeneratedReplies(false).setAuthenticationRequired(true).build();
      Notification n = round(new Notification.Builder(context, "news").setSmallIcon(17301659).addAction(a).addAction(0, "Plain", null).build());
      Notification.Action b = n.actions[0];
      return n.actions.length + " " + b.title + b.icon + b.getRemoteInputs().length + b.getRemoteInputs()[0].getLabel() + b.getRemoteInputs()[0].getChoices()[1] + b.getDataOnlyRemoteInputs().length + b.getSemanticAction() + b.getAllowGeneratedReplies()
          + b.isAuthenticationRequired() + b.isContextual() + (n.actions[1].getIcon() == null) + n.actions[1].getAllowGeneratedReplies() + (n.findRemoteInputActionPair(true).second == b) + data.isDataOnly();
    });
    fact("style.bigText", () -> extras(round(new Notification.Builder(context, "news").setSmallIcon(17301659).setContentTitle("t").setStyle(new Notification.BigTextStyle().bigText("big").setBigContentTitle("bt").setSummaryText("sum")).build()).extras));
    fact("style.inbox", () -> extras(new Notification.Builder(context, "news").setSmallIcon(17301659).setStyle(new Notification.InboxStyle().addLine("1").addLine("2")).build().extras));
    fact("style.picture", () -> extras(new Notification.Builder(context, "news").setSmallIcon(17301659).setStyle(new Notification.BigPictureStyle().bigPicture(Icon.createWithResource(context, 17301659)).setContentDescription("cd")).build().extras));
    fact("style.media", () -> extras(new Notification.Builder(context, "news").setSmallIcon(17301659).setStyle(new Notification.MediaStyle().setShowActionsInCompactView(0, 1)).build().extras));
    Person me = new Person.Builder().setName("Me").build(), ann = new Person.Builder().setName("Ann").setUri("tel:1").setBot(true).setImportant(true).build();
    fact("person", () -> { Parcel p = Parcel.obtain(); ann.writeToParcel(p, 0); p.setDataPosition(0); Person q = Person.CREATOR.createFromParcel(p); return q.equals(ann) + " " + (q.hashCode() == ann.hashCode()) + q.getName() + q.getUri() + q.isBot() + q.isImportant() + q.getKey() + q.toBuilder().setBot(false).build().equals(ann); });
    fact("style.messaging", () -> {
      Notification.MessagingStyle s = new Notification.MessagingStyle(me).addMessage("hi", 1, ann).addMessage(new Notification.MessagingStyle.Message("pic", 2, ann).setData("image/png", Uri.parse("content://x/1"))).addMessage("mine", 3, (Person) null)
          .setConversationTitle("Club").setGroupConversation(true);
      Notification n = round(new Notification.Builder(context, "news").setSmallIcon(17301659).setStyle(s).build());
      List<Notification.MessagingStyle.Message> all = Notification.MessagingStyle.Message.getMessagesFromBundleArray(n.extras.getParcelableArray(Notification.EXTRA_MESSAGES));
      return extras(n.extras) + " | " + all.size() + all.get(0).getSenderPerson().getName() + all.get(1).getDataUri() + all.get(2).getSenderPerson() + s.isGroupConversation();
    });
    fact("style.recover", () -> {
      Notification n = new Notification.Builder(context, "news").setSmallIcon(17301659).setContentTitle("t").setStyle(new Notification.InboxStyle().addLine("1")).addAction(0, "A", null).build();
      Notification.Builder b = Notification.Builder.recoverBuilder(context, n).setContentTitle("again");
      Notification r = b.build();
      return b.getStyle().getClass().getSimpleName() + r.actions.length + extras(r.extras);
    });
    fact("remoteInput", () -> {
      Intent answer = new Intent("answer");
      RemoteInput input = new RemoteInput.Builder("reply").build();
      Bundle b = new Bundle(); b.putCharSequence("reply", "words"); b.putCharSequence("other", "no");
      RemoteInput.addResultsToIntent(new RemoteInput[]{input}, answer, b);
      return RemoteInput.getResultsFromIntent(answer).getCharSequence("reply") + " " + RemoteInput.getResultsFromIntent(answer).size() + RemoteInput.getResultsSource(answer) + (RemoteInput.getResultsFromIntent(new Intent()) == null);
    });
    fact("notify.noIcon", () -> { m.notify(1, new Notification.Builder(context, "news").setContentTitle("x").build()); return "posted"; });
    fact("notify", () -> posts(context));
    fact("icon", () -> {
      Icon r = Icon.createWithResource(context, 17301659), u = Icon.createWithContentUri("content://a/b").setTint(0xff00ff00);
      android.graphics.Bitmap bits = android.graphics.Bitmap.createBitmap(3, 2, android.graphics.Bitmap.Config.ARGB_8888);
      Icon b = Icon.createWithBitmap(bits);
      return r + " " + r.getType() + r.getResPackage() + " " + u + u.getUri() + " " + b + b.loadDrawable(context).getClass().getSimpleName();
    });
    fact("icon.wrong", () -> Icon.createWithContentUri("content://a/b").getResId());
    fact("vibration", () -> android.os.VibrationEffect.createWaveform(new long[]{0, 5}, -1).equals(android.os.VibrationEffect.createWaveform(new long[]{0, 5}, new int[]{0, -1}, -1)) + " " + android.os.VibrationAttributes.createForUsage(18));
    fact("vibration.bad", () -> android.os.VibrationEffect.createWaveform(new long[]{0, 5}, 2));
    fact("vibration.amplitude", () -> android.os.VibrationEffect.createOneShot(5, 300));
    fact("notify.settings", () -> m.getCurrentInterruptionFilter() + " " + m.isNotificationPolicyAccessGranted() + m.getImportance());
    fact("notification.text", () -> new Notification.Builder(context, "news").setSmallIcon(17301659).setCategory("msg").setGroup("g").setColor(1).setAutoCancel(true).setVibrate(new long[]{1, 2}).build());
  }

  /** Also called by the engine's own test, which grants the permission first. */
  static String posts(Context context) {
    NotificationManager m = context.getSystemService(NotificationManager.class);
    if (!m.areNotificationsEnabled()) return "off";
    m.notify(7, new Notification.Builder(context, "news").setSmallIcon(17301659).setContentTitle("seven").build());
    m.notify("t", 7, new Notification.Builder(context, "quiet").setSmallIcon(17301659).setContentTitle("tagged").setGroup("grp").build());
    m.notify(8, new Notification.Builder(context, "missing").setSmallIcon(17301659).build());
    StringBuilder out = new StringBuilder();
    for (StatusBarNotification n : m.getActiveNotifications()) out.append(n.getId()).append(n.getTag()).append(n.getNotification().extras.getString("android.title")).append(n.isOngoing()).append(n.isClearable()).append(n.isGroup()).append(n.getKey().replaceAll("[0-9]{5,}", "uid")).append(' ');
    m.cancel(7);
    out.append(m.getActiveNotifications().length);
    m.deleteNotificationChannel("quiet");
    return out.append(m.getActiveNotifications().length).append(m.getNotificationChannels().size()).toString();
  }
}
