package android.os;

import android.media.AudioAttributes;

public final class VibrationAttributes implements Parcelable {
  public static final int FLAG_BYPASS_INTERRUPTION_POLICY = 1, USAGE_ACCESSIBILITY = 66, USAGE_ALARM = 17,
      USAGE_CLASS_ALARM = 1, USAGE_CLASS_FEEDBACK = 2, USAGE_CLASS_MASK = 15, USAGE_CLASS_MEDIA = 3,
      USAGE_CLASS_UNKNOWN = 0, USAGE_COMMUNICATION_REQUEST = 65, USAGE_GESTURE_INPUT = 98,
      USAGE_HARDWARE_FEEDBACK = 50, USAGE_MEDIA = 19, USAGE_NOTIFICATION = 49, USAGE_PHYSICAL_EMULATION = 34,
      USAGE_RINGTONE = 33, USAGE_TOUCH = 18, USAGE_UNKNOWN = 0;
  private static final String[] AUDIO = {"USAGE_UNKNOWN", "USAGE_MEDIA", "USAGE_VOICE_COMMUNICATION", "USAGE_VOICE_COMMUNICATION_SIGNALLING", "USAGE_ALARM",
      "USAGE_NOTIFICATION", "USAGE_NOTIFICATION_RINGTONE", "USAGE_NOTIFICATION_COMMUNICATION_REQUEST", "USAGE_NOTIFICATION_COMMUNICATION_INSTANT",
      "USAGE_NOTIFICATION_COMMUNICATION_DELAYED", "USAGE_NOTIFICATION_EVENT", "USAGE_ASSISTANCE_ACCESSIBILITY", "USAGE_ASSISTANCE_NAVIGATION_GUIDANCE",
      "USAGE_ASSISTANCE_SONIFICATION", "USAGE_GAME", "USAGE_VIRTUAL_SOURCE", "USAGE_ASSISTANT"};
  private final int usage, audio, flags;
  private VibrationAttributes(int usage, int audio, int flags) { this.usage = usage; this.audio = audio; this.flags = flags; }
  public static VibrationAttributes createForUsage(int usage) { return new Builder().setUsage(usage).build(); }
  public int getUsage() { return usage; }
  public int getUsageClass() { return usage & USAGE_CLASS_MASK; }
  public int getFlags() { return flags; }
  public boolean isFlagSet(int flag) { return (flags & flag) > 0; }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel p, int f) { p.writeInt(usage); p.writeInt(audio); p.writeInt(flags); }
  public static final Creator<VibrationAttributes> CREATOR = new Creator<VibrationAttributes>() {
    @Override public VibrationAttributes createFromParcel(Parcel p) { return new VibrationAttributes(p.readInt(), p.readInt(), p.readInt()); }
    @Override public VibrationAttributes[] newArray(int size) { return new VibrationAttributes[size]; }
  };
  @Override public boolean equals(Object o) { return o instanceof VibrationAttributes && ((VibrationAttributes) o).usage == usage && ((VibrationAttributes) o).flags == flags; }
  @Override public int hashCode() { return java.util.Objects.hash(usage, flags); }
  @Override public String toString() { return "VibrationAttributes{mUsage=" + name(usage) + ", mAudioUsage= " + (audio >= 0 && audio < AUDIO.length ? AUDIO[audio] : "unknown usage " + audio) + ", mFlags=" + flags + '}'; }
  private static String name(int usage) {
    switch (usage) {
      case USAGE_UNKNOWN: return "UNKNOWN";
      case USAGE_ACCESSIBILITY: return "ACCESSIBILITY";
      case USAGE_ALARM: return "ALARM";
      case USAGE_COMMUNICATION_REQUEST: return "COMMUNICATION_REQUEST";
      case USAGE_GESTURE_INPUT: return "GESTURE_INPUT";
      case USAGE_HARDWARE_FEEDBACK: return "HARDWARE_FEEDBACK";
      case USAGE_MEDIA: return "MEDIA";
      case USAGE_NOTIFICATION: return "NOTIFICATION";
      case USAGE_PHYSICAL_EMULATION: return "PHYSICAL_EMULATION";
      case USAGE_RINGTONE: return "RINGTONE";
      case USAGE_TOUCH: return "TOUCH";
      default: return "unknown usage " + usage;
    }
  }

  public static final class Builder {
    private int usage, audio, flags;
    public Builder() {}
    public Builder(VibrationAttributes from) { if (from != null) { usage = from.usage; audio = from.audio; flags = from.flags; } }
    public Builder(AudioAttributes from) {
      audio = from.getUsage();
      switch (audio) {
        case AudioAttributes.USAGE_ALARM: usage = USAGE_ALARM; break;
        case AudioAttributes.USAGE_NOTIFICATION: case AudioAttributes.USAGE_NOTIFICATION_EVENT: usage = USAGE_NOTIFICATION; break;
        case AudioAttributes.USAGE_VOICE_COMMUNICATION: case AudioAttributes.USAGE_ASSISTANT: usage = USAGE_COMMUNICATION_REQUEST; break;
        case AudioAttributes.USAGE_NOTIFICATION_RINGTONE: usage = USAGE_RINGTONE; break;
        case AudioAttributes.USAGE_ASSISTANCE_ACCESSIBILITY: usage = USAGE_ACCESSIBILITY; break;
        case AudioAttributes.USAGE_ASSISTANCE_SONIFICATION: usage = USAGE_TOUCH; break;
        case AudioAttributes.USAGE_MEDIA: case AudioAttributes.USAGE_GAME: usage = USAGE_MEDIA; break;
        default:
      }
    }
    public Builder setUsage(int usage) { this.usage = usage; return this; }
    public Builder setFlags(int flags, int mask) { this.flags = this.flags & ~mask | flags & mask; return this; }
    public VibrationAttributes build() { return new VibrationAttributes(usage, audio, flags); }
  }
}
