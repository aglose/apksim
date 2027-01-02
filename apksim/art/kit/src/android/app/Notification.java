package android.app;

import android.content.Context;
import android.content.LocusId;
import android.graphics.Bitmap;
import android.graphics.drawable.Icon;
import android.media.AudioAttributes;
import android.media.AudioManager;
import android.media.session.MediaSession;
import android.net.Uri;
import android.os.Bundle;
import android.os.Parcel;
import android.os.Parcelable;
import android.text.SpannableStringBuilder;
import android.text.TextUtils;
import android.util.Pair;
import android.widget.RemoteViews;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Objects;

/** What an app asks the status bar to show. Nothing outside the app sees it: NotificationManager keeps it. */
public class Notification implements Parcelable {
  public static final String
      ACTION_BRIDGED_NOTIFICATION_PREFERENCES = "android.app.action.BRIDGED_NOTIFICATION_PREFERENCES",
      CATEGORY_ALARM = "alarm", CATEGORY_CALL = "call", CATEGORY_EMAIL = "email", CATEGORY_ERROR = "err",
      CATEGORY_EVENT = "event", CATEGORY_LOCATION_SHARING = "location_sharing", CATEGORY_MESSAGE = "msg",
      CATEGORY_MISSED_CALL = "missed_call", CATEGORY_NAVIGATION = "navigation", CATEGORY_PROGRESS = "progress",
      CATEGORY_PROMO = "promo", CATEGORY_RECOMMENDATION = "recommendation", CATEGORY_REMINDER = "reminder",
      CATEGORY_SERVICE = "service", CATEGORY_SOCIAL = "social", CATEGORY_STATUS = "status",
      CATEGORY_STOPWATCH = "stopwatch", CATEGORY_SYSTEM = "sys", CATEGORY_TRANSPORT = "transport",
      CATEGORY_VOICEMAIL = "voicemail", CATEGORY_WORKOUT = "workout", EXTRA_ANSWER_COLOR = "android.answerColor",
      EXTRA_ANSWER_INTENT = "android.answerIntent", EXTRA_AUDIO_CONTENTS_URI = "android.audioContents",
      EXTRA_BACKGROUND_IMAGE_URI = "android.backgroundImageUri", EXTRA_BIG_TEXT = "android.bigText",
      EXTRA_CALL_IS_VIDEO = "android.callIsVideo", EXTRA_CALL_PERSON = "android.callPerson",
      EXTRA_CALL_TYPE = "android.callType", EXTRA_CHANNEL_GROUP_ID = "android.intent.extra.CHANNEL_GROUP_ID",
      EXTRA_CHANNEL_ID = "android.intent.extra.CHANNEL_ID",
      EXTRA_CHRONOMETER_COUNT_DOWN = "android.chronometerCountDown", EXTRA_COLORIZED = "android.colorized",
      EXTRA_COMPACT_ACTIONS = "android.compactActions", EXTRA_CONVERSATION_TITLE = "android.conversationTitle",
      EXTRA_DECLINE_COLOR = "android.declineColor", EXTRA_DECLINE_INTENT = "android.declineIntent",
      EXTRA_HANG_UP_INTENT = "android.hangUpIntent", EXTRA_HISTORIC_MESSAGES = "android.messages.historic",
      EXTRA_INFO_TEXT = "android.infoText", EXTRA_IS_GROUP_CONVERSATION = "android.isGroupConversation",
      EXTRA_LARGE_ICON = "android.largeIcon", EXTRA_LARGE_ICON_BIG = "android.largeIcon.big",
      EXTRA_MEDIA_SESSION = "android.mediaSession", EXTRA_MESSAGES = "android.messages",
      EXTRA_MESSAGING_PERSON = "android.messagingUser", EXTRA_NOTIFICATION_ID = "android.intent.extra.NOTIFICATION_ID",
      EXTRA_NOTIFICATION_TAG = "android.intent.extra.NOTIFICATION_TAG", EXTRA_PEOPLE = "android.people",
      EXTRA_PEOPLE_LIST = "android.people.list", EXTRA_PICTURE = "android.picture",
      EXTRA_PICTURE_CONTENT_DESCRIPTION = "android.pictureContentDescription",
      EXTRA_PICTURE_ICON = "android.pictureIcon", EXTRA_PREFER_SMALL_ICON = "android.app.preferSmallIcon",
      EXTRA_PROGRESS = "android.progress", EXTRA_PROGRESS_INDETERMINATE = "android.progressIndeterminate",
      EXTRA_PROGRESS_MAX = "android.progressMax", EXTRA_REMOTE_INPUT_DRAFT = "android.remoteInputDraft",
      EXTRA_REMOTE_INPUT_HISTORY = "android.remoteInputHistory",
      EXTRA_REQUEST_PROMOTED_ONGOING = "android.requestPromotedOngoing",
      EXTRA_SELF_DISPLAY_NAME = "android.selfDisplayName",
      EXTRA_SHOW_BIG_PICTURE_WHEN_COLLAPSED = "android.showBigPictureWhenCollapsed",
      EXTRA_SHOW_CHRONOMETER = "android.showChronometer", EXTRA_SHOW_WHEN = "android.showWhen",
      EXTRA_SMALL_ICON = "android.icon", EXTRA_SUB_TEXT = "android.subText",
      EXTRA_SUMMARY_TEXT = "android.summaryText", EXTRA_TEMPLATE = "android.template", EXTRA_TEXT = "android.text",
      EXTRA_TEXT_LINES = "android.textLines", EXTRA_TITLE = "android.title", EXTRA_TITLE_BIG = "android.title.big",
      EXTRA_VERIFICATION_ICON = "android.verificationIcon", EXTRA_VERIFICATION_TEXT = "android.verificationText",
      INTENT_CATEGORY_NOTIFICATION_PREFERENCES = "android.intent.category.NOTIFICATION_PREFERENCES";
  public static final int BADGE_ICON_LARGE = 2, BADGE_ICON_NONE = 0, BADGE_ICON_SMALL = 1, COLOR_DEFAULT = 0,
      DEFAULT_ALL = -1, DEFAULT_LIGHTS = 4, DEFAULT_SOUND = 1, DEFAULT_VIBRATE = 2, FLAG_AUTO_CANCEL = 16,
      FLAG_BUBBLE = 4096, FLAG_FOREGROUND_SERVICE = 64, FLAG_GROUP_SUMMARY = 512, FLAG_HIGH_PRIORITY = 128,
      FLAG_INSISTENT = 4, FLAG_LOCAL_ONLY = 256, FLAG_NO_CLEAR = 32, FLAG_ONGOING_EVENT = 2, FLAG_ONLY_ALERT_ONCE = 8,
      FLAG_PROMOTED_ONGOING = 262144, FLAG_SHOW_LIGHTS = 1, FOREGROUND_SERVICE_DEFAULT = 0,
      FOREGROUND_SERVICE_DEFERRED = 2, FOREGROUND_SERVICE_IMMEDIATE = 1, GROUP_ALERT_ALL = 0, GROUP_ALERT_CHILDREN = 2,
      GROUP_ALERT_SUMMARY = 1, PRIORITY_DEFAULT = 0, PRIORITY_HIGH = 1, PRIORITY_LOW = -1, PRIORITY_MAX = 2,
      PRIORITY_MIN = -2, SEMANTIC_STYLE_CAUTION = 3, SEMANTIC_STYLE_DANGER = 4, SEMANTIC_STYLE_INFO = 1,
      SEMANTIC_STYLE_SAFE = 2, SEMANTIC_STYLE_UNSPECIFIED = 0, STREAM_DEFAULT = -1, VISIBILITY_PRIVATE = 0,
      VISIBILITY_PUBLIC = 1, VISIBILITY_SECRET = -1;
  public static final AudioAttributes AUDIO_ATTRIBUTES_DEFAULT = new AudioAttributes.Builder()
      .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).setUsage(AudioAttributes.USAGE_NOTIFICATION).build();
  private static final String EXTRA_APP = "android.appInfo", EXTRA_REDUCED = "android.reduced.images";
  private static final String EXTRA_CONTAINS_CUSTOM_VIEW = "android.contains.customView", EXTRA_SUMMARIZED = "android.hasSummarizedContent";
  private static final int MOST_TEXT = 5 * 1024;

  public Action[] actions;
  public AudioAttributes audioAttributes = AUDIO_ATTRIBUTES_DEFAULT;
  @Deprecated public int audioStreamType = STREAM_DEFAULT;
  @Deprecated public RemoteViews bigContentView, contentView, headsUpContentView, tickerView;
  public String category;
  public int color = COLOR_DEFAULT;
  public PendingIntent contentIntent, deleteIntent, fullScreenIntent;
  @Deprecated public int defaults;
  public Bundle extras = new Bundle();
  public int flags;
  @Deprecated public int icon;
  public int iconLevel;
  @Deprecated public Bitmap largeIcon;
  @Deprecated public int ledARGB, ledOffMS, ledOnMS;
  public int number;
  @Deprecated public int priority;
  public Notification publicVersion;
  @Deprecated public Uri sound;
  public CharSequence tickerText;
  @Deprecated public long[] vibrate;
  public int visibility;
  public long when;

  private String channel, group, sortKey, shortcut, shortText;
  private CharSequence settingsText;
  private Icon small, large;
  private int badge = BADGE_ICON_NONE, alerts = GROUP_ALERT_ALL, service = FOREGROUND_SERVICE_DEFAULT;
  private long timeout;
  private boolean contextualActions = true;
  private LocusId locus;
  private BubbleMetadata bubble;

  public Notification() { when = System.currentTimeMillis(); priority = PRIORITY_DEFAULT; }
  @Deprecated public Notification(int icon, CharSequence tickerText, long when) {
    this.icon = icon;
    this.tickerText = tickerText;
    this.when = when;
    if (icon != 0) small = Icon.createWithResource("", icon);
  }
  public Notification(Parcel p) {
    channel = p.readString();
    group = p.readString();
    sortKey = p.readString();
    shortcut = p.readString();
    shortText = p.readString();
    category = p.readString();
    small = p.readParcelable(null);
    large = p.readParcelable(null);
    icon = p.readInt();
    iconLevel = p.readInt();
    actions = p.createTypedArray(Action.CREATOR);
    int[] n = p.createIntArray();
    audioStreamType = n[0]; color = n[1]; defaults = n[2]; flags = n[3]; ledARGB = n[4]; ledOnMS = n[5]; ledOffMS = n[6]; number = n[7];
    priority = n[8]; visibility = n[9]; badge = n[10]; alerts = n[11]; service = n[12]; contextualActions = n[13] != 0;
    when = p.readLong();
    timeout = p.readLong();
    audioAttributes = p.readParcelable(null);
    contentIntent = p.readParcelable(null);
    deleteIntent = p.readParcelable(null);
    fullScreenIntent = p.readParcelable(null);
    extras = p.readBundle(Notification.class.getClassLoader());
    publicVersion = p.readTypedObject(CREATOR);
    sound = p.readParcelable(null);
    vibrate = p.createLongArray();
    tickerText = TextUtils.CHAR_SEQUENCE_CREATOR.createFromParcel(p);
    settingsText = TextUtils.CHAR_SEQUENCE_CREATOR.createFromParcel(p);
    contentView = p.readParcelable(null);
    bigContentView = p.readParcelable(null);
    headsUpContentView = p.readParcelable(null);
    tickerView = p.readParcelable(null);
    locus = p.readParcelable(null);
    bubble = p.readTypedObject(BubbleMetadata.CREATOR);
    lift();
  }

  @Override public void writeToParcel(Parcel p, int f) {
    p.writeString(channel);
    p.writeString(group);
    p.writeString(sortKey);
    p.writeString(shortcut);
    p.writeString(shortText);
    p.writeString(category);
    p.writeParcelable(small, f);
    p.writeParcelable(large, f);
    p.writeInt(icon);
    p.writeInt(iconLevel);
    p.writeTypedArray(actions, f);
    p.writeIntArray(new int[]{audioStreamType, color, defaults, flags, ledARGB, ledOnMS, ledOffMS, number, priority, visibility, badge, alerts,
        service, contextualActions ? 1 : 0});
    p.writeLong(when);
    p.writeLong(timeout);
    p.writeParcelable(audioAttributes, f);
    p.writeParcelable(contentIntent, f);
    p.writeParcelable(deleteIntent, f);
    p.writeParcelable(fullScreenIntent, f);
    p.writeBundle(extras);
    p.writeTypedObject(publicVersion, f);
    p.writeParcelable(sound, f);
    p.writeLongArray(vibrate);
    TextUtils.writeToParcel(tickerText, p, f);
    TextUtils.writeToParcel(settingsText, p, f);
    p.writeParcelable(contentView, f);
    p.writeParcelable(bigContentView, f);
    p.writeParcelable(headsUpContentView, f);
    p.writeParcelable(tickerView, f);
    p.writeParcelable(locus, f);
    p.writeTypedObject(bubble, f);
  }
  public static final Creator<Notification> CREATOR = new Creator<Notification>() {
    @Override public Notification createFromParcel(Parcel p) { return new Notification(p); }
    @Override public Notification[] newArray(int size) { return new Notification[size]; }
  };
  @Override public int describeContents() { return 0; }

  @Override public Notification clone() {
    Notification n = new Notification();
    n.when = when; n.icon = icon; n.iconLevel = iconLevel; n.small = small; n.large = large; n.number = number;
    n.contentIntent = contentIntent; n.deleteIntent = deleteIntent; n.fullScreenIntent = fullScreenIntent;
    n.tickerText = tickerText == null ? null : tickerText.toString();
    n.tickerView = tickerView; n.contentView = contentView; n.bigContentView = bigContentView; n.headsUpContentView = headsUpContentView;
    n.largeIcon = largeIcon; n.sound = sound; n.audioStreamType = audioStreamType; n.audioAttributes = audioAttributes;
    n.vibrate = vibrate == null ? null : vibrate.clone();
    n.ledARGB = ledARGB; n.ledOnMS = ledOnMS; n.ledOffMS = ledOffMS; n.defaults = defaults; n.flags = flags; n.priority = priority;
    n.category = category; n.group = group; n.sortKey = sortKey; n.color = color; n.visibility = visibility;
    n.extras = extras == null ? null : new Bundle(extras);
    n.actions = actions == null ? null : actions.clone();
    if (n.actions != null) for (int i = 0; i < n.actions.length; i++) if (n.actions[i] != null) n.actions[i] = n.actions[i].clone();
    n.publicVersion = publicVersion == null ? null : publicVersion.clone();
    n.channel = channel; n.timeout = timeout; n.shortcut = shortcut; n.shortText = shortText; n.locus = locus; n.badge = badge;
    n.settingsText = settingsText; n.alerts = alerts; n.bubble = bubble; n.contextualActions = contextualActions; n.service = service;
    n.lift();
    return n;
  }

  /** Texts shorn of what holds on to views and activities. */
  private void lift() {
    if (extras == null) return;
    for (String key : new String[]{EXTRA_TITLE, EXTRA_TEXT, EXTRA_INFO_TEXT, EXTRA_SUB_TEXT, EXTRA_SUMMARY_TEXT, EXTRA_BIG_TEXT})
      if (extras.getCharSequence(key) != null) extras.putCharSequence(key, safe(extras.getCharSequence(key)));
  }

  static CharSequence safe(CharSequence text) {
    if (text == null) return null;
    return text.length() > MOST_TEXT ? text.subSequence(0, MOST_TEXT) : text;
  }

  public String getChannelId() { return channel; }
  public String getGroup() { return group; }
  public int getGroupAlertBehavior() { return alerts; }
  public int getBadgeIconType() { return badge; }
  public String getShortcutId() { return shortcut; }
  public LocusId getLocusId() { return locus; }
  public CharSequence getSettingsText() { return settingsText; }
  public String getShortCriticalText() { return extras.getString("android.shortCriticalText"); }
  public String getSortKey() { return sortKey; }
  public long getTimeoutAfter() { return timeout; }
  public Icon getSmallIcon() { return small; }
  public Icon getLargeIcon() { return large; }
  public BubbleMetadata getBubbleMetadata() { return bubble; }
  public boolean getAllowSystemGeneratedContextualActions() { return contextualActions; }
  public boolean hasImage() {
    if (extras.containsKey(EXTRA_PICTURE) || extras.containsKey(EXTRA_PICTURE_ICON)) return true;
    Parcelable[] messages = extras.getParcelableArray(EXTRA_MESSAGES);
    if (messages != null) for (MessagingStyle.Message m : MessagingStyle.Message.getMessagesFromBundleArray(messages))
      if (m.getDataUri() != null && m.getDataMimeType() != null && m.getDataMimeType().startsWith("image/")) return true;
    return false;
  }
  public boolean isRequestPromotedOngoing() { return extras.getBoolean(EXTRA_REQUEST_PROMOTED_ONGOING); }
  public boolean hasPromotableCharacteristics() {
    return (flags & FLAG_ONGOING_EVENT) != 0 && isRequestPromotedOngoing() && !TextUtils.isEmpty(extras.getCharSequence(EXTRA_TITLE))
        && (flags & FLAG_GROUP_SUMMARY) == 0 && contentView == null && bigContentView == null && headsUpContentView == null
        && !extras.getBoolean(EXTRA_COLORIZED);
  }
  public boolean hasSummarizedContent() { return extras.getBoolean(EXTRA_SUMMARIZED); }

  public List<Action> getContextualActions() {
    List<Action> out = new ArrayList<>();
    if (actions != null) for (Action a : actions) if (a.isContextual()) out.add(a);
    return out;
  }
  public Pair<RemoteInput, Action> findRemoteInputActionPair(boolean freeform) {
    if (actions == null) return null;
    for (Action a : actions) if (a.getRemoteInputs() != null) {
      RemoteInput found = null;
      for (RemoteInput input : a.getRemoteInputs()) if (input.getAllowFreeFormInput() || !freeform) found = input;
      if (found != null) return Pair.create(found, a);
    }
    return null;
  }

  @Override public String toString() {
    StringBuilder out = new StringBuilder("Notification(channel=").append(channel).append(" shortcut=").append(shortcut)
        .append(" contentView=").append(contentView == null ? "null" : contentView.getPackage() + "/0x" + Integer.toHexString(contentView.getLayoutId()))
        .append(" vibrate=").append((defaults & DEFAULT_VIBRATE) != 0 ? "default" : vibrate == null ? "null" : Arrays.toString(vibrate).replace(" ", ""))
        .append(" sound=").append((defaults & DEFAULT_SOUND) != 0 ? "default" : String.valueOf(sound));
    if (tickerText != null) out.append(" tick");
    out.append(" defaults=").append(bits(defaults, "SOUND", "VIBRATE", "LIGHTS"));
    out.append(" flags=").append(bits(flags, "SHOW_LIGHTS", "ONGOING_EVENT", "INSISTENT", "ONLY_ALERT_ONCE", "AUTO_CANCEL", "NO_CLEAR",
        "FOREGROUND_SERVICE", "HIGH_PRIORITY", "LOCAL_ONLY", "GROUP_SUMMARY", "AUTOGROUP_SUMMARY", "CAN_COLORIZE", "BUBBLE"));
    out.append(String.format(" color=0x%08x", color));
    if (category != null) out.append(" category=").append(category);
    if (group != null) out.append(" groupKey=").append(group);
    if (sortKey != null) out.append(" sortKey=").append(sortKey);
    if (actions != null) out.append(" actions=").append(actions.length);
    out.append(" vis=").append(visibility == VISIBILITY_PRIVATE ? "PRIVATE" : visibility == VISIBILITY_PUBLIC ? "PUBLIC" : visibility == VISIBILITY_SECRET ? "SECRET" : "UNKNOWN(" + visibility + ")");
    if (publicVersion != null) out.append(" publicVersion=").append(publicVersion);
    if (locus != null) out.append(" locusId=").append(locus);
    return out.append(')').toString();
  }
  private static String bits(int value, String... names) {
    if (value == -1 && names.length == 3) return "ALL";
    if (value == 0) return "0";
    StringBuilder out = new StringBuilder();
    for (int i = 0; i < 32; i++) if ((value & 1 << i) != 0) out.append(out.length() == 0 ? "" : "|").append(i < names.length ? names[i] : "0x" + Integer.toHexString(1 << i));
    return out.toString();
  }

  /** Marks what NotificationManager and services may set. */
  void flag(int mask, boolean on) { if (on) flags |= mask; else flags &= ~mask; }

  static ArrayList<Bundle> bundles(List<Bundle> from) { return new ArrayList<>(from); }

  // Actions

  public static class Action implements Parcelable {
    public static final int EMPHASIS_AUTO = 0, EMPHASIS_PRIMARY = 1, EMPHASIS_SECONDARY = 2,
        SEMANTIC_ACTION_ARCHIVE = 5, SEMANTIC_ACTION_CALL = 10, SEMANTIC_ACTION_DELETE = 4,
        SEMANTIC_ACTION_MARK_AS_READ = 2, SEMANTIC_ACTION_MARK_AS_UNREAD = 3, SEMANTIC_ACTION_MUTE = 6,
        SEMANTIC_ACTION_NONE = 0, SEMANTIC_ACTION_PAUSE = 14, SEMANTIC_ACTION_PLAY = 13, SEMANTIC_ACTION_REPLY = 1,
        SEMANTIC_ACTION_STOP = 15, SEMANTIC_ACTION_THUMBS_DOWN = 9, SEMANTIC_ACTION_THUMBS_UP = 8,
        SEMANTIC_ACTION_UNMUTE = 7, STYLE_AUTO = 0, STYLE_ICON_AND_TEXT = 2, STYLE_ICON_ONLY = 3, STYLE_TEXT_ONLY = 1;
    private static final String DATA_ONLY = "android.extra.DATA_ONLY_INPUTS";
    public PendingIntent actionIntent;
    @Deprecated public int icon;
    public CharSequence title;
    private final Bundle extras;
    private Icon picture;
    private final RemoteInput[] inputs;
    private boolean replies = true, contextual, authenticate;
    private int semantic, style, emphasis;

    @Deprecated public Action(int icon, CharSequence title, PendingIntent intent) {
      this(Icon.createWithResource("", icon), title, intent, new Bundle(), null);
    }
    private Action(Icon picture, CharSequence title, PendingIntent intent, Bundle extras, RemoteInput[] inputs) {
      this.picture = picture;
      if (picture != null && picture.getType() == Icon.TYPE_RESOURCE) icon = picture.getResId();
      this.title = title;
      actionIntent = intent;
      this.extras = extras == null ? new Bundle() : extras;
      this.inputs = inputs;
    }
    private Action(Parcel p) {
      picture = p.readParcelable(null);
      if (picture != null && picture.getType() == Icon.TYPE_RESOURCE) icon = picture.getResId();
      title = TextUtils.CHAR_SEQUENCE_CREATOR.createFromParcel(p);
      actionIntent = p.readParcelable(null);
      extras = p.readBundle(Notification.class.getClassLoader());
      inputs = p.createTypedArray(RemoteInput.CREATOR);
      replies = p.readInt() == 1;
      semantic = p.readInt();
      contextual = p.readInt() == 1;
      authenticate = p.readInt() == 1;
      style = p.readInt();
      emphasis = p.readInt();
    }
    @Override public void writeToParcel(Parcel p, int f) {
      p.writeParcelable(getIcon(), f);
      TextUtils.writeToParcel(title, p, f);
      p.writeParcelable(actionIntent, f);
      p.writeBundle(extras);
      p.writeTypedArray(inputs, f);
      p.writeInt(replies ? 1 : 0);
      p.writeInt(semantic);
      p.writeInt(contextual ? 1 : 0);
      p.writeInt(authenticate ? 1 : 0);
      p.writeInt(style);
      p.writeInt(emphasis);
    }
    public static final Creator<Action> CREATOR = new Creator<Action>() {
      @Override public Action createFromParcel(Parcel p) { return new Action(p); }
      @Override public Action[] newArray(int size) { return new Action[size]; }
    };
    @Override public int describeContents() { return 0; }
    @Override public Action clone() {
      Action a = new Action(getIcon(), title, actionIntent, new Bundle(extras), inputs);
      a.replies = replies; a.contextual = contextual; a.authenticate = authenticate; a.semantic = semantic; a.style = style; a.emphasis = emphasis;
      return a;
    }

    public Icon getIcon() {
      if (picture == null && icon != 0) picture = Icon.createWithResource("", icon); // a field an old app sets itself
      return picture;
    }
    public Bundle getExtras() { return extras; }
    public RemoteInput[] getRemoteInputs() { return inputs; }
    public RemoteInput[] getDataOnlyRemoteInputs() { return (RemoteInput[]) extras.getParcelableArray(DATA_ONLY, RemoteInput.class); }
    public boolean getAllowGeneratedReplies() { return replies; }
    public int getSemanticAction() { return semantic; }
    public boolean isContextual() { return contextual; }
    public boolean isAuthenticationRequired() { return authenticate; }
    public int getStyleHint() { return style; }
    public int getEmphasisHint() { return emphasis; }

    public interface Extender { Builder extend(Builder builder); }

    public static final class Builder {
      private final Icon icon;
      private final CharSequence title;
      private final PendingIntent intent;
      private final Bundle extras;
      private final ArrayList<RemoteInput> inputs = new ArrayList<>();
      private boolean replies = true, contextual, authenticate;
      private int semantic, style, emphasis;

      @Deprecated public Builder(int icon, CharSequence title, PendingIntent intent) { this(Icon.createWithResource("", icon), title, intent); }
      public Builder(Icon icon, CharSequence title, PendingIntent intent) { this(icon, title, intent, new Bundle()); }
      private Builder(Icon icon, CharSequence title, PendingIntent intent, Bundle extras) {
        this.icon = icon;
        this.title = title;
        this.intent = intent;
        this.extras = extras;
      }
      public Builder(Action a) {
        this(a.getIcon(), a.title, a.actionIntent, new Bundle(a.extras));
        if (a.inputs != null) inputs.addAll(Arrays.asList(a.inputs));
        replies = a.replies; contextual = a.contextual; authenticate = a.authenticate; semantic = a.semantic; style = a.style; emphasis = a.emphasis;
      }
      public Builder addExtras(Bundle more) { if (more != null) extras.putAll(more); return this; }
      public Bundle getExtras() { return extras; }
      public Builder addRemoteInput(RemoteInput input) { inputs.add(input); return this; }
      public Builder setAllowGeneratedReplies(boolean on) { replies = on; return this; }
      public Builder setSemanticAction(int action) { semantic = action; return this; }
      public Builder setContextual(boolean on) { contextual = on; return this; }
      public Builder setAuthenticationRequired(boolean on) { authenticate = on; return this; }
      public Builder setStyleHint(int hint) { style = hint; return this; }
      public Builder setEmphasisHint(int hint) { emphasis = hint; return this; }
      public Builder extend(Extender extender) { extender.extend(this); return this; }

      public Action build() {
        if (contextual) {
          Objects.requireNonNull(icon, "Contextual Actions must contain a valid icon");
          Objects.requireNonNull(intent, "Contextual Actions must contain a valid PendingIntent");
        }
        ArrayList<RemoteInput> data = new ArrayList<>(), text = new ArrayList<>();
        RemoteInput[] before = (RemoteInput[]) extras.getParcelableArray(DATA_ONLY, RemoteInput.class);
        if (before != null) data.addAll(Arrays.asList(before));
        for (RemoteInput input : inputs) (input.isDataOnly() ? data : text).add(input);
        if (!data.isEmpty()) extras.putParcelableArray(DATA_ONLY, data.toArray(new RemoteInput[0]));
        Action a = new Action(icon, title, intent, extras, text.isEmpty() ? null : text.toArray(new RemoteInput[0]));
        a.replies = replies; a.contextual = contextual; a.authenticate = authenticate; a.semantic = semantic; a.style = style; a.emphasis = emphasis;
        return a;
      }
    }

    /** What a watch shows with an action. It travels in the extras. */
    public static final class WearableExtender implements Extender {
      private static final String KEY = "android.wearable.EXTENSIONS";
      private int flags = 1;
      private CharSequence progress, confirm, cancel;
      public WearableExtender() {}
      public WearableExtender(Action a) {
        Bundle b = a.getExtras().getBundle(KEY);
        if (b == null) return;
        flags = b.getInt("flags", 1);
        progress = b.getCharSequence("inProgressLabel");
        confirm = b.getCharSequence("confirmLabel");
        cancel = b.getCharSequence("cancelLabel");
      }
      @Override public Action.Builder extend(Action.Builder builder) {
        Bundle b = new Bundle();
        if (flags != 1) b.putInt("flags", flags);
        if (progress != null) b.putCharSequence("inProgressLabel", progress);
        if (confirm != null) b.putCharSequence("confirmLabel", confirm);
        if (cancel != null) b.putCharSequence("cancelLabel", cancel);
        builder.getExtras().putBundle(KEY, b);
        return builder;
      }
      @Override public WearableExtender clone() {
        WearableExtender e = new WearableExtender();
        e.flags = flags; e.progress = progress; e.confirm = confirm; e.cancel = cancel;
        return e;
      }
      private WearableExtender set(int mask, boolean on) { flags = on ? flags | mask : flags & ~mask; return this; }
      public WearableExtender setAvailableOffline(boolean on) { return set(1, on); }
      public boolean isAvailableOffline() { return (flags & 1) != 0; }
      public WearableExtender setHintLaunchesActivity(boolean on) { return set(2, on); }
      public boolean getHintLaunchesActivity() { return (flags & 2) != 0; }
      public WearableExtender setHintDisplayActionInline(boolean on) { return set(4, on); }
      public boolean getHintDisplayActionInline() { return (flags & 4) != 0; }
      @Deprecated public WearableExtender setInProgressLabel(CharSequence label) { progress = label; return this; }
      @Deprecated public CharSequence getInProgressLabel() { return progress; }
      @Deprecated public WearableExtender setConfirmLabel(CharSequence label) { confirm = label; return this; }
      @Deprecated public CharSequence getConfirmLabel() { return confirm; }
      @Deprecated public WearableExtender setCancelLabel(CharSequence label) { cancel = label; return this; }
      @Deprecated public CharSequence getCancelLabel() { return cancel; }
    }
  }

  public interface Extender { Builder extend(Builder builder); }

  // Builder

  public static class Builder {
    private final Context context;
    private final Notification n;
    private Bundle user = new Bundle();
    private Style style;
    private final ArrayList<Action> actions = new ArrayList<>();
    private final ArrayList<Person> people = new ArrayList<>();

    @Deprecated public Builder(Context context) { this(context, (Notification) null); }
    public Builder(Context context, String channel) {
      this(context, (Notification) null);
      n.channel = channel;
    }
    private Builder(Context context, Notification from) {
      this.context = context;
      if (from == null) {
        n = new Notification();
        n.extras.putParcelable(EXTRA_APP, context.getApplicationInfo());
        n.extras.putBoolean(EXTRA_SHOW_WHEN, true);
        n.visibility = VISIBILITY_PRIVATE;
        return;
      }
      n = from;
      if (n.actions != null) actions.addAll(Arrays.asList(n.actions));
      ArrayList<Person> known = n.extras.getParcelableArrayList(EXTRA_PEOPLE_LIST, Person.class);
      if (known != null) people.addAll(known);
      String template = n.extras.getString(EXTRA_TEMPLATE);
      Style made = template == null ? null : Style.named(template);
      if (made != null) {
        made.restore(n.extras);
        setStyle(made);
      }
    }
    public static Builder recoverBuilder(Context context, Notification n) { return new Builder(context, n); }

    public Builder setChannelId(String id) { n.channel = id; return this; }
    public Builder setShortcutId(String id) { n.shortcut = id; return this; }
    public Builder setLocusId(LocusId id) { n.locus = id; return this; }
    public Builder setBadgeIconType(int type) { n.badge = type; return this; }
    public Builder setGroupAlertBehavior(int behavior) { n.alerts = behavior; return this; }
    public Builder setBubbleMetadata(BubbleMetadata data) { n.bubble = data; return this; }
    public Builder setTimeoutAfter(long ms) { n.timeout = ms; return this; }
    public Builder setWhen(long when) { n.when = when; return this; }
    public Builder setShowWhen(boolean show) { n.extras.putBoolean(EXTRA_SHOW_WHEN, show); return this; }
    public Builder setUsesChronometer(boolean on) { n.extras.putBoolean(EXTRA_SHOW_CHRONOMETER, on); return this; }
    public Builder setChronometerCountDown(boolean on) { n.extras.putBoolean(EXTRA_CHRONOMETER_COUNT_DOWN, on); return this; }
    public Builder setSmallIcon(int icon) { return setSmallIcon(icon != 0 ? Icon.createWithResource(context, icon) : null); }
    public Builder setSmallIcon(int icon, int level) { n.iconLevel = level; return setSmallIcon(icon); }
    public Builder setSmallIcon(Icon icon) {
      n.small = icon;
      if (icon != null && icon.getType() == Icon.TYPE_RESOURCE) n.icon = icon.getResId();
      return this;
    }
    private Builder text(String key, CharSequence text) { n.extras.putCharSequence(key, safe(text)); return this; }
    public Builder setContentTitle(CharSequence title) { return text(EXTRA_TITLE, title); }
    public Builder setContentText(CharSequence text) { return text(EXTRA_TEXT, text); }
    public Builder setSubText(CharSequence text) { return text(EXTRA_SUB_TEXT, text); }
    public Builder setSettingsText(CharSequence text) { n.settingsText = safe(text); return this; }
    public Builder setShortCriticalText(String text) { n.extras.putString("android.shortCriticalText", text); return this; }
    public Builder setContentInfo(CharSequence info) { return text(EXTRA_INFO_TEXT, info); }
    public Builder setRemoteInputHistory(CharSequence[] text) {
      if (text != null) {
        CharSequence[] kept = new CharSequence[Math.min(3, text.length)];
        for (int i = 0; i < kept.length; i++) kept[i] = safe(text[i]);
        text = kept;
      }
      n.extras.putCharSequenceArray(EXTRA_REMOTE_INPUT_HISTORY, text);
      return this;
    }
    public Builder setNumber(int number) { n.number = number; return this; }
    public Builder setProgress(int max, int progress, boolean indeterminate) {
      n.extras.putInt(EXTRA_PROGRESS, progress);
      n.extras.putInt(EXTRA_PROGRESS_MAX, max);
      n.extras.putBoolean(EXTRA_PROGRESS_INDETERMINATE, indeterminate);
      return this;
    }
    @Deprecated public Builder setContent(RemoteViews views) { return setCustomContentView(views); }
    public Builder setCustomContentView(RemoteViews views) { n.contentView = views; return this; }
    public Builder setCustomBigContentView(RemoteViews views) { n.bigContentView = views; return this; }
    public Builder setCustomHeadsUpContentView(RemoteViews views) { n.headsUpContentView = views; return this; }
    public Builder setContentIntent(PendingIntent intent) { n.contentIntent = intent; return this; }
    public Builder setDeleteIntent(PendingIntent intent) { n.deleteIntent = intent; return this; }
    public Builder setFullScreenIntent(PendingIntent intent, boolean high) { n.fullScreenIntent = intent; return setFlag(FLAG_HIGH_PRIORITY, high); }
    public Builder setTicker(CharSequence ticker) { n.tickerText = safe(ticker); return this; }
    @Deprecated public Builder setTicker(CharSequence ticker, RemoteViews views) { setTicker(ticker); n.tickerView = views; return this; }
    public Builder setLargeIcon(Bitmap b) { return setLargeIcon(b == null ? null : Icon.createWithBitmap(b)); }
    public Builder setLargeIcon(Icon icon) {
      n.large = icon;
      n.extras.putParcelable(EXTRA_LARGE_ICON, icon);
      return this;
    }
    @Deprecated public Builder setSound(Uri sound) { n.sound = sound; n.audioAttributes = AUDIO_ATTRIBUTES_DEFAULT; return this; }
    @Deprecated public Builder setSound(Uri sound, int stream) { n.sound = sound; n.audioStreamType = stream; return this; }
    @Deprecated public Builder setSound(Uri sound, AudioAttributes attributes) { n.sound = sound; n.audioAttributes = attributes; return this; }
    @Deprecated public Builder setVibrate(long[] pattern) { n.vibrate = pattern; return this; }
    @Deprecated public Builder setLights(int argb, int on, int off) {
      n.ledARGB = argb;
      n.ledOnMS = on;
      n.ledOffMS = off;
      return on != 0 || off != 0 ? setFlag(FLAG_SHOW_LIGHTS, true) : this;
    }
    public Builder setOngoing(boolean on) { return setFlag(FLAG_ONGOING_EVENT, on); }
    public Builder setColorized(boolean on) { n.extras.putBoolean(EXTRA_COLORIZED, on); return this; }
    public Builder setOnlyAlertOnce(boolean on) { return setFlag(FLAG_ONLY_ALERT_ONCE, on); }
    public Builder setForegroundServiceBehavior(int behavior) { n.service = behavior; return this; }
    public Builder setAutoCancel(boolean on) { return setFlag(FLAG_AUTO_CANCEL, on); }
    public Builder setLocalOnly(boolean on) { return setFlag(FLAG_LOCAL_ONLY, on); }
    public Builder setRequestPromotedOngoing(boolean on) { n.extras.putBoolean(EXTRA_REQUEST_PROMOTED_ONGOING, on); return this; }
    public Builder setHasSummarizedContent(boolean on) { n.extras.putBoolean(EXTRA_SUMMARIZED, on); return this; }
    @Deprecated public Builder setDefaults(int defaults) { n.defaults = defaults; return this; }
    @Deprecated public Builder setPriority(int priority) { n.priority = priority; return this; }
    public Builder setCategory(String category) { n.category = category; return this; }
    @Deprecated public Builder addPerson(String uri) { return addPerson(new Person.Builder().setUri(uri).build()); }
    public Builder addPerson(Person person) { people.add(person); return this; }
    public Builder setGroup(String key) { n.group = key; return this; }
    public Builder setGroupSummary(boolean on) { return setFlag(FLAG_GROUP_SUMMARY, on); }
    public Builder setSortKey(String key) { n.sortKey = key; return this; }
    public Builder setFlag(int mask, boolean on) { n.flag(mask, on); return this; }
    public Builder addExtras(Bundle extras) { if (extras != null) user.putAll(extras); return this; }
    public Builder setExtras(Bundle extras) { if (extras != null) user = extras; return this; }
    public Bundle getExtras() { return user; }
    @Deprecated public Builder addAction(int icon, CharSequence title, PendingIntent intent) { return addAction(new Action(icon, safe(title), intent)); }
    public Builder addAction(Action action) { if (action != null) actions.add(action); return this; }
    public Builder setActions(Action... all) {
      actions.clear();
      for (Action a : all) if (a != null) actions.add(a);
      return this;
    }
    public Builder setAllowSystemGeneratedContextualActions(boolean on) { n.contextualActions = on; return this; }
    public Builder setStyle(Style next) {
      if (style != next) {
        style = next;
        if (style != null) {
          style.setBuilder(this);
          n.extras.putString(EXTRA_TEMPLATE, style.getClass().getName());
        } else n.extras.remove(EXTRA_TEMPLATE);
      }
      return this;
    }
    public Style getStyle() { return style; }
    public Builder setPublicVersion(Notification version) {
      if (version == null) { n.publicVersion = null; return this; }
      n.publicVersion = version.clone();
      return this;
    }
    public Builder setVisibility(int visibility) { n.visibility = visibility; return this; }
    public Builder setColor(int argb) { n.color = argb == 0 ? 0 : argb | 0xff000000; return this; }
    public Builder extend(Extender extender) { extender.extend(this); return this; }

    @Deprecated public Notification getNotification() { return build(); }
    public Notification build() {
      if (user != null) n.extras.putAll(user);
      if (!actions.isEmpty()) n.actions = actions.toArray(new Action[0]);
      if (!people.isEmpty()) n.extras.putParcelableArrayList(EXTRA_PEOPLE_LIST, people);
      if (n.bigContentView != null || n.contentView != null || n.headsUpContentView != null) n.extras.putBoolean(EXTRA_CONTAINS_CUSTOM_VIEW, true);
      if (style != null) {
        style.validate();
        style.addExtras(n.extras);
      }
      if ((n.defaults & DEFAULT_LIGHTS) != 0) n.flags |= FLAG_SHOW_LIGHTS;
      if (n.bubble != null) n.bubble.suppress(n.bubble.isNotificationSuppressed());
      n.extras.putBoolean(EXTRA_REDUCED, true); // pictures are kept as they are: there is no other process to send them to
      n.lift();
      return n;
    }
  }

  // Styles

  public abstract static class Style {
    protected Builder mBuilder;
    private CharSequence title, summary;
    private boolean summarized;

    @Deprecated public Style() {}

    static Style named(String type) {
      switch (type) {
        case "android.app.Notification$BigTextStyle": return new BigTextStyle();
        case "android.app.Notification$BigPictureStyle": return new BigPictureStyle();
        case "android.app.Notification$InboxStyle": return new InboxStyle();
        case "android.app.Notification$MediaStyle": return new MediaStyle();
        case "android.app.Notification$DecoratedCustomViewStyle": return new DecoratedCustomViewStyle();
        case "android.app.Notification$DecoratedMediaCustomViewStyle": return new DecoratedMediaCustomViewStyle();
        case "android.app.Notification$MessagingStyle": return new MessagingStyle();
        case "android.app.Notification$CallStyle": return new CallStyle();
        case "android.app.Notification$ProgressStyle": return new ProgressStyle();
        default: return null;
      }
    }

    protected void internalSetBigContentTitle(CharSequence text) { title = text; }
    protected void internalSetSummaryText(CharSequence text) { summary = text; summarized = true; }
    public void setBuilder(Builder builder) {
      if (mBuilder == builder) return;
      mBuilder = builder;
      if (builder != null) builder.setStyle(this);
    }
    protected void checkBuilder() { if (mBuilder == null) throw new IllegalArgumentException("Style requires a valid Builder object"); }
    public Notification build() { checkBuilder(); return mBuilder.build(); }

    void validate() {}
    void addExtras(Bundle extras) {
      if (summarized) extras.putCharSequence(EXTRA_SUMMARY_TEXT, summary);
      if (title != null) extras.putCharSequence(EXTRA_TITLE_BIG, title);
      extras.putString(EXTRA_TEMPLATE, getClass().getName());
    }
    void restore(Bundle extras) {
      if (extras.containsKey(EXTRA_SUMMARY_TEXT)) internalSetSummaryText(extras.getCharSequence(EXTRA_SUMMARY_TEXT));
      if (extras.containsKey(EXTRA_TITLE_BIG)) title = extras.getCharSequence(EXTRA_TITLE_BIG);
    }
  }

  public static class BigTextStyle extends Style {
    private CharSequence big;
    public BigTextStyle() {}
    @Deprecated public BigTextStyle(Builder builder) { setBuilder(builder); }
    public BigTextStyle setBigContentTitle(CharSequence title) { internalSetBigContentTitle(safe(title)); return this; }
    public BigTextStyle setSummaryText(CharSequence text) { internalSetSummaryText(safe(text)); return this; }
    public BigTextStyle bigText(CharSequence text) { big = safe(text); return this; }
    @Override void addExtras(Bundle extras) { super.addExtras(extras); extras.putCharSequence(EXTRA_BIG_TEXT, big); }
    @Override void restore(Bundle extras) { super.restore(extras); big = extras.getCharSequence(EXTRA_BIG_TEXT); }
  }

  public static class InboxStyle extends Style {
    private final ArrayList<CharSequence> lines = new ArrayList<>(5);
    public InboxStyle() {}
    @Deprecated public InboxStyle(Builder builder) { setBuilder(builder); }
    public InboxStyle setBigContentTitle(CharSequence title) { internalSetBigContentTitle(safe(title)); return this; }
    public InboxStyle setSummaryText(CharSequence text) { internalSetSummaryText(safe(text)); return this; }
    public InboxStyle addLine(CharSequence line) { lines.add(safe(line)); return this; }
    @Override void addExtras(Bundle extras) { super.addExtras(extras); extras.putCharSequenceArray(EXTRA_TEXT_LINES, lines.toArray(new CharSequence[0])); }
    @Override void restore(Bundle extras) {
      super.restore(extras);
      lines.clear();
      if (extras.getCharSequenceArray(EXTRA_TEXT_LINES) != null) lines.addAll(Arrays.asList(extras.getCharSequenceArray(EXTRA_TEXT_LINES)));
    }
  }

  public static class BigPictureStyle extends Style {
    private Icon picture, icon;
    private Bitmap bitmap;
    private boolean iconSet, collapsed;
    private CharSequence description;
    public BigPictureStyle() {}
    @Deprecated public BigPictureStyle(Builder builder) { setBuilder(builder); }
    public BigPictureStyle setBigContentTitle(CharSequence title) { internalSetBigContentTitle(safe(title)); return this; }
    public BigPictureStyle setSummaryText(CharSequence text) { internalSetSummaryText(safe(text)); return this; }
    public BigPictureStyle setContentDescription(CharSequence text) { description = text; return this; }
    public BigPictureStyle bigPicture(Bitmap b) { picture = null; bitmap = b; return this; }
    public BigPictureStyle bigPicture(Icon icon) { picture = icon; bitmap = null; return this; }
    public BigPictureStyle showBigPictureWhenCollapsed(boolean on) { collapsed = on; return this; }
    public BigPictureStyle bigLargeIcon(Bitmap b) { return bigLargeIcon(b == null ? null : Icon.createWithBitmap(b)); }
    public BigPictureStyle bigLargeIcon(Icon icon) { iconSet = true; this.icon = icon; return this; }
    @Override void addExtras(Bundle extras) {
      super.addExtras(extras);
      if (iconSet) extras.putParcelable(EXTRA_LARGE_ICON_BIG, icon);
      if (description != null) extras.putCharSequence(EXTRA_PICTURE_CONTENT_DESCRIPTION, description);
      extras.putBoolean(EXTRA_SHOW_BIG_PICTURE_WHEN_COLLAPSED, collapsed);
      extras.putParcelable(EXTRA_PICTURE, bitmap);
      extras.putParcelable(EXTRA_PICTURE_ICON, picture);
    }
    @Override void restore(Bundle extras) {
      super.restore(extras);
      if (extras.containsKey(EXTRA_LARGE_ICON_BIG)) bigLargeIcon((Icon) extras.getParcelable(EXTRA_LARGE_ICON_BIG));
      description = extras.getCharSequence(EXTRA_PICTURE_CONTENT_DESCRIPTION);
      collapsed = extras.getBoolean(EXTRA_SHOW_BIG_PICTURE_WHEN_COLLAPSED);
      bitmap = extras.getParcelable(EXTRA_PICTURE);
      picture = extras.getParcelable(EXTRA_PICTURE_ICON);
    }
  }

  public static class MediaStyle extends Style {
    private int[] compact;
    private MediaSession.Token token;
    private CharSequence device;
    private int deviceIcon;
    private PendingIntent deviceIntent;
    public MediaStyle() {}
    @Deprecated public MediaStyle(Builder builder) { setBuilder(builder); }
    public MediaStyle setShowActionsInCompactView(int... actions) { compact = actions; return this; }
    public MediaStyle setMediaSession(MediaSession.Token token) { this.token = token; return this; }
    public MediaStyle setRemotePlaybackInfo(CharSequence device, int icon, PendingIntent intent) {
      this.device = device;
      deviceIcon = icon;
      deviceIntent = intent;
      return this;
    }
    @Override void addExtras(Bundle extras) {
      super.addExtras(extras);
      if (token != null) extras.putParcelable(EXTRA_MEDIA_SESSION, token);
      if (compact != null) extras.putIntArray(EXTRA_COMPACT_ACTIONS, compact);
      if (device != null) extras.putCharSequence("android.mediaRemoteDevice", device);
      if (deviceIcon > 0) extras.putInt("android.mediaRemoteIcon", deviceIcon);
      if (deviceIntent != null) extras.putParcelable("android.mediaRemoteIntent", deviceIntent);
    }
    @Override void restore(Bundle extras) {
      super.restore(extras);
      token = extras.getParcelable(EXTRA_MEDIA_SESSION);
      compact = extras.getIntArray(EXTRA_COMPACT_ACTIONS);
      device = extras.getCharSequence("android.mediaRemoteDevice");
      deviceIcon = extras.getInt("android.mediaRemoteIcon");
      deviceIntent = extras.getParcelable("android.mediaRemoteIntent");
    }
  }

  public static class DecoratedCustomViewStyle extends Style { public DecoratedCustomViewStyle() {} }
  public static class DecoratedMediaCustomViewStyle extends MediaStyle { public DecoratedMediaCustomViewStyle() {} }

  public static class MessagingStyle extends Style {
    public static final int MAXIMUM_RETAINED_MESSAGES = 25;
    private Person user;
    private CharSequence conversation;
    private boolean group;
    private final List<Message> messages = new ArrayList<>(), historic = new ArrayList<>();
    MessagingStyle() {}
    @Deprecated public MessagingStyle(CharSequence name) { this(new Person.Builder().setName(name).build()); }
    public MessagingStyle(Person user) { this.user = user; }

    @Override void validate() {
      if (mBuilder.context.getApplicationInfo().targetSdkVersion >= 28 && (user == null || user.getName() == null))
        throw new RuntimeException("User must be valid and have a name.");
    }
    @Deprecated public CharSequence getUserDisplayName() { return user.getName(); }
    public Person getUser() { return user; }
    public MessagingStyle setConversationTitle(CharSequence title) { conversation = title; return this; }
    public CharSequence getConversationTitle() { return conversation; }
    public MessagingStyle addMessage(CharSequence text, long time, CharSequence sender) {
      return addMessage(text, time, sender == null ? null : new Person.Builder().setName(sender).build());
    }
    public MessagingStyle addMessage(CharSequence text, long time, Person sender) { return addMessage(new Message(text, time, sender)); }
    public MessagingStyle addMessage(Message message) { return add(messages, message); }
    public MessagingStyle addHistoricMessage(Message message) { return add(historic, message); }
    private MessagingStyle add(List<Message> all, Message message) {
      all.add(message);
      if (all.size() > MAXIMUM_RETAINED_MESSAGES) all.remove(0);
      return this;
    }
    public List<Message> getMessages() { return messages; }
    public List<Message> getHistoricMessages() { return historic; }
    public MessagingStyle setGroupConversation(boolean on) { group = on; return this; }
    public boolean isGroupConversation() {
      if (mBuilder != null && mBuilder.context.getApplicationInfo().targetSdkVersion < 28) return conversation != null;
      return group;
    }

    @Override void addExtras(Bundle extras) {
      super.addExtras(extras);
      if (user != null) {
        extras.putCharSequence(EXTRA_SELF_DISPLAY_NAME, user.getName());
        extras.putParcelable(EXTRA_MESSAGING_PERSON, user);
      }
      if (conversation != null) extras.putCharSequence(EXTRA_CONVERSATION_TITLE, conversation);
      if (!messages.isEmpty()) extras.putParcelableArray(EXTRA_MESSAGES, Message.bundles(messages));
      if (!historic.isEmpty()) extras.putParcelableArray(EXTRA_HISTORIC_MESSAGES, Message.bundles(historic));
      extras.putBoolean(EXTRA_IS_GROUP_CONVERSATION, group);
      extras.putInt("android.conversationUnreadMessageCount", 0);
      // The collapsed row shows the latest message of somebody else.
      Message latest = null;
      for (int i = messages.size() - 1; i >= 0 && latest == null; i--) if (messages.get(i).getSenderPerson() != null) latest = messages.get(i);
      if (latest == null && !messages.isEmpty()) latest = messages.get(messages.size() - 1);
      CharSequence text = latest == null ? null : latest.getText(), sender = latest == null ? null
          : latest.getSenderPerson() == null || TextUtils.isEmpty(latest.getSenderPerson().getName()) ? user == null ? null : user.getName() : latest.getSenderPerson().getName();
      CharSequence title = TextUtils.isEmpty(conversation) ? sender : sender == null ? conversation : new SpannableStringBuilder(conversation).append(": ").append(sender);
      if (title != null) extras.putCharSequence(EXTRA_TITLE, title);
      if (text != null) extras.putCharSequence(EXTRA_TEXT, text);
    }
    @Override void restore(Bundle extras) {
      super.restore(extras);
      user = extras.getParcelable(EXTRA_MESSAGING_PERSON);
      if (user == null) user = new Person.Builder().setName(extras.getCharSequence(EXTRA_SELF_DISPLAY_NAME)).build();
      conversation = extras.getCharSequence(EXTRA_CONVERSATION_TITLE);
      messages.clear();
      messages.addAll(Message.getMessagesFromBundleArray(extras.getParcelableArray(EXTRA_MESSAGES)));
      historic.clear();
      historic.addAll(Message.getMessagesFromBundleArray(extras.getParcelableArray(EXTRA_HISTORIC_MESSAGES)));
      group = extras.getBoolean(EXTRA_IS_GROUP_CONVERSATION);
    }

    public static final class Message {
      private final CharSequence text;
      private final long time;
      private final Person sender;
      private Bundle extras = new Bundle();
      private String type;
      private Uri uri;
      public Message(CharSequence text, long time, CharSequence sender) { this(text, time, sender == null ? null : new Person.Builder().setName(sender).build()); }
      public Message(CharSequence text, long time, Person sender) { this.text = safe(text); this.time = time; this.sender = sender; }
      public Message setData(String type, Uri uri) { this.type = type; this.uri = uri; return this; }
      public CharSequence getText() { return text; }
      public long getTimestamp() { return time; }
      public Bundle getExtras() { return extras; }
      @Deprecated public CharSequence getSender() { return sender == null ? null : sender.getName(); }
      public Person getSenderPerson() { return sender; }
      public String getDataMimeType() { return type; }
      public Uri getDataUri() { return uri; }

      private Bundle bundle() {
        Bundle b = new Bundle();
        if (text != null) b.putCharSequence("text", text);
        b.putLong("time", time);
        if (sender != null) {
          b.putCharSequence("sender", safe(sender.getName()));
          b.putParcelable("sender_person", sender);
        }
        if (type != null) b.putString("type", type);
        if (uri != null) b.putParcelable("uri", uri);
        if (extras != null) b.putBundle("extras", extras);
        return b;
      }
      static Bundle[] bundles(List<Message> all) {
        Bundle[] out = new Bundle[all.size()];
        for (int i = 0; i < out.length; i++) out[i] = all.get(i).bundle();
        return out;
      }
      public static List<Message> getMessagesFromBundleArray(Parcelable[] bundles) {
        if (bundles == null) return new ArrayList<>();
        List<Message> out = new ArrayList<>(bundles.length);
        for (Parcelable each : bundles) if (each instanceof Bundle) {
          Bundle b = (Bundle) each;
          if (!b.containsKey("text") || !b.containsKey("time")) continue;
          Person sender = b.getParcelable("sender_person");
          CharSequence name = b.getCharSequence("sender");
          if (sender == null && name != null) sender = new Person.Builder().setName(name).build();
          Message m = new Message(b.getCharSequence("text"), b.getLong("time"), sender);
          if (b.containsKey("type") && b.containsKey("uri")) m.setData(b.getString("type"), b.getParcelable("uri"));
          if (b.containsKey("extras")) m.extras = b.getBundle("extras");
          out.add(m);
        }
        return out;
      }
    }
  }

  public static class CallStyle extends Style {
    public static final int CALL_TYPE_INCOMING = 1, CALL_TYPE_ONGOING = 2, CALL_TYPE_SCREENING = 3,
        CALL_TYPE_UNKNOWN = 0;
    private int type;
    private Person person;
    private PendingIntent answer, decline, hangUp;
    private boolean video;
    private Integer answerColor, declineColor;
    private Icon verifyIcon;
    private CharSequence verifyText;
    CallStyle() {}
    private CallStyle(int type, Person person, PendingIntent hangUp, PendingIntent decline, PendingIntent answer) {
      if (person == null || TextUtils.isEmpty(person.getName())) throw new IllegalArgumentException("person must have a non-empty a name");
      this.type = type;
      this.person = person;
      this.answer = answer;
      this.decline = decline;
      this.hangUp = hangUp;
    }
    public static CallStyle forIncomingCall(Person person, PendingIntent decline, PendingIntent answer) {
      return new CallStyle(CALL_TYPE_INCOMING, person, null, Objects.requireNonNull(decline, "declineIntent is required"), Objects.requireNonNull(answer, "answerIntent is required"));
    }
    public static CallStyle forOngoingCall(Person person, PendingIntent hangUp) {
      return new CallStyle(CALL_TYPE_ONGOING, person, Objects.requireNonNull(hangUp, "hangUpIntent is required"), null, null);
    }
    public static CallStyle forScreeningCall(Person person, PendingIntent hangUp, PendingIntent answer) {
      return new CallStyle(CALL_TYPE_SCREENING, person, Objects.requireNonNull(hangUp, "hangUpIntent is required"), null, Objects.requireNonNull(answer, "answerIntent is required"));
    }
    public CallStyle setIsVideo(boolean on) { video = on; return this; }
    public CallStyle setVerificationIcon(Icon icon) { verifyIcon = icon; return this; }
    public CallStyle setVerificationText(CharSequence text) { verifyText = safe(text); return this; }
    public CallStyle setAnswerButtonColorHint(int color) { answerColor = color; return this; }
    public CallStyle setDeclineButtonColorHint(int color) { declineColor = color; return this; }
    @Override void addExtras(Bundle extras) {
      super.addExtras(extras);
      extras.putInt(EXTRA_CALL_TYPE, type);
      extras.putBoolean(EXTRA_CALL_IS_VIDEO, video);
      extras.putParcelable(EXTRA_CALL_PERSON, person);
      if (verifyIcon != null) extras.putParcelable(EXTRA_VERIFICATION_ICON, verifyIcon);
      if (verifyText != null) extras.putCharSequence(EXTRA_VERIFICATION_TEXT, verifyText);
      if (answer != null) extras.putParcelable(EXTRA_ANSWER_INTENT, answer);
      if (decline != null) extras.putParcelable(EXTRA_DECLINE_INTENT, decline);
      if (hangUp != null) extras.putParcelable(EXTRA_HANG_UP_INTENT, hangUp);
      if (answerColor != null) extras.putInt(EXTRA_ANSWER_COLOR, answerColor);
      if (declineColor != null) extras.putInt(EXTRA_DECLINE_COLOR, declineColor);
    }
    @Override void restore(Bundle extras) {
      super.restore(extras);
      type = extras.getInt(EXTRA_CALL_TYPE);
      video = extras.getBoolean(EXTRA_CALL_IS_VIDEO);
      person = extras.getParcelable(EXTRA_CALL_PERSON);
      verifyIcon = extras.getParcelable(EXTRA_VERIFICATION_ICON);
      verifyText = extras.getCharSequence(EXTRA_VERIFICATION_TEXT);
      answer = extras.getParcelable(EXTRA_ANSWER_INTENT);
      decline = extras.getParcelable(EXTRA_DECLINE_INTENT);
      hangUp = extras.getParcelable(EXTRA_HANG_UP_INTENT);
      answerColor = extras.containsKey(EXTRA_ANSWER_COLOR) ? extras.getInt(EXTRA_ANSWER_COLOR) : null;
      declineColor = extras.containsKey(EXTRA_DECLINE_COLOR) ? extras.getInt(EXTRA_DECLINE_COLOR) : null;
    }
  }

  public static class ProgressStyle extends Style {
    private List<Segment> segments = new ArrayList<>();
    private List<Point> points = new ArrayList<>();
    private int progress;
    private boolean indeterminate, styled = true;
    private Icon tracker, start, end;
    public ProgressStyle() {}
    public ProgressStyle addProgressSegment(Segment s) { if (s.getLength() > 0) segments.add(s); return this; }
    public List<Segment> getProgressSegments() { return segments; }
    public ProgressStyle setProgressSegments(List<Segment> all) { segments = new ArrayList<>(all.size()); for (Segment s : all) addProgressSegment(s); return this; }
    public ProgressStyle addProgressPoint(Point p) { if (p.getPosition() >= 0) points.add(p); return this; }
    public List<Point> getProgressPoints() { return points; }
    public ProgressStyle setProgressPoints(List<Point> all) { points = new ArrayList<>(all.size()); for (Point p : all) addProgressPoint(p); return this; }
    public int getProgress() { return progress; }
    public ProgressStyle setProgress(int progress) { this.progress = progress; return this; }
    public int getProgressMax() {
      int sum = 0;
      try { for (Segment s : segments) sum = Math.addExact(sum, s.getLength()); } catch (ArithmeticException e) { return 100; }
      return segments.isEmpty() ? 100 : sum;
    }
    public boolean isProgressIndeterminate() { return indeterminate; }
    public ProgressStyle setProgressIndeterminate(boolean on) { indeterminate = on; return this; }
    public boolean isStyledByProgress() { return styled; }
    public ProgressStyle setStyledByProgress(boolean on) { styled = on; return this; }
    public Icon getProgressTrackerIcon() { return tracker; }
    public ProgressStyle setProgressTrackerIcon(Icon icon) { tracker = icon; return this; }
    public Icon getProgressStartIcon() { return start; }
    public ProgressStyle setProgressStartIcon(Icon icon) { start = icon; return this; }
    public Icon getProgressEndIcon() { return end; }
    public ProgressStyle setProgressEndIcon(Icon icon) { end = icon; return this; }

    @Override void addExtras(Bundle extras) {
      super.addExtras(extras);
      ArrayList<Bundle> s = new ArrayList<>(), p = new ArrayList<>();
      for (Segment each : segments) s.add(each.bundle("length"));
      for (Point each : points) p.add(each.bundle("position"));
      extras.putParcelableArrayList("android.progressSegments", s);
      extras.putParcelableArrayList("android.progressPoints", p);
      extras.putInt(EXTRA_PROGRESS, progress);
      extras.putInt(EXTRA_PROGRESS_MAX, getProgressMax());
      extras.putBoolean(EXTRA_PROGRESS_INDETERMINATE, indeterminate);
      extras.putBoolean("android.styledByProgress", styled);
      if (tracker != null) extras.putParcelable("android.progressTrackerIcon", tracker);
      if (start != null) extras.putParcelable("android.progressStartIcon", start);
      if (end != null) extras.putParcelable("android.progressEndIcon", end);
    }
    @Override void restore(Bundle extras) {
      super.restore(extras);
      ArrayList<Bundle> s = extras.getParcelableArrayList("android.progressSegments"), p = extras.getParcelableArrayList("android.progressPoints");
      if (s != null) for (Bundle b : s) segments.add((Segment) new Segment(b.getInt("length")).read(b));
      if (p != null) for (Bundle b : p) points.add((Point) new Point(b.getInt("position")).read(b));
      progress = extras.getInt(EXTRA_PROGRESS);
      indeterminate = extras.getBoolean(EXTRA_PROGRESS_INDETERMINATE);
      styled = extras.getBoolean("android.styledByProgress", true);
      tracker = extras.getParcelable("android.progressTrackerIcon");
      start = extras.getParcelable("android.progressStartIcon");
      end = extras.getParcelable("android.progressEndIcon");
    }

    private abstract static class Mark {
      final int at;
      int id, color;
      Mark(int at) { this.at = at; }
      Bundle bundle(String key) {
        Bundle b = new Bundle();
        b.putInt(key, at);
        b.putInt("id", id);
        b.putInt("colorInt", color);
        return b;
      }
      Mark read(Bundle b) { id = b.getInt("id"); color = b.getInt("colorInt"); return this; }
      boolean same(Mark m) { return m.at == at && m.id == id && m.color == color; }
      @Override public int hashCode() { return Objects.hash(at, id, color); }
    }
    public static final class Segment extends Mark {
      public Segment(int length) { super(length); }
      public int getLength() { return at; }
      public int getId() { return id; }
      public Segment setId(int id) { this.id = id; return this; }
      public int getColor() { return color; }
      public Segment setColor(int color) { this.color = color; return this; }
      @Override public boolean equals(Object o) { return o instanceof Segment && same((Segment) o); }
    }
    public static final class Point extends Mark {
      public Point(int position) { super(position); }
      public int getPosition() { return at; }
      public int getId() { return id; }
      public Point setId(int id) { this.id = id; return this; }
      public int getColor() { return color; }
      public Point setColor(int color) { this.color = color; return this; }
      @Override public boolean equals(Object o) { return o instanceof Point && same((Point) o); }
    }
  }

  // Bubbles: recorded, and never shown, as on a phone whose user has not allowed them

  public static final class BubbleMetadata implements Parcelable {
    private PendingIntent intent, delete;
    private Icon icon;
    private int height, heightId, flags; // 1 expand, 2 suppress the notification, 4 may be suppressed
    private String shortcut;
    private BubbleMetadata() {}
    public PendingIntent getIntent() { return intent; }
    public String getShortcutId() { return shortcut; }
    public PendingIntent getDeleteIntent() { return delete; }
    public Icon getIcon() { return icon; }
    public int getDesiredHeight() { return height; }
    public int getDesiredHeightResId() { return heightId; }
    public boolean getAutoExpandBubble() { return (flags & 1) != 0; }
    public boolean isNotificationSuppressed() { return (flags & 2) != 0; }
    public boolean isBubbleSuppressable() { return (flags & 4) != 0; }
    public boolean isBubbleSuppressed() { return (flags & 8) != 0; }
    void suppress(boolean on) { flags = on ? flags | 2 : flags & ~2; }
    @Override public int describeContents() { return 0; }
    @Override public void writeToParcel(Parcel p, int f) {
      p.writeParcelable(intent, f);
      p.writeParcelable(delete, f);
      p.writeParcelable(icon, f);
      p.writeInt(height);
      p.writeInt(heightId);
      p.writeInt(flags);
      p.writeString(shortcut);
    }
    public static final Creator<BubbleMetadata> CREATOR = new Creator<BubbleMetadata>() {
      @Override public BubbleMetadata createFromParcel(Parcel p) {
        BubbleMetadata b = new BubbleMetadata();
        b.intent = p.readParcelable(null);
        b.delete = p.readParcelable(null);
        b.icon = p.readParcelable(null);
        b.height = p.readInt();
        b.heightId = p.readInt();
        b.flags = p.readInt();
        b.shortcut = p.readString();
        return b;
      }
      @Override public BubbleMetadata[] newArray(int size) { return new BubbleMetadata[size]; }
    };

    public static final class Builder {
      private final BubbleMetadata b = new BubbleMetadata();
      @Deprecated public Builder() {}
      public Builder(String shortcut) {
        if (TextUtils.isEmpty(shortcut)) throw new NullPointerException("Bubble requires a non-null shortcut id");
        b.shortcut = shortcut;
      }
      public Builder(PendingIntent intent, Icon icon) {
        b.intent = Objects.requireNonNull(intent, "Bubble requires non-null pending intent");
        b.icon = Objects.requireNonNull(icon, "Bubbles require non-null icon");
      }
      public Builder setIntent(PendingIntent intent) {
        if (b.shortcut != null) throw new IllegalStateException("Created as a shortcut bubble, cannot set a PendingIntent. Consider using BubbleMetadata.Builder(PendingIntent,Icon) instead.");
        b.intent = Objects.requireNonNull(intent, "Bubble requires non-null pending intent");
        return this;
      }
      public Builder setIcon(Icon icon) {
        if (b.shortcut != null) throw new IllegalStateException("Created as a shortcut bubble, cannot set an Icon. Consider using BubbleMetadata.Builder(PendingIntent,Icon) instead.");
        b.icon = Objects.requireNonNull(icon, "Bubbles require non-null icon");
        return this;
      }
      public Builder setDesiredHeight(int dp) { b.height = Math.max(dp, 0); b.heightId = 0; return this; }
      public Builder setDesiredHeightResId(int id) { b.heightId = id; b.height = 0; return this; }
      private Builder set(int mask, boolean on) { b.flags = on ? b.flags | mask : b.flags & ~mask; return this; }
      public Builder setAutoExpandBubble(boolean on) { return set(1, on); }
      public Builder setSuppressNotification(boolean on) { return set(2, on); }
      public Builder setSuppressableBubble(boolean on) { return set(4, on); }
      public Builder setDeleteIntent(PendingIntent intent) { b.delete = intent; return this; }
      public BubbleMetadata build() {
        if (b.shortcut == null && b.intent == null) throw new NullPointerException("Must supply pending intent or shortcut to bubble");
        if (b.shortcut == null && b.icon == null) throw new NullPointerException("Must supply an icon or shortcut for the bubble");
        return b;
      }
    }
  }
}
