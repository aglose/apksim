package android.media.audiofx;

/** Louder than full volume, by a gain in hundredths of a decibel. */
public class LoudnessEnhancer extends AudioEffect {
  public static final int PARAM_TARGET_GAIN_MB = 0;
  public interface OnParameterChangeListener { void onParameterChange(LoudnessEnhancer effect, int param, int value); }

  private int gain;

  public LoudnessEnhancer(int audioSession) { this(0, audioSession); }
  public LoudnessEnhancer(int priority, int audioSession) {
    super(EFFECT_TYPE_LOUDNESS_ENHANCER, priority, audioSession);
    if (audioSession == 0) android.util.Log.w("LoudnessEnhancer", "WARNING: attaching a LoudnessEnhancer to global output mix is deprecated!");
  }
  public void setTargetGain(int to) { change(); gain = to; }
  public float getTargetGain() { return gain; }
}
