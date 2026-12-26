package dev.apksim;

import android.app.Application;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationChannelGroup;
import android.app.NotificationManager;
import android.app.NotificationManager.Policy;
import android.content.pm.PackageManager;
import android.os.Build;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowNotificationManager;

/**
 * NotificationManager answers for the app's own permissions: {@code areNotificationsEnabled} and {@code getImportance}
 * by the rule apksim shows notifications by ({@link Notifications#allowed}), {@code canUseFullScreenIntent} by
 * USE_FULL_SCREEN_INTENT, and a device's Do Not Disturb policy. Robolectric answers constants: enabled, yet importance
 * NONE (an app reads that as "blocked"), no full-screen intents, and a null policy. What a test sets on the shadow, or
 * the app through the API, wins.
 */
@Implements(NotificationManager.class)
public class ShadowSimNotificationManager extends ShadowNotificationManager {
  /** What a test set ({@code setNotificationsEnabled}, {@code setImportance}); null: the permission decides. */
  private static Boolean enabledSet;
  private static Integer importanceSet;

  /** Between tests (SimRunner.resetState, if this class was used). */
  static void resetSim() {
    enabledSet = null;
    importanceSet = null;
  }

  // An app's other processes have the same notifications and channels (--processes declared).

  @Implementation
  @Override
  protected void notify(String tag, int id, Notification notification) {
    if (AppProcesses.on) ProcessNotifications.change(ProcessNotifications.POST, tag, id, notification, () -> super.notify(tag, id, notification));
    else super.notify(tag, id, notification);
  }

  @Implementation
  @Override
  protected void cancel(String tag, int id) {
    if (AppProcesses.on) ProcessNotifications.change(ProcessNotifications.CANCEL, tag, id, null, () -> super.cancel(tag, id));
    else super.cancel(tag, id);
  }

  @Implementation
  @Override
  protected void cancelAll() {
    if (AppProcesses.on) ProcessNotifications.change(ProcessNotifications.CANCEL_ALL, null, 0, null, () -> super.cancelAll());
    else super.cancelAll();
  }

  @Implementation
  @Override
  protected void createNotificationChannel(NotificationChannel channel) {
    if (AppProcesses.on) ProcessNotifications.change(ProcessNotifications.CHANNEL, null, 0, channel, () -> super.createNotificationChannel(channel));
    else super.createNotificationChannel(channel);
  }

  @Implementation
  @Override
  protected void deleteNotificationChannel(String id) {
    if (AppProcesses.on) ProcessNotifications.change(ProcessNotifications.NO_CHANNEL, id, 0, null, () -> super.deleteNotificationChannel(id));
    else super.deleteNotificationChannel(id);
  }

  @Implementation
  @Override
  protected void createNotificationChannelGroup(NotificationChannelGroup group) {
    if (AppProcesses.on) ProcessNotifications.change(ProcessNotifications.GROUP, null, 0, group, () -> super.createNotificationChannelGroup(group));
    else super.createNotificationChannelGroup(group);
  }

  @Implementation
  @Override
  protected void deleteNotificationChannelGroup(String id) {
    if (AppProcesses.on) ProcessNotifications.change(ProcessNotifications.NO_GROUP, id, 0, null, () -> super.deleteNotificationChannelGroup(id));
    else super.deleteNotificationChannelGroup(id);
  }

  @Override
  public void setNotificationsEnabled(boolean enabled) {
    enabledSet = enabled;
    super.setNotificationsEnabled(enabled);
  }

  @Override
  public void setImportance(int importance) {
    importanceSet = importance;
    super.setImportance(importance);
  }

  @Implementation
  @Override
  protected boolean areNotificationsEnabled() {
    return enabledSet != null ? enabledSet : Notifications.allowed(RuntimeEnvironment.getApplication());
  }

  @Implementation
  @Override
  protected int getImportance() {
    if (importanceSet != null) return importanceSet;
    return areNotificationsEnabled() ? NotificationManager.IMPORTANCE_DEFAULT : NotificationManager.IMPORTANCE_NONE;
  }

  /** As NotificationManagerService: any app targeting below 29, else one holding the (install-time) permission, unless its app op is off. */
  @Implementation(minSdk = 34)
  protected boolean canUseFullScreenIntent() {
    Application app = RuntimeEnvironment.getApplication();
    if (app.getApplicationInfo().targetSdkVersion < Build.VERSION_CODES.Q) return true;
    if (app.checkSelfPermission("android.permission.USE_FULL_SCREEN_INTENT") != PackageManager.PERMISSION_GRANTED) return false;
    Integer op = AppOpModes.set(app, "android:use_full_screen_intent");
    return op == null || op == android.app.AppOpsManager.MODE_ALLOWED || op == android.app.AppOpsManager.MODE_DEFAULT;
  }

  @Implementation
  @Override
  protected void setInterruptionFilter(int interruptionFilter) {
    super.setInterruptionFilter(interruptionFilter);
    DeviceSettings.zenMode(RuntimeEnvironment.getApplication(), interruptionFilter);
  }

  @Implementation
  @Override
  protected Policy getNotificationPolicy() {
    Policy set = super.getNotificationPolicy();
    return set != null ? set : defaultPolicy();
  }

  @Implementation
  @Override
  protected Policy getConsolidatedNotificationPolicy() {
    Policy set = super.getConsolidatedNotificationPolicy();
    return set != null ? set : getNotificationPolicy();
  }

  /** A device's out of the box (API 37 emulator): alarms, media, starred people's calls and messages, repeat callers, priority conversations. */
  private static Policy defaultPolicy() {
    return new Policy(
        Policy.PRIORITY_CATEGORY_ALARMS | Policy.PRIORITY_CATEGORY_MEDIA | Policy.PRIORITY_CATEGORY_MESSAGES
            | Policy.PRIORITY_CATEGORY_CALLS | Policy.PRIORITY_CATEGORY_REPEAT_CALLERS | Policy.PRIORITY_CATEGORY_CONVERSATIONS,
        Policy.PRIORITY_SENDERS_STARRED, Policy.PRIORITY_SENDERS_STARRED,
        Policy.SUPPRESSED_EFFECT_SCREEN_OFF | Policy.SUPPRESSED_EFFECT_SCREEN_ON | Policy.SUPPRESSED_EFFECT_FULL_SCREEN_INTENT
            | Policy.SUPPRESSED_EFFECT_LIGHTS | Policy.SUPPRESSED_EFFECT_PEEK | Policy.SUPPRESSED_EFFECT_AMBIENT,
        Policy.CONVERSATION_SENDERS_IMPORTANT);
  }
}
