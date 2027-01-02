package android.media.audiofx;

/** Stereo widened for headphones, from 0 to 1000. The speaker of a phone is not virtualized. */
public class Virtualizer extends AudioEffect {
  public static final int PARAM_STRENGTH = 1, PARAM_STRENGTH_SUPPORTED = 0, VIRTUALIZATION_MODE_AUTO = 1,
      VIRTUALIZATION_MODE_BINAURAL = 2, VIRTUALIZATION_MODE_OFF = 0, VIRTUALIZATION_MODE_TRANSAURAL = 3;
  public interface OnParameterChangeListener { void onParameterChange(Virtualizer effect, int status, int param, short value); }

  public static class Settings {
    public short strength;
    public Settings() {}
    public Settings(String settings) { strength = (short) settings(settings, "Virtualizer", "strength")[0]; }
    @Override public String toString() { return "Virtualizer;strength=" + strength; }
  }

  private short strength;
  private OnParameterChangeListener listener;

  public Virtualizer(int priority, int audioSession) {
    super(EFFECT_TYPE_VIRTUALIZER, priority, audioSession);
    if (audioSession == 0) android.util.Log.w("Virtualizer", "WARNING: attaching a Virtualizer to global output mix is deprecated!");
  }
  public boolean getStrengthSupported() { return true; }
  public void setStrength(short to) {
    valid(to >= 0 && to <= 1000);
    change();
    strength = to;
    if (listener != null) listener.onParameterChange(this, SUCCESS, PARAM_STRENGTH, to);
  }
  public short getRoundedStrength() { return strength; }
  public void setParameterListener(OnParameterChangeListener listener) { this.listener = listener; }
  public Settings getProperties() {
    Settings s = new Settings();
    s.strength = strength;
    return s;
  }
  public void setProperties(Settings s) { setStrength(s.strength); }

  public boolean canVirtualize(int inputChannelMask, int virtualizationMode) { return virtualizationMode != VIRTUALIZATION_MODE_TRANSAURAL && Integer.bitCount(inputChannelMask) <= 2; }
  public boolean getSpeakerAngles(int inputChannelMask, int virtualizationMode, int[] angles) {
    if (!canVirtualize(inputChannelMask, virtualizationMode)) return false;
    int count = Integer.bitCount(inputChannelMask);
    valid(angles.length >= 3 * count);
    for (int i = 0; i < count; i++) { // channel, degrees to the side, degrees up
      angles[3 * i] = count == 1 ? android.media.AudioFormat.CHANNEL_OUT_MONO : i == 0 ? android.media.AudioFormat.CHANNEL_OUT_FRONT_LEFT : android.media.AudioFormat.CHANNEL_OUT_FRONT_RIGHT;
      angles[3 * i + 1] = count == 1 ? 0 : i == 0 ? -90 : 90;
      angles[3 * i + 2] = 0;
    }
    return true;
  }
  public boolean forceVirtualizationMode(int mode) { change(); return mode == VIRTUALIZATION_MODE_AUTO || mode == VIRTUALIZATION_MODE_OFF; }
  public int getVirtualizationMode() { return VIRTUALIZATION_MODE_OFF; }
}
