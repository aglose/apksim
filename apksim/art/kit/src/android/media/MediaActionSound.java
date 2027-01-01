package android.media;

/** The clicks of a camera, on a device that makes no sound (AudioTrack says so in the log). */
public class MediaActionSound {
  public static final int SHUTTER_CLICK = 0, FOCUS_COMPLETE = 1, START_VIDEO_RECORDING = 2, STOP_VIDEO_RECORDING = 3;
  private boolean released;
  private void check(int soundName) { if (released) throw new IllegalStateException(); if (soundName < 0 || soundName > STOP_VIDEO_RECORDING) throw new RuntimeException("Unknown sound requested: " + soundName); }
  public static boolean mustPlayShutterSound() { return false; }
  public void load(int soundName) { check(soundName); }
  public void play(int soundName) { check(soundName); }
  public void release() { released = true; }
}
