package android.app;

import android.media.AudioAttributes;
import android.net.Uri;
import android.os.Parcel;
import android.os.Parcelable;
import android.os.VibrationEffect;
import android.provider.Settings;
import android.text.TextUtils;
import java.util.Arrays;
import java.util.Objects;

public final class NotificationChannel implements Parcelable {
  public static final String DEFAULT_CHANNEL_ID = "miscellaneous", EDIT_CONVERSATION = "conversation",
      EDIT_IMPORTANCE = "importance", EDIT_LAUNCHER = "launcher", EDIT_LOCKED_DEVICE = "locked", EDIT_SOUND = "sound",
      EDIT_VIBRATION = "vibration", EDIT_ZEN = "zen";
  private static final int MOST_TEXT = 1000;
  private final String id;
  private CharSequence name;
  private String description, group, parent, conversation;
  private int importance, original, light, lockscreen = NotificationManager.VISIBILITY_NO_OVERRIDE, bubbles = -1;
  private Uri sound = Settings.System.DEFAULT_NOTIFICATION_URI;
  private AudioAttributes attributes = Notification.AUDIO_ATTRIBUTES_DEFAULT;
  private boolean lights, vibrate, badge = true, dnd, blockable;
  private long[] pattern;
  private VibrationEffect effect;

  public NotificationChannel(String id, CharSequence name, int importance) {
    this.id = cut(id);
    this.name = name == null ? null : cut(name.toString());
    this.importance = original = importance;
  }
  private NotificationChannel(Parcel p) {
    id = p.readString();
    name = p.readString();
    description = p.readString();
    group = p.readString();
    parent = p.readString();
    conversation = p.readString();
    int[] n = p.createIntArray();
    importance = n[0]; original = n[1]; light = n[2]; lockscreen = n[3]; bubbles = n[4];
    lights = n[5] != 0; vibrate = n[6] != 0; badge = n[7] != 0; dnd = n[8] != 0; blockable = n[9] != 0;
    sound = p.readParcelable(null);
    attributes = p.readParcelable(null);
    pattern = p.createLongArray();
    effect = p.readParcelable(null);
  }
  @Override public void writeToParcel(Parcel p, int f) {
    p.writeString(id);
    p.writeString(name == null ? null : name.toString());
    p.writeString(description);
    p.writeString(group);
    p.writeString(parent);
    p.writeString(conversation);
    p.writeIntArray(new int[]{importance, original, light, lockscreen, bubbles, lights ? 1 : 0, vibrate ? 1 : 0, badge ? 1 : 0, dnd ? 1 : 0, blockable ? 1 : 0});
    p.writeParcelable(sound, f);
    p.writeParcelable(attributes, f);
    p.writeLongArray(pattern);
    p.writeParcelable(effect, f);
  }
  public static final Creator<NotificationChannel> CREATOR = new Creator<NotificationChannel>() {
    @Override public NotificationChannel createFromParcel(Parcel p) { return new NotificationChannel(p); }
    @Override public NotificationChannel[] newArray(int size) { return new NotificationChannel[size]; }
  };
  @Override public int describeContents() { return 0; }

  NotificationChannel copy() {
    NotificationChannel c = new NotificationChannel(id, name, importance);
    c.update(this);
    c.original = original;
    c.group = group;
    return c;
  }
  private void update(NotificationChannel c) {
    description = c.description; parent = c.parent; conversation = c.conversation; light = c.light; lockscreen = c.lockscreen; bubbles = c.bubbles;
    sound = c.sound; attributes = c.attributes; lights = c.lights; vibrate = c.vibrate; badge = c.badge; dnd = c.dnd; blockable = c.blockable;
    pattern = c.pattern == null ? null : c.pattern.clone(); effect = c.effect;
  }
  /** What an app may still change by creating a channel again: its words, a first group and a lower importance. */
  void again(NotificationChannel c) {
    name = c.name;
    description = c.description;
    if (group == null) group = c.group;
    if (c.importance < importance) importance = c.importance;
  }
  void noDnd() { dnd = false; }

  private static String cut(String text) { return text != null && text.length() > MOST_TEXT ? text.substring(0, MOST_TEXT) : text; }

  public String getId() { return id; }
  public CharSequence getName() { return name; }
  public void setName(CharSequence name) { this.name = name == null ? null : cut(name.toString()); }
  public String getDescription() { return description; }
  public void setDescription(String text) { description = cut(text); }
  public int getImportance() { return importance; }
  public void setImportance(int importance) { this.importance = importance; }
  public int getOriginalImportance() { return original; }
  public String getGroup() { return group; }
  public void setGroup(String id) { group = cut(id); }
  public boolean canShowBadge() { return badge; }
  public void setShowBadge(boolean on) { badge = on; }
  public Uri getSound() { return sound; }
  public AudioAttributes getAudioAttributes() { return attributes; }
  public void setSound(Uri sound, AudioAttributes attributes) { this.sound = sound; this.attributes = attributes; }
  public boolean shouldShowLights() { return lights; }
  public void enableLights(boolean on) { lights = on; }
  public int getLightColor() { return light; }
  public void setLightColor(int argb) { light = argb; }
  public boolean shouldVibrate() { return vibrate; }
  public void enableVibration(boolean on) { vibrate = on; }
  public long[] getVibrationPattern() { return pattern; }
  public VibrationEffect getVibrationEffect() { return effect; }
  public void setVibrationPattern(long[] pattern) {
    vibrate = pattern != null && pattern.length > 0;
    this.pattern = pattern;
    try { effect = vibrate ? VibrationEffect.createWaveform(pattern, -1) : null; } catch (IllegalArgumentException | NullPointerException e) { effect = null; }
  }
  public void setVibrationEffect(VibrationEffect effect) { vibrate = effect != null; this.effect = effect; pattern = null; }
  public int getLockscreenVisibility() { return lockscreen; }
  public void setLockscreenVisibility(int visibility) { lockscreen = visibility; }
  public boolean canBypassDnd() { return dnd; }
  public void setBypassDnd(boolean on) { dnd = on; }
  public boolean canBubble() { return bubbles == 1; }
  public void setAllowBubbles(boolean on) { bubbles = on ? 1 : 0; }
  public boolean isBlockable() { return blockable; }
  public void setBlockable(boolean on) { blockable = on; }
  public String getParentChannelId() { return parent; }
  public String getConversationId() { return conversation; }
  public void setConversationId(String parent, String conversation) { this.parent = parent; this.conversation = conversation; }
  public boolean isConversation() { return !TextUtils.isEmpty(conversation); }
  // What only the user of the phone changes.
  public boolean hasUserSetImportance() { return false; }
  public boolean hasUserSetSound() { return false; }
  public boolean isImportantConversation() { return false; }
  public boolean isDemoted() { return false; }

  @Override public boolean equals(Object o) {
    if (!(o instanceof NotificationChannel)) return false;
    NotificationChannel c = (NotificationChannel) o;
    return Objects.equals(id, c.id) && TextUtils.equals(name, c.name) && Objects.equals(description, c.description) && Objects.equals(group, c.group)
        && Objects.equals(parent, c.parent) && Objects.equals(conversation, c.conversation) && importance == c.importance && original == c.original
        && light == c.light && lockscreen == c.lockscreen && bubbles == c.bubbles && Objects.equals(sound, c.sound) && Objects.equals(attributes, c.attributes)
        && lights == c.lights && vibrate == c.vibrate && badge == c.badge && dnd == c.dnd && blockable == c.blockable
        && Arrays.equals(pattern, c.pattern) && Objects.equals(effect, c.effect);
  }
  @Override public int hashCode() {
    return Objects.hash(id, name == null ? null : name.toString(), description, group, parent, conversation, importance, light, lockscreen, sound, lights, vibrate, badge, Arrays.hashCode(pattern));
  }
  @Override public String toString() {
    return "NotificationChannel{mId='" + id + "', mName=" + name + ", mDescription=" + (TextUtils.isEmpty(description) ? "" : "hasDescription ")
        + ", mImportance=" + importance + ", mBypassDnd=" + dnd + ", mLockscreenVisibility=" + lockscreen + ", mSound=" + sound + ", mLights=" + lights
        + ", mLightColor=" + light + ", mVibrationPattern=" + Arrays.toString(pattern) + ", mVibrationEffect=" + (effect == null ? "null" : effect.toString())
        + ", mVibrationEnabled=" + vibrate + ", mShowBadge=" + badge + ", mGroup='" + group + "', mAudioAttributes=" + attributes + ", mBlockableSystem=" + blockable
        + ", mAllowBubbles=" + bubbles + ", mParentId=" + parent + ", mConversationId=" + conversation + '}';
  }
}
