package android.media.audiofx;

/** More bass, from 0 to 1000. */
public class BassBoost extends AudioEffect {
  public static final int PARAM_STRENGTH = 1, PARAM_STRENGTH_SUPPORTED = 0;
  public interface OnParameterChangeListener { void onParameterChange(BassBoost effect, int status, int param, short value); }

  public static class Settings {
    public short strength;
    public Settings() {}
    public Settings(String settings) { strength = (short) settings(settings, "BassBoost", "strength")[0]; }
    @Override public String toString() { return "BassBoost;strength=" + strength; }
  }

  private short strength;
  private OnParameterChangeListener listener;

  public BassBoost(int priority, int audioSession) {
    super(EFFECT_TYPE_BASS_BOOST, priority, audioSession);
    if (audioSession == 0) android.util.Log.w("BassBoost", "WARNING: attaching a BassBoost to global output mix is deprecated!");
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
}
