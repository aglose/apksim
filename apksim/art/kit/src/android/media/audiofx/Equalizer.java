package android.media.audiofx;

/** Five bands of 15 dB up or down, with the presets that phones share. */
public class Equalizer extends AudioEffect {
  public static final int PARAM_BAND_FREQ_RANGE = 4, PARAM_BAND_LEVEL = 2, PARAM_CENTER_FREQ = 3,
      PARAM_CURRENT_PRESET = 6, PARAM_GET_BAND = 5, PARAM_GET_NUM_OF_PRESETS = 7, PARAM_GET_PRESET_NAME = 8,
      PARAM_LEVEL_RANGE = 1, PARAM_NUM_BANDS = 0, PARAM_STRING_SIZE_MAX = 32;
  public interface OnParameterChangeListener { void onParameterChange(Equalizer effect, int status, int param1, int param2, int value); }

  public static class Settings {
    public short curPreset, numBands;
    public short[] bandLevels;
    public Settings() {}
    public Settings(String settings) {
      int[] head = settings(settings, "Equalizer", "curPreset", "numBands");
      curPreset = (short) head[0];
      numBands = (short) head[1];
      String[] keys = new String[2 + numBands];
      keys[0] = "curPreset";
      keys[1] = "numBands";
      for (int i = 0; i < numBands; i++) keys[2 + i] = "band" + (i + 1) + "Level";
      int[] all = settings(settings, "Equalizer", keys);
      bandLevels = new short[numBands];
      for (int i = 0; i < numBands; i++) bandLevels[i] = (short) all[2 + i];
    }
    @Override public String toString() {
      StringBuilder s = new StringBuilder("Equalizer;curPreset=" + curPreset + ";numBands=" + numBands);
      for (int i = 0; i < numBands; i++) s.append(";band").append(i + 1).append("Level=").append(bandLevels[i]);
      return s.toString();
    }
  }

  private static final int[] CENTERS = {60000, 230000, 910000, 3600000, 14000000};
  private static final int[][] RANGES = {{30000, 120000}, {120001, 460000}, {460001, 1800000}, {1800001, 7000000}, {7000001, 20000000}};
  private static final String[] NAMES = {"Normal", "Classical", "Dance", "Flat", "Folk", "Heavy Metal", "Hip Hop", "Jazz", "Pop", "Rock"};
  private static final int[][] PRESETS = {{3, 0, 0, 0, 3}, {5, 3, -2, 4, 4}, {6, 0, 2, 4, 1}, {0, 0, 0, 0, 0}, {3, 0, 0, 2, -1},
      {4, 1, 9, 3, 0}, {5, 3, 0, 1, 3}, {4, 2, -2, 2, 5}, {-1, 2, 5, 1, -2}, {5, 3, -1, 3, 5}};
  private final short[] levels = new short[5];
  private short preset;
  private OnParameterChangeListener listener;

  public Equalizer(int priority, int audioSession) {
    super(EFFECT_TYPE_EQUALIZER, priority, audioSession);
    if (audioSession == 0) android.util.Log.w("Equalizer", "WARNING: attaching an Equalizer to global output mix is deprecated!");
    load(0);
  }
  private void load(int to) {
    preset = (short) to;
    for (int i = 0; i < 5; i++) levels[i] = (short) (PRESETS[to][i] * 100);
  }
  private void told(int param, int param2, int value) { if (listener != null) listener.onParameterChange(this, SUCCESS, param, param2, value); }

  public short getNumberOfBands() { return 5; }
  public short[] getBandLevelRange() { return new short[]{-1500, 1500}; }
  public void setBandLevel(short band, short level) {
    valid(band >= 0 && band < 5 && level >= -1500 && level <= 1500);
    change();
    levels[band] = level;
    preset = -1;
    told(PARAM_BAND_LEVEL, band, level);
  }
  public short getBandLevel(short band) { valid(band >= 0 && band < 5); return levels[band]; }
  public int getCenterFreq(short band) { valid(band >= 0 && band < 5); return CENTERS[band]; }
  public int[] getBandFreqRange(short band) { valid(band >= 0 && band < 5); return RANGES[band].clone(); }
  public short getBand(int frequency) {
    for (short i = 0; i < 5; i++) if (frequency >= RANGES[i][0] && frequency <= RANGES[i][1]) return i;
    return -1;
  }
  public short getCurrentPreset() { return preset; }
  public void usePreset(short to) {
    valid(to >= 0 && to < NAMES.length);
    change();
    load(to);
    told(PARAM_CURRENT_PRESET, -1, to);
  }
  public short getNumberOfPresets() { return (short) NAMES.length; }
  public String getPresetName(short p) { return p >= 0 && p < NAMES.length ? NAMES[p] : ""; }
  public void setParameterListener(OnParameterChangeListener listener) { this.listener = listener; }
  public Settings getProperties() {
    Settings s = new Settings();
    s.curPreset = preset;
    s.numBands = 5;
    s.bandLevels = levels.clone();
    return s;
  }
  public void setProperties(Settings s) {
    valid(s.numBands == 5 && s.bandLevels.length == 5);
    change();
    if (s.curPreset >= 0) load(s.curPreset);
    else {
      preset = -1;
      System.arraycopy(s.bandLevels, 0, levels, 0, 5);
    }
  }
}
