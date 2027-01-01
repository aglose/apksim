package android.media.audiofx;

/** The sound of a room, picked by name. */
public class PresetReverb extends AudioEffect {
  public static final int PARAM_PRESET = 0;
  public static final short PRESET_LARGEHALL = 5, PRESET_LARGEROOM = 3, PRESET_MEDIUMHALL = 4, PRESET_MEDIUMROOM = 2,
      PRESET_NONE = 0, PRESET_PLATE = 6, PRESET_SMALLROOM = 1;
  public interface OnParameterChangeListener { void onParameterChange(PresetReverb effect, int status, int param, short value); }

  public static class Settings {
    public short preset;
    public Settings() {}
    public Settings(String settings) { preset = (short) settings(settings, "PresetReverb", "preset")[0]; }
    @Override public String toString() { return "PresetReverb;preset=" + preset; }
  }

  private short preset;
  private OnParameterChangeListener listener;

  public PresetReverb(int priority, int audioSession) { super(EFFECT_TYPE_PRESET_REVERB, priority, audioSession); }
  public void setPreset(short to) {
    valid(to >= PRESET_NONE && to <= PRESET_PLATE);
    change();
    preset = to;
    if (listener != null) listener.onParameterChange(this, SUCCESS, PARAM_PRESET, to);
  }
  public short getPreset() { return preset; }
  public void setParameterListener(OnParameterChangeListener listener) { this.listener = listener; }
  public Settings getProperties() {
    Settings s = new Settings();
    s.preset = preset;
    return s;
  }
  public void setProperties(Settings s) { setPreset(s.preset); }
}
