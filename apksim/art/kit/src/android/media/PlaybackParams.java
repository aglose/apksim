package android.media;

import android.os.Parcel;
import android.os.Parcelable;

/** How fast and how high to play. A value that was not set cannot be read. */
public final class PlaybackParams implements Parcelable {
  public static final int AUDIO_FALLBACK_MODE_DEFAULT = 0, AUDIO_FALLBACK_MODE_FAIL = 2, AUDIO_FALLBACK_MODE_MUTE = 1;
  static final int SPEED = 1, STRETCH = 2, FALLBACK = 4, PITCH = 8;
  private int set, fallback = AUDIO_FALLBACK_MODE_DEFAULT, stretch;
  private float pitch = 1f, speed = 1f;

  public PlaybackParams() {}
  private PlaybackParams(Parcel in) { set = in.readInt(); fallback = in.readInt(); stretch = in.readInt(); pitch = in.readFloat(); speed = in.readFloat(); }
  public PlaybackParams allowDefaults() { set |= FALLBACK | STRETCH | PITCH | SPEED; return this; }
  int fields() { return set; }
  public PlaybackParams setAudioFallbackMode(int audioFallbackMode) { fallback = audioFallbackMode; set |= FALLBACK; return this; }
  public int getAudioFallbackMode() { need(FALLBACK, "audio fallback mode"); return fallback; }
  public PlaybackParams setPitch(float pitch) { if (pitch < 0) throw new IllegalArgumentException("pitch must not be negative"); this.pitch = pitch; set |= PITCH; return this; }
  public float getPitch() { need(PITCH, "pitch"); return pitch; }
  public PlaybackParams setSpeed(float speed) { this.speed = speed; set |= SPEED; return this; }
  public float getSpeed() { need(SPEED, "speed"); return speed; }
  private void need(int what, String name) { if ((set & what) == 0) throw new IllegalStateException(name + " not set"); }

  public static final Parcelable.Creator<PlaybackParams> CREATOR = new Parcelable.Creator<>() {
    @Override public PlaybackParams createFromParcel(Parcel in) { return new PlaybackParams(in); }
    @Override public PlaybackParams[] newArray(int size) { return new PlaybackParams[size]; }
  };
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel dest, int flags) { dest.writeInt(set); dest.writeInt(fallback); dest.writeInt(stretch); dest.writeFloat(pitch); dest.writeFloat(speed); }
}
