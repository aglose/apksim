package android.media;

/** The volume of a device that a media session controls. */
public abstract class VolumeProvider {
  public static final int VOLUME_CONTROL_FIXED = 0, VOLUME_CONTROL_RELATIVE = 1, VOLUME_CONTROL_ABSOLUTE = 2;
  private final int control, max;
  private final String id;
  private int current;
  public VolumeProvider(int volumeControl, int maxVolume, int currentVolume) { this(volumeControl, maxVolume, currentVolume, null); }
  public VolumeProvider(int volumeControl, int maxVolume, int currentVolume, String volumeControlId) { control = volumeControl; max = maxVolume; current = currentVolume; id = volumeControlId; }
  public final int getVolumeControl() { return control; }
  public final int getMaxVolume() { return max; }
  public final int getCurrentVolume() { return current; }
  public final void setCurrentVolume(int currentVolume) { current = currentVolume; }
  public final String getVolumeControlId() { return id; }
  public void onSetVolumeTo(int volume) {}
  public void onAdjustVolume(int direction) {}
}
