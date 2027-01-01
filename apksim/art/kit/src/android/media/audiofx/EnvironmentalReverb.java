package android.media.audiofx;

/** The sound of a room, by its measures. */
public class EnvironmentalReverb extends AudioEffect {
  public static final int PARAM_DECAY_HF_RATIO = 3, PARAM_DECAY_TIME = 2, PARAM_DENSITY = 9, PARAM_DIFFUSION = 8,
      PARAM_REFLECTIONS_DELAY = 5, PARAM_REFLECTIONS_LEVEL = 4, PARAM_REVERB_DELAY = 7, PARAM_REVERB_LEVEL = 6,
      PARAM_ROOM_HF_LEVEL = 1, PARAM_ROOM_LEVEL = 0;
  public interface OnParameterChangeListener { void onParameterChange(EnvironmentalReverb effect, int status, int param, int value); }

  public static class Settings {
    public short roomLevel, roomHFLevel, decayHFRatio, reflectionsLevel, reverbLevel, diffusion, density;
    public int decayTime, reflectionsDelay, reverbDelay;
    public Settings() {}
    public Settings(String settings) {
      int[] v = settings(settings, "EnvironmentalReverb", "roomLevel", "roomHFLevel", "decayTime", "decayHFRatio", "reflectionsLevel", "reflectionsDelay", "reverbLevel", "reverbDelay", "diffusion", "density");
      roomLevel = (short) v[0];
      roomHFLevel = (short) v[1];
      decayTime = v[2];
      decayHFRatio = (short) v[3];
      reflectionsLevel = (short) v[4];
      reflectionsDelay = v[5];
      reverbLevel = (short) v[6];
      reverbDelay = v[7];
      diffusion = (short) v[8];
      density = (short) v[9];
    }
    @Override public String toString() {
      return "EnvironmentalReverb;roomLevel=" + roomLevel + ";roomHFLevel=" + roomHFLevel + ";decayTime=" + decayTime + ";decayHFRatio=" + decayHFRatio + ";reflectionsLevel=" + reflectionsLevel + ";reflectionsDelay=" + reflectionsDelay + ";reverbLevel=" + reverbLevel + ";reverbDelay=" + reverbDelay + ";diffusion=" + diffusion + ";density=" + density;
    }
  }

  private final Settings now = new Settings();
  private OnParameterChangeListener listener;

  public EnvironmentalReverb(int priority, int audioSession) {
    super(EFFECT_TYPE_ENV_REVERB, priority, audioSession);
    now.roomLevel = -6000;
    now.decayTime = 1490;
    now.decayHFRatio = 420;
    now.diffusion = 1000;
    now.density = 1000;
  }
  private void told(int param, int value) { if (listener != null) listener.onParameterChange(this, SUCCESS, param, value); }

  public void setRoomLevel(short to) {
    valid(to >= -9000 && to <= 0);
    change();
    now.roomLevel = to;
    told(PARAM_ROOM_LEVEL, to);
  }
  public short getRoomLevel() { return now.roomLevel; }
  public void setRoomHFLevel(short to) {
    valid(to >= -4000 && to <= 0);
    change();
    now.roomHFLevel = to;
    told(PARAM_ROOM_HF_LEVEL, to);
  }
  public short getRoomHFLevel() { return now.roomHFLevel; }
  public void setDecayTime(int to) {
    valid(to >= 100 && to <= 7000);
    change();
    now.decayTime = to;
    told(PARAM_DECAY_TIME, to);
  }
  public int getDecayTime() { return now.decayTime; }
  public void setDecayHFRatio(short to) {
    valid(to >= 100 && to <= 2000);
    change();
    now.decayHFRatio = to;
    told(PARAM_DECAY_HF_RATIO, to);
  }
  public short getDecayHFRatio() { return now.decayHFRatio; }
  public void setReflectionsLevel(short to) {
    valid(to >= -9000 && to <= 1000);
    change();
    now.reflectionsLevel = to;
    told(PARAM_REFLECTIONS_LEVEL, to);
  }
  public short getReflectionsLevel() { return now.reflectionsLevel; }
  public void setReflectionsDelay(int to) {
    valid(to >= 0 && to <= 300);
    change();
    now.reflectionsDelay = to;
    told(PARAM_REFLECTIONS_DELAY, to);
  }
  public int getReflectionsDelay() { return now.reflectionsDelay; }
  public void setReverbLevel(short to) {
    valid(to >= -9000 && to <= 2000);
    change();
    now.reverbLevel = to;
    told(PARAM_REVERB_LEVEL, to);
  }
  public short getReverbLevel() { return now.reverbLevel; }
  public void setReverbDelay(int to) {
    valid(to >= 0 && to <= 100);
    change();
    now.reverbDelay = to;
    told(PARAM_REVERB_DELAY, to);
  }
  public int getReverbDelay() { return now.reverbDelay; }
  public void setDiffusion(short to) {
    valid(to >= 0 && to <= 1000);
    change();
    now.diffusion = to;
    told(PARAM_DIFFUSION, to);
  }
  public short getDiffusion() { return now.diffusion; }
  public void setDensity(short to) {
    valid(to >= 0 && to <= 1000);
    change();
    now.density = to;
    told(PARAM_DENSITY, to);
  }
  public short getDensity() { return now.density; }
  public void setParameterListener(OnParameterChangeListener listener) { this.listener = listener; }
  public Settings getProperties() { return new Settings(now.toString()); }
  public void setProperties(Settings s) {
    setRoomLevel(s.roomLevel);
    setRoomHFLevel(s.roomHFLevel);
    setDecayTime(s.decayTime);
    setDecayHFRatio(s.decayHFRatio);
    setReflectionsLevel(s.reflectionsLevel);
    setReflectionsDelay(s.reflectionsDelay);
    setReverbLevel(s.reverbLevel);
    setReverbDelay(s.reverbDelay);
    setDiffusion(s.diffusion);
    setDensity(s.density);
  }
}
