package android.app;

import android.content.ComponentName;
import android.content.Context;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.Parcel;
import android.os.Parcelable;
import android.os.Process;
import android.service.notification.Condition;
import android.service.notification.StatusBarNotification;
import android.util.Log;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;

/**
 * The app's notifications and channels, kept in the process: nothing reaches the host's notification centre, and no
 * sound is played. The status bar's rules are kept, such as a permission, a known channel and a small icon.
 */
public class NotificationManager {
  public static final String ACTION_APP_BLOCK_STATE_CHANGED = "android.app.action.APP_BLOCK_STATE_CHANGED",
      ACTION_AUTOMATIC_ZEN_RULE = "android.app.action.AUTOMATIC_ZEN_RULE",
      ACTION_AUTOMATIC_ZEN_RULE_STATUS_CHANGED = "android.app.action.AUTOMATIC_ZEN_RULE_STATUS_CHANGED",
      ACTION_CONSOLIDATED_NOTIFICATION_POLICY_CHANGED = "android.app.action.CONSOLIDATED_NOTIFICATION_POLICY_CHANGED",
      ACTION_INTERRUPTION_FILTER_CHANGED = "android.app.action.INTERRUPTION_FILTER_CHANGED",
      ACTION_NOTIFICATION_CHANNEL_BLOCK_STATE_CHANGED = "android.app.action.NOTIFICATION_CHANNEL_BLOCK_STATE_CHANGED",
      ACTION_NOTIFICATION_CHANNEL_GROUP_BLOCK_STATE_CHANGED = "android.app.action.NOTIFICATION_CHANNEL_GROUP_BLOCK_STATE_CHANGED",
      ACTION_NOTIFICATION_POLICY_ACCESS_GRANTED_CHANGED = "android.app.action.NOTIFICATION_POLICY_ACCESS_GRANTED_CHANGED",
      ACTION_NOTIFICATION_POLICY_CHANGED = "android.app.action.NOTIFICATION_POLICY_CHANGED",
      EXTRA_AUTOMATIC_RULE_ID = "android.app.extra.AUTOMATIC_RULE_ID",
      EXTRA_AUTOMATIC_ZEN_RULE_ID = "android.app.extra.AUTOMATIC_ZEN_RULE_ID",
      EXTRA_AUTOMATIC_ZEN_RULE_STATUS = "android.app.extra.AUTOMATIC_ZEN_RULE_STATUS",
      EXTRA_BLOCKED_STATE = "android.app.extra.BLOCKED_STATE",
      EXTRA_NOTIFICATION_CHANNEL_GROUP_ID = "android.app.extra.NOTIFICATION_CHANNEL_GROUP_ID",
      EXTRA_NOTIFICATION_CHANNEL_ID = "android.app.extra.NOTIFICATION_CHANNEL_ID",
      EXTRA_NOTIFICATION_POLICY = "android.app.extra.NOTIFICATION_POLICY",
      META_DATA_AUTOMATIC_RULE_TYPE = "android.service.zen.automatic.ruleType",
      META_DATA_RULE_INSTANCE_LIMIT = "android.service.zen.automatic.ruleInstanceLimit";
  public static final int AUTOMATIC_RULE_STATUS_ACTIVATED = 4, AUTOMATIC_RULE_STATUS_DEACTIVATED = 5,
      AUTOMATIC_RULE_STATUS_DISABLED = 2, AUTOMATIC_RULE_STATUS_ENABLED = 1, AUTOMATIC_RULE_STATUS_REMOVED = 3,
      AUTOMATIC_RULE_STATUS_UNKNOWN = -1, BUBBLE_PREFERENCE_ALL = 1, BUBBLE_PREFERENCE_NONE = 0,
      BUBBLE_PREFERENCE_SELECTED = 2, IMPORTANCE_DEFAULT = 3, IMPORTANCE_HIGH = 4, IMPORTANCE_LOW = 2,
      IMPORTANCE_MAX = 5, IMPORTANCE_MIN = 1, IMPORTANCE_NONE = 0, IMPORTANCE_UNSPECIFIED = -1000,
      INTERRUPTION_FILTER_ALARMS = 4, INTERRUPTION_FILTER_ALL = 1, INTERRUPTION_FILTER_NONE = 3,
      INTERRUPTION_FILTER_PRIORITY = 2, INTERRUPTION_FILTER_UNKNOWN = 0;
  static final int VISIBILITY_NO_OVERRIDE = -1000;
  private static final String TAG = "NotificationService";
  private static final int MOST = 50; // of one app
  private static final Map<String, StatusBarNotification> POSTED = new LinkedHashMap<>();
  private static final Map<String, NotificationChannel> CHANNELS = new LinkedHashMap<>(), DELETED = new LinkedHashMap<>();
  private static final Map<String, NotificationChannelGroup> GROUPS = new LinkedHashMap<>();
  private static Handler timeouts;

  private final Context context;
  NotificationManager(Context context) { this.context = context; }

  private static String key(String tag, int id) { return id + "|" + tag; }

  // Posting

  public void notify(int id, Notification notification) { notify(null, id, notification); }
  public void notify(String tag, int id, Notification n) {
    if (n.getSmallIcon() == null && n.icon == 0) throw new IllegalArgumentException("Invalid notification (no valid small icon): " + n);
    if (!areNotificationsEnabled()) return;
    if (context.getApplicationInfo().targetSdkVersion >= Build.VERSION_CODES.O) {
      synchronized (POSTED) {
        NotificationChannel channel = n.getChannelId() == null ? null : CHANNELS.get(n.getChannelId());
        if (channel == null) {
          Log.e(TAG, "No Channel found for pkg=" + context.getPackageName() + ", channelId=" + n.getChannelId() + ", id=" + id + ", tag=" + tag + ", notification=" + n);
          return;
        }
        if (channel.getImportance() == IMPORTANCE_NONE) return;
      }
    }
    Notification copy = n.clone();
    synchronized (POSTED) {
      StatusBarNotification before = POSTED.get(key(tag, id));
      // Only its service makes a notification a foreground one, and it stays so.
      copy.flag(Notification.FLAG_FOREGROUND_SERVICE, before != null && (before.getNotification().flags & Notification.FLAG_FOREGROUND_SERVICE) != 0);
      if (before == null && POSTED.size() >= MOST) {
        Log.e(TAG, "Package has already posted or enqueued " + MOST + " notifications.  Not showing more.  package=" + context.getPackageName());
        return;
      }
    }
    post(tag, id, copy);
  }
  private void post(String tag, int id, Notification n) {
    StatusBarNotification posted = new StatusBarNotification(context.getPackageName(), context.getPackageName(), id, tag, Process.myUid(), Process.myPid(), 0, n,
        Process.myUserHandle(), System.currentTimeMillis());
    synchronized (POSTED) { POSTED.put(key(tag, id), posted); }
    sync(1, key(tag, id), posted, null, null);
    if (n.getTimeoutAfter() > 0) {
      synchronized (NotificationManager.class) { if (timeouts == null) timeouts = new Handler(Looper.getMainLooper()); }
      timeouts.postDelayed(() -> {
        boolean removed;
        synchronized (POSTED) { removed = POSTED.remove(key(tag, id), posted); }
        if (removed) sync(2, key(tag, id), null, null, null);
      }, n.getTimeoutAfter());
    }
  }
  public void notifyAsPackage(String pkg, String tag, int id, Notification n) {
    if (!canNotifyAsPackage(pkg)) throw new SecurityException("Caller cannot post notifications as " + pkg);
    notify(tag, id, n);
  }

  /** A foreground service's notification (Services). Null takes it down, unless the service leaves it there. */
  void foreground(int id, Notification n) {
    if (n == null) {
      boolean removed;
      synchronized (POSTED) { removed = POSTED.remove(key(null, id)) != null; }
      if (removed) sync(2, key(null, id), null, null, null);
      return;
    }
    n.flag(Notification.FLAG_FOREGROUND_SERVICE | Notification.FLAG_NO_CLEAR, true);
    if (areNotificationsEnabled()) post(null, id, n.clone());
  }
  void detach(int id) {
    StatusBarNotification updated = null;
    synchronized (POSTED) {
      StatusBarNotification n = POSTED.get(key(null, id));
      if (n != null) {
        n.getNotification().flag(Notification.FLAG_FOREGROUND_SERVICE | Notification.FLAG_NO_CLEAR, false);
        updated = n.clone();
      }
    }
    if (updated != null) sync(1, key(null, id), updated, null, null);
  }

  public void cancel(int id) { cancel(null, id); }
  public void cancel(String tag, int id) {
    boolean allowed;
    synchronized (POSTED) {
      StatusBarNotification n = POSTED.get(key(tag, id));
      allowed = n == null || (n.getNotification().flags & Notification.FLAG_FOREGROUND_SERVICE) == 0;
      if (n != null && allowed) POSTED.remove(key(tag, id));
    }
    if (allowed) sync(2, key(tag, id), null, null, null);
  }
  public void cancelAsPackage(String pkg, String tag, int id) { if (canNotifyAsPackage(pkg)) cancel(tag, id); }
  public void cancelAll() {
    synchronized (POSTED) { POSTED.values().removeIf(n -> (n.getNotification().flags & Notification.FLAG_FOREGROUND_SERVICE) == 0); }
    sync(3, "", null, null, null);
  }
  public StatusBarNotification[] getActiveNotifications() {
    synchronized (POSTED) {
      StatusBarNotification[] out = new StatusBarNotification[POSTED.size()];
      int i = 0;
      for (StatusBarNotification n : POSTED.values()) out[i++] = n.clone();
      return out;
    }
  }

  // Channels

  public void createNotificationChannel(NotificationChannel channel) {
    ArrayList<NotificationChannel> one = new ArrayList<>();
    one.add(channel);
    createNotificationChannels(one);
  }
  public void createNotificationChannels(List<NotificationChannel> all) {
    List<NotificationChannel> changed = new ArrayList<>();
    synchronized (POSTED) {
      for (NotificationChannel c : all) {
        Objects.requireNonNull(c, "channel in list is null");
        Objects.requireNonNull(c.getId(), "channel id");
        if (c.getImportance() < IMPORTANCE_NONE || c.getImportance() > IMPORTANCE_MAX) throw new IllegalArgumentException("Invalid importance level");
        if (c.getName() == null || c.getName().length() == 0) throw new IllegalArgumentException("Channel name must not be empty");
        if (c.getGroup() != null && !GROUPS.containsKey(c.getGroup())) throw new IllegalArgumentException("NotificationChannelGroup doesn't exist");
        NotificationChannel known = CHANNELS.get(c.getId()), old = known != null ? known : DELETED.remove(c.getId());
        if (old != null) {
          old.again(c);
          if (known == null) CHANNELS.put(c.getId(), old); // a deleted channel comes back with the settings it had
          changed.add(old.copy());
          continue;
        }
        if (NotificationChannel.DEFAULT_CHANNEL_ID.equals(c.getId())) throw new IllegalArgumentException("Reserved id");
        NotificationChannel made = c.copy();
        made.noDnd();
        CHANNELS.put(c.getId(), made);
        changed.add(made.copy());
      }
    }
    for (NotificationChannel c : changed) sync(4, c.getId(), null, c, null);
  }
  public NotificationChannel getNotificationChannel(String id) {
    synchronized (POSTED) { return CHANNELS.containsKey(id) ? CHANNELS.get(id).copy() : null; }
  }
  public NotificationChannel getNotificationChannel(String id, String conversation) {
    if (conversation == null || id == null) return getNotificationChannel(id);
    synchronized (POSTED) {
      for (NotificationChannel c : CHANNELS.values()) if (id.equals(c.getParentChannelId()) && conversation.equals(c.getConversationId())) return c.copy();
    }
    return getNotificationChannel(id);
  }
  public List<NotificationChannel> getNotificationChannels() {
    synchronized (POSTED) {
      List<NotificationChannel> out = new ArrayList<>();
      for (NotificationChannel c : CHANNELS.values()) out.add(c.copy());
      return out;
    }
  }
  private static void checkDeletion(String id) {
    if (NotificationChannel.DEFAULT_CHANNEL_ID.equals(id)) throw new IllegalArgumentException("Cannot delete default channel");
    for (StatusBarNotification n : POSTED.values())
      if (id != null && id.equals(n.getNotification().getChannelId()) && (n.getNotification().flags & Notification.FLAG_FOREGROUND_SERVICE) != 0)
        throw new SecurityException("Not allowed to delete channel " + id + " with a foreground service");
  }
  public void deleteNotificationChannel(String id) {
    boolean removed;
    synchronized (POSTED) {
      checkDeletion(id);
      NotificationChannel gone = CHANNELS.remove(id);
      if (gone == null) return;
      DELETED.put(id, gone);
      POSTED.values().removeIf(n -> id.equals(n.getNotification().getChannelId()));
      removed = true;
    }
    if (removed) sync(5, id, null, null, null);
  }
  public void createNotificationChannelGroup(NotificationChannelGroup group) {
    NotificationChannelGroup copy;
    synchronized (POSTED) {
      Objects.requireNonNull(group.getId(), "group id");
      if (group.getName() == null || group.getName().length() == 0) throw new IllegalArgumentException("group.getName() can't be empty");
      copy = group.clone();
      GROUPS.put(group.getId(), copy);
    }
    sync(6, copy.getId(), null, null, copy);
  }
  public void createNotificationChannelGroups(List<NotificationChannelGroup> groups) { for (NotificationChannelGroup g : groups) createNotificationChannelGroup(g); }
  public NotificationChannelGroup getNotificationChannelGroup(String id) {
    synchronized (POSTED) {
      NotificationChannelGroup group = GROUPS.get(id);
      if (group == null) return null;
      List<NotificationChannel> own = new ArrayList<>();
      for (NotificationChannel c : CHANNELS.values()) if (id.equals(c.getGroup())) own.add(c.copy());
      NotificationChannelGroup out = group.clone();
      out.channels(own);
      return out;
    }
  }
  public List<NotificationChannelGroup> getNotificationChannelGroups() {
    synchronized (POSTED) {
      List<NotificationChannelGroup> out = new ArrayList<>();
      for (String id : GROUPS.keySet()) out.add(getNotificationChannelGroup(id));
      return out;
    }
  }
  public void deleteNotificationChannelGroup(String id) {
    List<String> members = new ArrayList<>();
    synchronized (POSTED) {
      if (!GROUPS.containsKey(id)) return;
      // A foreground service blocks deletion of the whole group. Check before removing any members.
      for (NotificationChannel c : CHANNELS.values()) if (id.equals(c.getGroup())) {
        checkDeletion(c.getId());
        members.add(c.getId());
      }
      GROUPS.remove(id);
      for (String channel : members) {
        NotificationChannel gone = CHANNELS.remove(channel);
        if (gone != null) {
          DELETED.put(channel, gone);
          POSTED.values().removeIf(n -> channel.equals(n.getNotification().getChannelId()));
        }
      }
    }
    sync(7, id, null, null, null);
    for (String channel : members) sync(5, channel, null, null, null);
  }

  /** Multi-process synchronization hook (no-op in single-process runs). */
  private static native void sync(int kind, String key, StatusBarNotification sbn, NotificationChannel channel, NotificationChannelGroup group);

  static void remoteApply(int kind, String key, StatusBarNotification sbn, NotificationChannel channel, NotificationChannelGroup group) {
    synchronized (POSTED) {
      switch (kind) {
        case 1:
          if (sbn != null) POSTED.put(key, sbn);
          break;
        case 2:
          POSTED.remove(key);
          break;
        case 3:
          POSTED.values().removeIf(n -> (n.getNotification().flags & Notification.FLAG_FOREGROUND_SERVICE) == 0);
          break;
        case 4:
          if (channel != null) {
            DELETED.remove(channel.getId());
            CHANNELS.put(channel.getId(), channel.copy());
          }
          break;
        case 5:
          if (key != null) {
            NotificationChannel gone = CHANNELS.remove(key);
            if (gone != null) DELETED.put(key, gone);
            POSTED.values().removeIf(n -> key.equals(n.getNotification().getChannelId()));
          }
          break;
        case 6:
          if (group != null) GROUPS.put(group.getId(), group.clone());
          break;
        case 7:
          if (key != null) GROUPS.remove(key);
          break;
        default:
          break;
      }
    }
  }

  // What the user of the phone decides: notifications by their permission, and none of the special accesses

  public boolean areNotificationsEnabled() { return context.checkSelfPermission("android.permission.POST_NOTIFICATIONS") == PackageManager.PERMISSION_GRANTED; }
  public boolean areNotificationsPaused() { return false; }
  public int getImportance() { return areNotificationsEnabled() ? IMPORTANCE_DEFAULT : IMPORTANCE_NONE; }
  @Deprecated public boolean areBubblesAllowed() { return false; }
  public boolean areBubblesEnabled() { return true; }
  public int getBubblePreference() { return BUBBLE_PREFERENCE_NONE; }
  public native boolean canUseFullScreenIntent();
  public boolean canPostPromotedNotifications() { return false; }
  public boolean shouldHideSilentStatusBarIcons() {
    if (context.checkSelfPermission("android.permission.STATUS_BAR_SERVICE") != PackageManager.PERMISSION_GRANTED) {
      throw new SecurityException("Calling package " + context.getPackageName() + " does not have android.permission.STATUS_BAR_SERVICE");
    }
    return false;
  }
  public boolean isNotificationListenerAccessGranted(ComponentName listener) { return false; }
  public boolean isNotificationPolicyAccessGranted() { return false; }
  public final int getCurrentInterruptionFilter() { return INTERRUPTION_FILTER_ALL; }
  public final void setInterruptionFilter(int filter) { throw policy(); }
  /** Reading the device's policy is independent of special access to change it.
   * Defaults observed on the API 37 emulator, with no app-managed Zen rules. */
  public Policy getNotificationPolicy() {
    return new Policy(Policy.PRIORITY_CATEGORY_ALARMS | Policy.PRIORITY_CATEGORY_MEDIA | Policy.PRIORITY_CATEGORY_CALLS
        | Policy.PRIORITY_CATEGORY_MESSAGES | Policy.PRIORITY_CATEGORY_REPEAT_CALLERS | Policy.PRIORITY_CATEGORY_CONVERSATIONS,
        Policy.PRIORITY_SENDERS_STARRED, Policy.PRIORITY_SENDERS_STARRED,
        Policy.SUPPRESSED_EFFECT_SCREEN_OFF | Policy.SUPPRESSED_EFFECT_SCREEN_ON | Policy.SUPPRESSED_EFFECT_FULL_SCREEN_INTENT
            | Policy.SUPPRESSED_EFFECT_LIGHTS | Policy.SUPPRESSED_EFFECT_PEEK | Policy.SUPPRESSED_EFFECT_AMBIENT,
        Policy.CONVERSATION_SENDERS_IMPORTANT);
  }
  public void setNotificationPolicy(Policy policy) { throw policy(); }
  public Policy getConsolidatedNotificationPolicy() { return getNotificationPolicy(); }
  public boolean areAutomaticZenRulesUserManaged() { return true; }
  public Map<String, AutomaticZenRule> getAutomaticZenRules() { throw policy(); }
  public AutomaticZenRule getAutomaticZenRule(String id) { throw policy(); }
  public String addAutomaticZenRule(AutomaticZenRule rule) { throw policy(); }
  public boolean updateAutomaticZenRule(String id, AutomaticZenRule rule) { throw policy(); }
  public boolean removeAutomaticZenRule(String id) { throw policy(); }
  public int getAutomaticZenRuleState(String id) { throw policy(); }
  public void setAutomaticZenRuleState(String id, Condition condition) { throw policy(); }
  public boolean matchesCallFilter(Uri uri) { return true; }
  private static SecurityException policy() { return new SecurityException("Notification policy access denied"); }

  /** Whether another app may post here: only ones that exist, which on this device is none. */
  private static String delegate;
  public void setNotificationDelegate(String pkg) { synchronized (POSTED) { delegate = pkg; } }
  public String getNotificationDelegate() {
    synchronized (POSTED) {
      if (delegate == null) return null;
      try { context.getPackageManager().getPackageInfo(delegate, 0); } catch (PackageManager.NameNotFoundException e) { return null; }
      return delegate;
    }
  }
  public boolean canNotifyAsPackage(String pkg) { return context.getPackageName().equals(pkg); }

  public static class Policy implements Parcelable {
    public static final int CONVERSATION_SENDERS_ANYONE = 1, CONVERSATION_SENDERS_IMPORTANT = 2,
        CONVERSATION_SENDERS_NONE = 3, PRIORITY_CATEGORY_ALARMS = 32, PRIORITY_CATEGORY_CALLS = 8,
        PRIORITY_CATEGORY_CONVERSATIONS = 256, PRIORITY_CATEGORY_EVENTS = 2, PRIORITY_CATEGORY_MEDIA = 64,
        PRIORITY_CATEGORY_MESSAGES = 4, PRIORITY_CATEGORY_REMINDERS = 1, PRIORITY_CATEGORY_REPEAT_CALLERS = 16,
        PRIORITY_CATEGORY_SYSTEM = 128, PRIORITY_SENDERS_ANY = 0, PRIORITY_SENDERS_CONTACTS = 1,
        PRIORITY_SENDERS_STARRED = 2, SUPPRESSED_EFFECT_AMBIENT = 128, SUPPRESSED_EFFECT_BADGE = 64,
        SUPPRESSED_EFFECT_FULL_SCREEN_INTENT = 4, SUPPRESSED_EFFECT_LIGHTS = 8,
        SUPPRESSED_EFFECT_NOTIFICATION_LIST = 256, SUPPRESSED_EFFECT_PEEK = 16, SUPPRESSED_EFFECT_SCREEN_OFF = 1,
        SUPPRESSED_EFFECT_SCREEN_ON = 2, SUPPRESSED_EFFECT_STATUS_BAR = 32;
    public final int priorityCategories, priorityCallSenders, priorityMessageSenders, priorityConversationSenders, suppressedVisualEffects;
    public Policy(int categories, int calls, int messages) { this(categories, calls, messages, -1, CONVERSATION_SENDERS_NONE); }
    public Policy(int categories, int calls, int messages, int effects) { this(categories, calls, messages, effects, CONVERSATION_SENDERS_NONE); }
    public Policy(int categories, int calls, int messages, int effects, int conversations) {
      priorityCategories = categories;
      priorityCallSenders = calls;
      priorityMessageSenders = messages;
      suppressedVisualEffects = effects;
      priorityConversationSenders = conversations;
    }
    @Override public int describeContents() { return 0; }
    @Override public void writeToParcel(Parcel p, int flags) {
      p.writeInt(priorityCategories);
      p.writeInt(priorityCallSenders);
      p.writeInt(priorityMessageSenders);
      p.writeInt(suppressedVisualEffects);
      p.writeInt(priorityConversationSenders);
    }
    public static final Creator<Policy> CREATOR = new Creator<Policy>() {
      @Override public Policy createFromParcel(Parcel p) { return new Policy(p.readInt(), p.readInt(), p.readInt(), p.readInt(), p.readInt()); }
      @Override public Policy[] newArray(int size) { return new Policy[size]; }
    };
    @Override public boolean equals(Object o) {
      if (!(o instanceof Policy)) return false;
      Policy p = (Policy) o;
      return p.priorityCategories == priorityCategories && p.priorityCallSenders == priorityCallSenders && p.priorityMessageSenders == priorityMessageSenders
          && p.suppressedVisualEffects == suppressedVisualEffects && p.priorityConversationSenders == priorityConversationSenders;
    }
    @Override public int hashCode() { return Objects.hash(priorityCategories, priorityCallSenders, priorityMessageSenders, suppressedVisualEffects, priorityConversationSenders); }
  }
}
